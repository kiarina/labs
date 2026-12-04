# /// script
# requires-python = ">=3.11"
# dependencies = ["aiortc>=1.14,<2", "aiohttp>=3.12,<4", "pillow>=12,<14"]
# ///
"""A persistent system-node stand-in that starts one invisible renderer on demand."""
import argparse
import asyncio
import json
import os
from pathlib import Path
import socket
import subprocess
import time

import aiohttp
from aiohttp import web
from aiortc import RTCConfiguration, RTCPeerConnection, RTCSessionDescription

from latency_rtc import ms, renderer_ready, stop_process


class Renderer:
    def __init__(self, app, out, http):
        self.exe = app.resolve() / "Contents/MacOS/spirit_canvas"
        self.out = out
        self.http = http
        self.process = None
        self.port = None
        self.serial = 0
        self.lock = asyncio.Lock()

    def running(self):
        return self.process is not None and self.process.poll() is None

    async def release(self):
        if self.process is not None:
            await asyncio.to_thread(stop_process, self.process)
            self.process = None
            self.port = None

    async def ensure(self):
        if self.running():
            return {"started": False, "pid": self.process.pid, "port": self.port,
                    "start_to_ready_ms": 0}
        with socket.socket() as reserve:
            reserve.bind(("127.0.0.1", 0))
            self.port = reserve.getsockname()[1]
        env = dict(os.environ, CONTROL_PORT=str(self.port), NO_SPIRIT="1",
                   VIRTUAL_WINDOW_MODE="ordered-out", VIRTUAL_PUMP="none")
        env.pop("VIRTUAL_SAVE_DIR", None)
        self.serial += 1
        with (self.out / f"renderer-{self.serial:03d}.log").open("xb") as log:
            start = time.perf_counter()
            self.process = subprocess.Popen([str(self.exe), "-NSAppSleepDisabled", "YES"],
                                            stdout=log, stderr=log, env=env)
        try:
            state = await renderer_ready(self.http, f"http://127.0.0.1:{self.port}", self.process.pid)
            ready = time.perf_counter()
            window = state["window"]
            if state["name"] is not None or window["ordered"] or window["onScreenLayer0Count"]:
                raise RuntimeError("renderer did not start empty and invisible")
            return {"started": True, "pid": self.process.pid, "port": self.port,
                    "start_to_ready_ms": ms(start, ready)}
        except BaseException:
            await self.release()
            raise

    async def rpc(self, op):
        async with self.lock:
            if op == "status":
                return {"running": self.running()}
            if op == "ensure":
                return await self.ensure()
            if op == "release":
                await self.release()
                return {"running": False}
            raise ValueError(f"unknown manage operation: {op}")


async def service(args):
    http = aiohttp.ClientSession(timeout=aiohttp.ClientTimeout(total=15), trust_env=False)
    renderer = Renderer(args.app, args.out, http)
    peers = set()
    requests = set()

    async def reply(channel, message):
        number = None
        try:
            request = json.loads(message)
            number = request["id"]
            data = await renderer.rpc(request["op"])
            response = {"id": number, "ok": True, **data}
        except Exception as exc:
            response = {"id": number, "ok": False, "error": str(exc)}
        if channel.readyState == "open":
            channel.send(json.dumps(response))

    async def offer(request):
        desc = await request.json()
        if desc.get("type") != "offer" or not isinstance(desc.get("sdp"), str):
            raise web.HTTPBadRequest(text="expected an SDP offer")
        pc = RTCPeerConnection(RTCConfiguration(iceServers=[]))
        peers.add(pc)

        @pc.on("datachannel")
        def channel_open(channel):
            if channel.label != "manage" or not channel.ordered:
                channel.close()
                return

            @channel.on("message")
            def received(message):
                task = asyncio.create_task(reply(channel, message))
                requests.add(task)
                task.add_done_callback(requests.discard)

        @pc.on("connectionstatechange")
        async def changed():
            if pc.connectionState == "failed":
                await pc.close()
            if pc.connectionState == "closed":
                peers.discard(pc)

        try:
            async with asyncio.timeout(15):
                await pc.setRemoteDescription(RTCSessionDescription(sdp=desc["sdp"], type="offer"))
                await pc.setLocalDescription(await pc.createAnswer())
            answer = pc.localDescription
            return web.json_response({"type": answer.type, "sdp": answer.sdp})
        except BaseException:
            await pc.close()
            peers.discard(pc)
            raise

    async def ready(request):
        return web.json_response({"pid": os.getpid()})

    async def shutdown(app):
        await asyncio.gather(*(pc.close() for pc in tuple(peers)), return_exceptions=True)
        for task in tuple(requests):
            task.cancel()
        await asyncio.gather(*tuple(requests), return_exceptions=True)
        try:
            await renderer.release()
        finally:
            await http.close()

    app = web.Application()
    app.router.add_get("/ready", ready)
    app.router.add_post("/rtc-offer", offer)
    app.on_cleanup.append(shutdown)
    return app


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--port", type=int, required=True)
    parser.add_argument("--app", type=Path, required=True)
    parser.add_argument("--out", type=Path, required=True)
    args = parser.parse_args()
    if not args.out.is_dir() or not (args.app / "Contents/MacOS/spirit_canvas").is_file():
        parser.error("expected an existing run directory and the built probe app")
    web.run_app(service(args), host="127.0.0.1", port=args.port, print=None)
