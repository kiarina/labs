"""Route two model-free callers to real local Flutter renderers and an isolated scene store."""
import argparse
from concurrent.futures import ThreadPoolExecutor
from contextlib import ExitStack, closing
from dataclasses import dataclass
import hashlib
import io
import json
from pathlib import Path
import sqlite3
import threading
import time
from mac_render import api, capture, fetch, renderer

from PIL import Image, ImageChops, ImageStat


def digest(data):
    return hashlib.sha256(data).hexdigest()


class SceneConflict(RuntimeError):
    pass


class StaleTool(RuntimeError):
    pass


class Store:
    """One saved 'main' canvas per conversation in this scenario. Actor identity is not the key."""
    def __init__(self, path):
        self.path = path
        with closing(sqlite3.connect(path)) as conn:
            conn.execute("CREATE TABLE canvases (conversation TEXT PRIMARY KEY, revision INTEGER, scene TEXT)")

    def read(self, conversation):
        with closing(sqlite3.connect(self.path)) as conn:
            return conn.execute("SELECT revision, scene FROM canvases WHERE conversation=?", (conversation,)).fetchone()

    def save(self, conversation, expected, scene):
        data = json.dumps(scene, ensure_ascii=False, sort_keys=True)
        with closing(sqlite3.connect(self.path)) as conn, conn:
            conn.execute("BEGIN IMMEDIATE")
            if expected:
                changed = conn.execute(
                    "UPDATE canvases SET scene=?, revision=revision+1 WHERE conversation=? AND revision=?",
                    (data, conversation, expected),
                )
            else:
                changed = conn.execute(
                    "INSERT OR IGNORE INTO canvases VALUES (?,1,?)", (conversation, data)
                )
            if changed.rowcount != 1:
                raise SceneConflict(conversation)
        return expected + 1


@dataclass(frozen=True)
class Ticket:
    conversation: str
    generation: int


def resolve_self(calling_spirit, address, devices):
    # The lab supplies the caller identity; the tool argument names only a target.
    own = devices[calling_spirit]
    if address not in ("self", own.id):
        raise PermissionError("not this Spirit's production screen")
    return own


class VirtualDevice:
    """Host-side model of self. One logical device and one serial command stream per Spirit."""
    def __init__(self, spirit, store, create_renderer):
        self.id = "virtual-" + spirit
        self.store = store
        self.create_renderer = create_renderer
        self.port = None
        self.lock = threading.Lock()
        self.ticket = None
        self.saved_rev = 0
        self.dirty = False

    def _save(self):
        if self.dirty:
            self.saved_rev = self.store.save(self.ticket.conversation, self.saved_rev, api(self.port, "/scene"))
            self.dirty = False

    def move(self, conversation, kind):
        with self.lock:
            self._save()
            saved = self.store.read(conversation)
            if self.port is None:
                self.port = self.create_renderer(self.id)
            if saved:
                api(self.port, "/scene", json.loads(saved[1]))
            else:
                api(self.port, "/edit", {"kind": kind, "revision": 1})
            self.ticket = Ticket(conversation, self.ticket.generation + 1 if self.ticket else 1)
            self.kind = kind
            self.dirty = not saved
            self.saved_rev = saved[0] if saved else 0
            return self.ticket

    def edit(self, ticket, revision):
        with self.lock:
            if ticket != self.ticket:
                raise StaleTool(f"{ticket.conversation}/{ticket.generation}")
            api(self.port, "/edit", {"kind": self.kind, "revision": revision})
            self.dirty = True

    def publish(self):
        with self.lock:
            self._save()
            return self.saved_rev

    def snapshot(self):
        with self.lock:
            return fetch(self.port, "/shot")


def mean_difference(first, second):
    a = Image.open(io.BytesIO(first)).convert("RGB")
    b = Image.open(io.BytesIO(second)).convert("RGB")
    assert a.size == b.size
    return round(sum(ImageStat.Stat(ImageChops.difference(a, b)).mean) / 3, 4)


def compare(device, previous, changed):
    # Native pages and the 3D GPU view can paint asynchronously after the
    # state RPC. Require a short sequence of settled frames for comparisons.
    deadline = time.monotonic() + 12
    good = 0
    latest = None
    while time.monotonic() < deadline:
        latest = device.snapshot()
        distance = mean_difference(previous, latest)
        if (changed and distance > .4) or (not changed and distance < .4):
            good += 1
            if good >= 3:
                return latest, distance
        else:
            good = 0
        time.sleep(.14)
    raise AssertionError(f"image comparison failed, expected changed={changed}, mean difference={distance}")


