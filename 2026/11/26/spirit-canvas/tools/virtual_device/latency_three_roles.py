# /// script
# requires-python = ">=3.11"
# dependencies = ["aiortc>=1.14,<2", "aiohttp>=3.12,<4", "pillow>=12,<14"]
# ///
"""Three separate processes: persistent manager, Spirit caller, and on-demand canvas device."""
import argparse
import asyncio
import json
from pathlib import Path
import platform
import socket
import subprocess
import sys
import time

import aiohttp
import aiortc
from latency_rtc import CanvasLink, measure_op, ms, stop_process, summarize


async def checked(link, operation):
    _, response = await link.rpc(operation)
    if not response.get("ok"):
        raise RuntimeError(response)
    return response


async def trial(manager, http, kind, repeat, warm, out):
    assert not (await checked(manager, "status"))["running"]
    t0 = time.perf_counter()
    ready = await checked(manager, "ensure")
    t1 = time.perf_counter()
    assert ready["started"]
    link = CanvasLink()
    try:
        await link.connect(http, f"http://127.0.0.1:{ready['port']}")
        t2 = time.perf_counter()
        rev = 1 + repeat % 2
        first = await measure_op(link, kind, rev, t0, out / f"{kind}-fresh.png" if repeat == 0 else None)
        operations = []
        for i in range(warm):
            operations.append(await measure_op(link, kind, 1 + (repeat + i + 1) % 2, time.perf_counter()))
        _, last = await link.rpc("state")
        state = last["state"]
        assert state["pid"] == ready["pid"] and not state["window"]["ordered"]
        assert state["revision"] == operations[-1]["revision"]
        same = await checked(manager, "ensure")
        assert same["pid"] == state["pid"] and not same["started"]
        return {
            "kind": kind, "repeat": repeat+1, "pid": state["pid"],
            "start_to_ready_ms": ms(t0, t1), "manager_spawn_to_ready_ms": ready["start_to_ready_ms"],
            "ready_to_dc_open_ms": ms(t1, t2), "start_to_dc_open_ms": ms(t0, t2),
            "candidate_types": link.candidate_types(), "first": first, "warm": operations,
        }
    finally:
        try:
            await asyncio.wait_for(link.pc.close(), 5)
        finally:
            await checked(manager, "release")


async def main(args):
    args.out.mkdir(parents=True, exist_ok=False)
    with socket.socket() as reserved:
        reserved.bind(("127.0.0.1", 0))
        port = reserved.getsockname()[1]
    start = [sys.executable, str(Path(__file__).with_name("latency_manager.py")), "--port", str(port),
             "--app", str(args.app.resolve()), "--out", str(args.out.resolve())]
    with (args.out / "manager.log").open("wb") as log:
        node = subprocess.Popen(start, stdout=log, stderr=log)
    manager = None
    output = {"system": platform.mac_ver()[0], "arch": platform.machine(), "aiortc": aiortc.__version__,
              "transport": "two real WebRTC links; both exchanges of SDP via local HTTP, host candidates",
              "runs": [], "failures": []}
    try:
        async with aiohttp.ClientSession(timeout=aiohttp.ClientTimeout(total=15), trust_env=False) as http:
            url = f"http://127.0.0.1:{port}"
            deadline = time.perf_counter() + 15
            while time.perf_counter() < deadline:
                if node.poll() is not None:
                    raise RuntimeError("manager exited during startup")
                try:
                    async with http.get(url + "/ready") as response:
                        if (await response.json())["pid"] == node.pid:
                            break
                except aiohttp.ClientConnectionError:
                    pass
                await asyncio.sleep(.02)
            else:
                raise TimeoutError("manager startup")
            manager = CanvasLink("manage")
            await manager.connect(http, url)
            output["management_candidate_types"] = manager.candidate_types()
            kinds = ["widget", "web", "world"]
            for i in range(args.cold):
                for k in kinds[i%3:] + kinds[:i%3]:
                    try:
                        row = await trial(manager, http, k, i, args.warm, args.out)
                        output["runs"].append(row)
                        print(k, i+1, row["first"]["request_to_fresh_image_ms"],
                              [o["request_to_fresh_image_ms"] for o in row["warm"]], flush=True)
                    except Exception as exc:
                        output["failures"].append({"kind": k, "repeat": i+1, "error": repr(exc)})
                        raise
                    finally:
                        (args.out / "results.json").write_text(json.dumps(output, indent=2) + "\n")
            assert not (await checked(manager, "status"))["running"]
        (args.out / "summary.json").write_text(json.dumps(summarize(output["runs"]), indent=2) + "\n")
    finally:
        try:
            if manager is not None:
                await asyncio.wait_for(manager.pc.close(), 5)
        finally:
            stop_process(node)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--app", type=Path, required=True)
    parser.add_argument("--out", type=Path, required=True)
    parser.add_argument("--cold", type=int, default=6)
    parser.add_argument("--warm", type=int, default=4)
    args = parser.parse_args()
    if min(args.cold, args.warm) < 1:
        parser.error("both sample counts must be positive")
    asyncio.run(main(args))
