# /// script
# requires-python = ">=3.11"
# dependencies = ["aiortc>=1.14.0", "aiohttp>=3.12"]
# ///
"""The Host's side of the WebRTC tunnel (Part 19): a device opens a data
channel `http` to this peer, and each request on it goes to the Host's web
server (host_server.py) on this machine; the answer comes back in 64 KB
pieces. Spirits Garden carries its assets the same way (one channel, JSON
text and binary pieces).

Signaling is a small HTTP server here (the lab's stand-in for Spirits
Garden's signal service): GET /ice gives the ICE servers (Cloudflare TURN
credentials when TURN_KEY_ID / TURN_API_TOKEN are set, 10 minutes), POST
/offer takes the device's offer and returns the answer and a peer id, and
POST /candidate adds the device's later candidates (trickle).

uv run host_peer.py [signal port] [host url]
  (TURN: set -a; . ~/src/github.com/kiarina/dotfiles-private/cloudflare/spirits-garden-turn.env)

On the channel:
  device -> here  text {"id": n, "method", "path", "ctype"?, "body"?: base64}
  here -> device  text {"id": n, "status", "ctype", "size"}
                  then binary: 4 bytes id (big-endian) + a piece, until size
  device -> here  text {"ping": n} every 2 s while it listens; here answers {"pong": n}
  device -> here  text {"sub": topic}  (a /kv key, "notes", or "*")
  here -> device  text {"push": topic, "value", "seq"}  on every change of
                  that topic (Part 20); right after {"sub"}, the value now
                  with "initial": true
"""

import asyncio
import base64
import json
import os
import struct
import sys
import time

import aiohttp
from aiohttp import web
from aiortc import RTCConfiguration, RTCIceServer, RTCPeerConnection, RTCSessionDescription
from aiortc.sdp import candidate_from_sdp

PORT = int(sys.argv[1]) if len(sys.argv) > 1 else 8821
HOST = sys.argv[2] if len(sys.argv) > 2 else "http://127.0.0.1:8820"
HERE = os.path.dirname(os.path.abspath(__file__))
LOG = os.path.join(HERE, "work", "logs", "host-peer.log")
PIECE = 64 << 10
HIGH = 1 << 20

peers: dict[str, RTCPeerConnection] = {}
# Open channels and the topics each listens to ("*" for all).
listeners: dict = {}


def log(*a):
    line = time.strftime("%H:%M:%S ") + " ".join(str(x) for x in a)
    print(line, flush=True)
    with open(LOG, "a") as f:
        f.write(line + "\n")


async def ice_servers():
    key, token = os.environ.get("TURN_KEY_ID"), os.environ.get("TURN_API_TOKEN")
    if not key or not token:
        return [{"urls": ["stun:stun.cloudflare.com:3478"]}]
    async with aiohttp.ClientSession() as s:
        async with s.post(
            f"https://rtc.live.cloudflare.com/v1/turn/keys/{key}/credentials/generate-ice-servers",
            headers={"Authorization": f"Bearer {token}"},
            json={"ttl": 600},
        ) as r:
            r.raise_for_status()
            d = await r.json()
    out = []
    for srv in d["iceServers"]:
        urls = srv["urls"] if isinstance(srv["urls"], list) else [srv["urls"]]
        # Port 53 is blocked in some places and only makes the wait longer.
        urls = [u for u in urls if ":53" not in u.split("?")[0][-4:]]
        if urls:
            out.append({**srv, "urls": urls})
    return out


async def serve_channel(channel, http: aiohttp.ClientSession):
    async def answer(req):
        n = req.get("id")
        t0 = time.perf_counter()
        body = base64.b64decode(req["body"]) if req.get("body") else None
        headers = {"Content-Type": req["ctype"]} if req.get("ctype") else {}
        try:
            async with http.request(req.get("method", "GET"), HOST + req["path"],
                                    data=body, headers=headers) as r:
                data = await r.read()
                status, ctype = r.status, r.headers.get("Content-Type", "")
        except Exception as e:  # the Host's server is off
            data, status, ctype = f"the Host's server did not answer ({e})".encode(), 502, "text/plain"
        channel.send(json.dumps({"id": n, "status": status, "ctype": ctype, "size": len(data)}))
        for i in range(0, len(data), PIECE):
            while channel.bufferedAmount > HIGH:
                await asyncio.sleep(0.01)
            channel.send(struct.pack(">I", n) + data[i:i + PIECE])
        log(f"{req.get('method', 'GET')} {req['path']} -> {status} {len(data)} B "
            f"{(time.perf_counter() - t0) * 1000:.0f} ms")

    async def subscribe(topic):
        listeners.setdefault(channel, set()).add(topic)
        if topic == "*":
            return
        # The value now, so a device that (re)joins starts from the same
        # place as everyone else.
        path = "/notes" if topic == "notes" else "/kv/" + topic
        try:
            async with http.get(HOST + path) as r:
                if r.status != 200:
                    return
                d = await r.json()
        except Exception:
            return
        value = d.get("notes") if topic == "notes" else d.get("value")
        channel.send(json.dumps({"push": topic, "value": value, "seq": 0, "initial": True},
                                ensure_ascii=False))

    @channel.on("message")
    def on_message(m):
        if not isinstance(m, str):
            return
        req = json.loads(m)
        if "ping" in req:
            channel.send(json.dumps({"pong": req["ping"]}))
        elif "sub" in req:
            asyncio.ensure_future(subscribe(str(req["sub"])))
        else:
            asyncio.ensure_future(answer(req))

    @channel.on("close")
    def on_close():
        listeners.pop(channel, None)


