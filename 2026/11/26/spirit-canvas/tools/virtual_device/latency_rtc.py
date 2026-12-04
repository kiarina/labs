# /// script
# requires-python = ">=3.11"
# dependencies = ["aiortc>=1.14,<2", "aiohttp>=3.12,<4", "pillow>=12,<14"]
# ///
"""Time first use and the same operation on a connected virtual device."""
import argparse
import asyncio
import base64
import json
import os
from pathlib import Path
import platform
import socket
from statistics import median
import subprocess
import time

import aiohttp
import aiortc
from aiortc import RTCConfiguration, RTCPeerConnection, RTCSessionDescription
from mac_render import pixels


def ms(start, end):
    return round((end - start) * 1000, 2)


async def renderer_ready(http, url, pid):
    deadline = time.perf_counter() + 20
    while time.perf_counter() < deadline:
        try:
            async with http.get(url + "/state") as response:
                state = await response.json()
                if state.get("pid") == pid:
                    return state
        except (aiohttp.ClientConnectionError, asyncio.TimeoutError):
            pass
        await asyncio.sleep(.01)
    raise TimeoutError("renderer did not become ready")


class CanvasLink:
    def __init__(self, label="canvas"):
        self.pc = RTCPeerConnection(RTCConfiguration(iceServers=[]))
        self.channel = self.pc.createDataChannel(label, ordered=True)
        self.opened = asyncio.Event()
        self.pending = {}
        self.sequence = 0
        self.channel.on("open", self.opened.set)
        self.channel.on("message", self._receive)

    def _receive(self, message):
        arrived = time.perf_counter()
        reply = json.loads(message)
        waiter = self.pending.get(reply.get("id"))
        if waiter is not None and not waiter.done():
            waiter.set_result((arrived, reply))

    async def connect(self, http, url):
        await self.pc.setLocalDescription(await self.pc.createOffer())
        offer = self.pc.localDescription
        async with http.post(url + "/rtc-offer", json={"type": offer.type, "sdp": offer.sdp}) as response:
            answer = await response.json()
            if response.status != 200:
                raise RuntimeError(answer)
        await self.pc.setRemoteDescription(RTCSessionDescription(**{k: answer[k] for k in ("type", "sdp")}))
        await asyncio.wait_for(self.opened.wait(), 15)

    async def rpc(self, op, **params):
        self.sequence += 1
        number = self.sequence
        waiter = asyncio.get_running_loop().create_future()
        self.pending[number] = waiter
        try:
            self.channel.send(json.dumps({"id": number, "op": op, **params}))
            arrived, reply = await asyncio.wait_for(waiter, 12)
        finally:
            self.pending.pop(number, None)
        return arrived, reply

    def candidate_types(self):
        # Diagnostic only. No candidate addresses are stored in the results.
        connection = self.pc.sctp.transport.transport._connection
        return [[p.local_candidate.type, p.remote_candidate.type] for p in connection._nominated.values()]


async def measure_op(link, kind, revision, started, capture_path=None):
    begin = time.perf_counter()
    edit_at, result = await link.rpc("edit", kind=kind, revision=revision)
    if not result.get("ok"):
        raise RuntimeError(result)
    expected, old = ("red", "green") if revision == 1 else ("green", "red")
    attempts = []
    while time.perf_counter() - edit_at < 12:
        frame_at, result = await link.rpc("shot")
        if result.get("ok"):
            raw = base64.b64decode(result["png"], validate=True)
            counts = pixels(raw)
            if counts[expected] > 500 and counts[old] < 100:
                if capture_path is not None:
                    capture_path.write_bytes(raw)
                return {
                    "revision": revision, "edit_ack_ms": ms(begin, edit_at),
                    "request_to_edit_ack_ms": ms(started, edit_at),
                    "ack_to_fresh_image_ms": ms(edit_at, frame_at),
                    "connected_op_ms": ms(begin, frame_at),
                    "request_to_fresh_image_ms": ms(started, frame_at),
                    "png_bytes": len(raw), "pixels": counts,
                    "prior_capture_attempts": attempts,
                }
            attempts.append(counts)
        else:
            attempts.append(result.get("error", "capture failed"))
    raise TimeoutError(f"no fresh {expected} frame for {kind} ({attempts[-3:]})")