def run(args):
    args.out.mkdir(parents=True, exist_ok=False)
    store = Store(args.out / "store.sqlite")
    processes = ExitStack()
    launch_lock = threading.Lock()
    def start(name):
        # Child startup is serialized only to protect the cleanup stack;
        # drawing and tool calls on the two ports are independent.
        with launch_lock:
            return processes.enter_context(renderer(args.app, args.out / name, args.window_mode, warm=True))
    devices = {name: VirtualDevice(name, store, start) for name in ("A", "B")}
    a, b = [resolve_self(name, "self", devices) for name in ("A", "B")]
    # The two bindings stand in for the identity of the calling Host runner.
    observations = {"user_devices": 0, "logical_ids": [a.id, b.id]}
    try:
        assert a.port is None and b.port is None
        assert resolve_self("A", a.id, devices) is a
        try:
            resolve_self("B", a.id, devices)
        except PermissionError:
            observations["cross_spirit_target"] = "rejected before rendering"
        else:
            raise AssertionError("foreign virtual device accessible")
        with ThreadPoolExecutor(max_workers=2) as pool:
            ta = pool.submit(a.move, "one", "world")
            tb = pool.submit(b.move, "two", "web")
            a1, b1 = ta.result(), tb.result()
            states = [api(d.port, "/state") for d in (a, b)]
            assert len({s["pid"] for s in states}) == 2
            observations["windows_at_start"] = [s["window"] for s in states]
            for device in [a, b]:
                before = capture(device.port, args.out, 1, device.id + "-v1")
                assert before["match"], before
            a_before, b_before = a.snapshot(), b.snapshot()
            # Both workers can issue commands concurrently. They use the same
            # operation on different logical screens.
            fa, fb = pool.submit(a.edit, a1, 2), pool.submit(b.edit, b1, 2)
            fa.result()
            fb.result()
            observations["edited_pixels"] = {
                d.id: capture(d.port, args.out, 2, d.id + "-v2") for d in (a, b)}
            assert all(r["match"] for r in observations["edited_pixels"].values())
            a_after, da = compare(a, a_before, True)
            b_after, db = compare(b, b_before, True)
            assert [api(d.port, "/scene")["name"] for d in (a, b)] == ["world", "web"]
            observations["edited_mean_rgb_distance"] = {"A": da, "B": db}
            for name, image in [("A-before", a_before), ("A-edit", a_after), ("B-before", b_before), ("B-edit", b_after)]:
                (args.out / f"{name}.png").write_bytes(image)
            frozen_b = api(b.port, "/scene")
            captured = threading.Event()
            resume = threading.Event()
            def deliver_late():
                captured.set()
                if not resume.wait(15):
                    raise RuntimeError("move never completed")
                try:
                    a.edit(a1, 1)
                except StaleTool:
                    return "old request rejected"
                raise AssertionError("a delayed request modified the new screen")
            late = pool.submit(deliver_late)
            assert captured.wait(3)
            a2 = a.move("three", "widget")
            resume.set()
            observations["late_after_move"] = late.result()
            a.edit(a2, 2)
            assert api(a.port, "/scene").get("name") != frozen_b.get("name")
            a3 = a.move("one", "world")
            assert a3.generation != a1.generation
            try:
                a.edit(a1, 1)
            except StaleTool:
                observations["late_after_round_trip"] = "old generation rejected"
            else:
                raise AssertionError("an old request survived A→B→A")
            restored, ar = compare(a, a_after, False)
            unaltered, br = compare(b, b_after, False)
            assert api(b.port, "/scene") == frozen_b and b.ticket == b1
            (args.out / "A-restored.png").write_bytes(restored)
            (args.out / "B-unaffected.png").write_bytes(unaltered)
            observations["after_round_trip_mean_rgb_distance"] = {"A": ar, "B": br}
            b.publish()
            assert all(store.read(k) for k in ("one", "two", "three"))
            # Two editors open the same saved canvas version. The loser must not
            # overwrite the winner, even if both can render independently.
            b_shared = b.move("one", "world")
            assert b.saved_rev == a.saved_rev
            a.edit(a3, 1)
            b.edit(b_shared, 2)
            winner = a.publish()
            saved = store.read("one")
            try:
                b.publish()
            except SceneConflict:
                assert store.read("one") == saved and b.dirty
                observations["same_canvas_save"] = {"winner_revision": winner, "stale_save": "rejected; draft kept"}
            else:
                raise AssertionError("lost update")
        observations["saved"] = {
            c: {"revision": store.read(c)[0], "sha256": digest(store.read(c)[1].encode())}
            for c in ("one", "two", "three")
        }
        observations["pass"] = True
    finally:
        processes.close()
        (args.out / "results.json").write_text(json.dumps(observations, indent=2) + "\n")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--app", type=Path, required=True, help="lab renderer executable")
    parser.add_argument("--out", type=Path, required=True, help="new directory")
    parser.add_argument("--window-mode", default="ordered-out")
    run(parser.parse_args())