async def relay_changes(app):
    """Reads the Host's changes (GET /events) and pushes each to the
    channels listening to its topic."""
    async def run():
        while True:
            try:
                async with aiohttp.ClientSession(timeout=aiohttp.ClientTimeout(total=None)) as s:
                    async with s.get(HOST + "/events") as r:
                        async for raw in r.content:
                            line = raw.decode().strip()
                            if not line.startswith("data: "):
                                continue
                            e = json.loads(line[6:])
                            msg = json.dumps({"push": e["topic"], "value": e["value"], "seq": e["seq"]},
                                             ensure_ascii=False)
                            for ch, topics in list(listeners.items()):
                                if (e["topic"] in topics or "*" in topics) and ch.readyState == "open":
                                    ch.send(msg)
            except Exception as ex:
                log("events: reconnecting", ex)
                await asyncio.sleep(1)

    task = asyncio.ensure_future(run())
    yield
    task.cancel()


async def offer(request):
    params = await request.json()
    # Only the TURN server over UDP: aiortc gathers every candidate before it
    # answers, and STUN on this machine's many interfaces waits 5 s for the
    # ones that never answer; the TURN server alone gives host and relay
    # candidates in about 30 ms.
    servers = []
    for s in params.get("iceServers") or []:
        udp = [u for u in s["urls"] if u.startswith("turn:") and "transport=udp" in u]
        if udp:
            servers.append(RTCIceServer(urls=udp[0], username=s.get("username"), credential=s.get("credential")))
            break
    pc = RTCPeerConnection(RTCConfiguration(iceServers=servers))
    pid = os.urandom(6).hex()
    peers[pid] = pc
    http = aiohttp.ClientSession()

    @pc.on("datachannel")
    def on_datachannel(channel):
        log("channel", channel.label)
        if channel.label == "http":
            asyncio.ensure_future(serve_channel(channel, http))

    @pc.on("connectionstatechange")
    async def on_state():
        log("connection", pc.connectionState)
        if pc.connectionState == "connected":
            try:  # aioice's chosen pairs (internal)
                for p in pc.sctp.transport.transport._connection._nominated.values():
                    log("pair", p.local_candidate.type, "->", p.remote_candidate.type)
            except Exception as e:
                log("pair unknown", e)
        if pc.connectionState in ("failed", "closed"):
            peers.pop(pid, None)
            await http.close()
            await pc.close()

    t0 = time.perf_counter()
    await pc.setRemoteDescription(RTCSessionDescription(sdp=params["sdp"], type=params["type"]))
    await pc.setLocalDescription(await pc.createAnswer())
    log(f"answer in {(time.perf_counter() - t0) * 1000:.0f} ms, "
        f"{pc.localDescription.sdp.count('a=candidate')} candidates, "
        f"offer had {params['sdp'].count('a=candidate')}")
    return web.json_response({"id": pid, "sdp": pc.localDescription.sdp, "type": pc.localDescription.type})


async def candidate(request):
    """The device's later candidates (trickle); `candidate: null` ends them."""
    params = await request.json()
    pc = peers.get(params.get("id", ""))
    if pc is None:
        return web.json_response({"error": "no such peer"}, status=404)
    c = params.get("candidate")
    if not c:
        await pc.addIceCandidate(None)
        return web.json_response({"ok": True})
    ice = candidate_from_sdp(c.split(":", 1)[1] if c.startswith("candidate:") else c)
    ice.sdpMid = params.get("sdpMid")
    ice.sdpMLineIndex = params.get("sdpMLineIndex")
    try:
        await pc.addIceCandidate(ice)
    except Exception as e:  # a repeat, or one for a closed peer
        return web.json_response({"ok": False, "error": str(e)})
    return web.json_response({"ok": True})


async def ice(_):
    return web.json_response({"iceServers": await ice_servers()})


def main():
    os.makedirs(os.path.dirname(LOG), exist_ok=True)
    app = web.Application()
    app.router.add_get("/ice", ice)
    app.router.add_post("/offer", offer)
    app.router.add_post("/candidate", candidate)
    app.cleanup_ctx.append(relay_changes)
    log(f"signal on :{PORT}, Host at {HOST}, TURN {'on' if os.environ.get('TURN_KEY_ID') else 'off'}")
    web.run_app(app, host="0.0.0.0", port=PORT, print=None)


if __name__ == "__main__":
    main()