async def one_process(args, http, kind, repeat):
    with socket.socket() as reserved:
        reserved.bind(("127.0.0.1", 0))
        port = reserved.getsockname()[1]
    url = f"http://127.0.0.1:{port}"
    env = dict(os.environ, NO_SPIRIT="1", CONTROL_PORT=str(port),
               VIRTUAL_WINDOW_MODE="ordered-out", VIRTUAL_PUMP="none")
    exe = args.app.resolve() / "Contents/MacOS/spirit_canvas"
    with (args.out / f"{kind}-{repeat}.log").open("wb") as log:
        t0 = time.perf_counter()
        process = subprocess.Popen([str(exe), "-NSAppSleepDisabled", "YES"], env=env, stdout=log, stderr=log)
    link = None
    try:
        state = await renderer_ready(http, url, process.pid)
        t1 = time.perf_counter()
        assert state["name"] is None and not state["window"]["ordered"] and not state["window"]["onScreenLayer0Count"]
        link = CanvasLink()
        await link.connect(http, url)
        t2 = time.perf_counter()
        first_rev = 1 + repeat % 2
        first = await measure_op(link, kind, first_rev, t0, args.out / f"{kind}-fresh.png" if repeat == 0 else None)
        warm = []
        for i in range(args.warm):
            revision = 1 + (repeat + i + 1) % 2
            warm.append(await measure_op(link, kind, revision, time.perf_counter()))
        _, end = await link.rpc("state")
        assert end["ok"] and end["state"]["revision"] == warm[-1]["revision"]
        assert not end["state"]["window"]["ordered"]
        return {"kind": kind, "repeat": repeat + 1, "pid": process.pid,
                "start_to_ready_ms": ms(t0, t1), "ready_to_dc_open_ms": ms(t1, t2),
                "start_to_dc_open_ms": ms(t0, t2), "candidate_types": link.candidate_types(),
                "first": first, "warm": warm}
    finally:
        try:
            if link:
                await asyncio.wait_for(link.pc.close(), 5)
        finally:
            stop_process(process)


def stop_process(process):
    if process.poll() is None:
        process.terminate()
        try:
            process.wait(5)
        except subprocess.TimeoutExpired:
            process.kill()
            process.wait()


def spread(samples):
    return {"n": len(samples), "min_ms": min(samples), "median_ms": round(median(samples), 2), "max_ms": max(samples)}


def summarize(rows):
    summary = {}
    for kind in sorted({r["kind"] for r in rows}):
        trials = [r for r in rows if r["kind"] == kind]
        hot = [x for t in trials for x in t["warm"]]
        summary[kind] = {
            "ready": spread([r["start_to_ready_ms"] for r in trials]),
            "negotiation": spread([r["ready_to_dc_open_ms"] for r in trials]),
            "dc_open": spread([r["start_to_dc_open_ms"] for r in trials]),
            "cold_fresh_image": spread([r["first"]["request_to_fresh_image_ms"] for r in trials]),
            "cold_edit_ack": spread([r["first"]["request_to_edit_ack_ms"] for r in trials]),
            "warm_edit_ack": spread([x["edit_ack_ms"] for x in hot]),
            "warm_fresh_image": spread([x["request_to_fresh_image_ms"] for x in hot]),
            "paired_cold_minus_warm_ms": spread([
                r["first"]["request_to_fresh_image_ms"] - median([x["request_to_fresh_image_ms"] for x in r["warm"]])
                for r in trials
            ]),
            "cold_prior_captures": sum(len(r["first"]["prior_capture_attempts"]) for r in trials),
            "warm_prior_captures": sum(len(x["prior_capture_attempts"]) for x in hot),
        }
    return summary


async def main(args):
    args.out.mkdir(parents=True, exist_ok=False)
    output = {"system": platform.mac_ver()[0], "arch": platform.machine(), "aiortc": aiortc.__version__,
              "transport": "aiortc to flutter_webrtc, local HTTP SDP, no STUN/TURN", "runs": [], "failures": []}
    async with aiohttp.ClientSession(timeout=aiohttp.ClientTimeout(total=15), trust_env=False) as http:
        for i in range(args.cold):
            kinds = args.kinds[i % len(args.kinds):] + args.kinds[:i % len(args.kinds)]
            for kind in kinds:
                try:
                    row = await one_process(args, http, kind, i)
                    output["runs"].append(row)
                    print(f"{kind} {i+1}: first {row['first']['request_to_fresh_image_ms']} ms; warm "
                          f"{[v['request_to_fresh_image_ms'] for v in row['warm']]}", flush=True)
                except Exception as exc:
                    output["failures"].append({"kind": kind, "repeat": i + 1, "error": str(exc)})
                    raise
                finally:
                    (args.out / "results.json").write_text(json.dumps(output, indent=2) + "\n")
    (args.out / "summary.json").write_text(json.dumps(summarize(output["runs"]), indent=2) + "\n")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--app", type=Path, required=True)
    parser.add_argument("--out", type=Path, required=True)
    parser.add_argument("--cold", type=int, default=6)
    parser.add_argument("--warm", type=int, default=4)
    parser.add_argument("--kinds", nargs="+", choices=["widget", "web", "world"], default=["widget", "web", "world"])
    args = parser.parse_args()
    if min(args.cold, args.warm) < 1:
        parser.error("both sample counts must be positive")
    asyncio.run(main(args))
