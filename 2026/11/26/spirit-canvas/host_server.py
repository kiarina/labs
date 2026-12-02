"""A stand-in for the family's PC (the Host, Part 18): a small web server that
canvases on every device reach through `sg.http(path)` (scripts) and
`host://<path>` (web pages), and the spirit through `host_http`.

In Spirits Garden the phone would reach it over the WebRTC link to the Host;
the lab uses plain HTTP on this machine. Data lives in work/host/data.json,
requests are logged to work/logs/host.log.

python3 host_server.py [port]        (then HOST_URL=http://127.0.0.1:<port>)
"""

import json
import os
import shutil
import sys
import threading
import time
import uuid
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import unquote, urlparse

PORT = int(sys.argv[1]) if len(sys.argv) > 1 else 8820
HERE = os.path.dirname(os.path.abspath(__file__))
DATA = os.path.join(HERE, "work", "host", "data.json")
LOG = os.path.join(HERE, "work", "logs", "host.log")
PHOTOS = os.path.normpath(os.path.join(HERE, "..", "..", "..", "..", "tests", "assets", "jpg"))
STARTED = time.time()
LOCK = threading.Lock()
# Changes, for whoever listens (GET /events): {seq, topic, value, at}. The
# topic is a /kv key, or "notes".
EVENTS = []
CHANGED = threading.Condition()
ACKS = []  # devices saying when a change reached them (Part 20's check)


def publish(topic, value):
    with CHANGED:
        seq = (EVENTS[-1]["seq"] + 1) if EVENTS else 1
        EVENTS.append({"seq": seq, "topic": topic, "value": value, "at": time.time()})
        del EVENTS[:-500]
        CHANGED.notify_all()
    return seq

API = {
    "what": "The family's PC at home. Every device of the family reaches it; data here lasts and is the same everywhere.",
    "endpoints": [
        "GET /notes -> {notes: [{id, text, done, by, at}]}",
        "POST /notes {text, by?} -> the note",
        "PUT /notes/<id> {text?, done?} -> the note",
        "DELETE /notes/<id>",
        "GET /kv/<key> -> {key, value} (404 if unset); PUT /kv/<key> {value} -> {key, value}: any JSON, shared by all devices",
        "GET /kv -> {keys: [...]}",
        "GET /pc -> {time, uptime_s, load, disk_free_gb}",
        "GET /photos -> {photos: [{name, url}]}; GET /photos/<name> -> the JPEG (host://photos/<name> in a page)",
        "POST /kv/<key>/add {field?: n, ...} -> adds numbers to fields of the value (an object) at once, safe when many devices press together",
        "Changes are pushed: every change of /kv/<key> or /notes reaches the devices listening, at once (sg.on('host', key or 'notes', fn) in a script, sg.onHost(key, fn) in a page)",
    ],
}


def load():
    try:
        with open(DATA) as f:
            return json.load(f)
    except (OSError, ValueError):
        return {"notes": [], "kv": {}}


def save(d):
    os.makedirs(os.path.dirname(DATA), exist_ok=True)
    tmp = DATA + ".tmp"
    with open(tmp, "w") as f:
        json.dump(d, f, ensure_ascii=False, indent=1)
    os.replace(tmp, DATA)


class Handler(BaseHTTPRequestHandler):
    def log_message(self, fmt, *args):
        with open(LOG, "a") as f:
            f.write("%s %s\n" % (time.strftime("%H:%M:%S"), fmt % args))

    def send(self, code, obj=None, raw=None, ctype="application/json"):
        body = raw if raw is not None else json.dumps(obj, ensure_ascii=False).encode()
        self.send_response(code)
        self.send_header("Content-Type", ctype + ("; charset=utf-8" if ctype.endswith("json") else ""))
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def body(self):
        # Read once, before any answer: answering without reading the body
        # breaks the connection for the client.
        if hasattr(self, "_body"):
            return self._body
        n = int(self.headers.get("Content-Length") or 0)
        raw = self.rfile.read(n) if n else b""
        self._body = self.parse(raw)
        return self._body

    @staticmethod
    def parse(raw):
        if not raw:
            return {}
        try:
            return json.loads(raw)
        except ValueError:
            return {"text": raw.decode(errors="replace")}

    def route(self, method):
        parts = [unquote(p) for p in urlparse(self.path).path.split("/") if p]
        self.body()
        with LOCK:
            d = load()
            if not parts and method == "GET":
                return self.send(200, API)
            if parts[:1] == ["notes"]:
                if len(parts) == 1 and method == "GET":
                    return self.send(200, {"notes": d["notes"]})
                if len(parts) == 1 and method == "POST":
                    b = self.body()
                    text = str(b.get("text", "")).strip()
                    if not text:
                        return self.send(400, {"error": "text is empty"})
                    n = {"id": uuid.uuid4().hex[:8], "text": text, "done": False,
                         "by": b.get("by"), "at": time.strftime("%Y-%m-%dT%H:%M:%S")}
                    d["notes"].append(n)
                    save(d)
                    publish("notes", d["notes"])
                    return self.send(201, n)
                if len(parts) == 2:
                    n = next((x for x in d["notes"] if x["id"] == parts[1]), None)
                    if n is None:
                        return self.send(404, {"error": "no such note"})
                    if method == "PUT":
                        b = self.body()
                        for k in ("text", "done"):
                            if k in b:
                                n[k] = b[k]
                        save(d)
                        publish("notes", d["notes"])
                        return self.send(200, n)
                    if method == "DELETE":
                        d["notes"].remove(n)
                        save(d)
                        publish("notes", d["notes"])
                        return self.send(200, {"deleted": n["id"]})
            if parts[:1] == ["kv"]:
                if len(parts) == 1 and method == "GET":
                    return self.send(200, {"keys": sorted(d["kv"])})
                if len(parts) == 2 and method == "GET":
                    if parts[1] not in d["kv"]:
                        return self.send(404, {"error": "unset", "key": parts[1]})
                    return self.send(200, {"key": parts[1], "value": d["kv"][parts[1]]})
                if len(parts) == 2 and method in ("PUT", "POST"):
                    b = self.body()
                    d["kv"][parts[1]] = b.get("value", b)
                    save(d)
                    if parts[1].startswith("ack-"):
                        self.ack(parts[1], d["kv"][parts[1]])
                    seq = publish(parts[1], d["kv"][parts[1]])
                    return self.send(200, {"key": parts[1], "value": d["kv"][parts[1]], "seq": seq})
                if len(parts) == 3 and parts[2] == "add" and method == "POST":
                    b = self.body()
                    v = d["kv"].get(parts[1])
                    v = dict(v) if isinstance(v, dict) else {}
                    for k, n in b.items():
                        if isinstance(n, (int, float)) and not isinstance(n, bool):
                            v[k] = (v.get(k) if isinstance(v.get(k), (int, float)) else 0) + n
                    d["kv"][parts[1]] = v
                    save(d)
                    seq = publish(parts[1], v)
                    return self.send(200, {"key": parts[1], "value": v, "seq": seq})
            if parts == ["pc"] and method == "GET":
                return self.send(200, {
                    "time": time.strftime("%Y-%m-%dT%H:%M:%S"),
                    "uptime_s": int(time.time() - STARTED),
                    "load": round(os.getloadavg()[0], 2),
                    "disk_free_gb": round(shutil.disk_usage(HERE).free / 1e9, 1),
                })
        if parts == ["events"] and method == "GET":
            return self.events()
        if parts == ["acks"] and method == "GET":
            return self.send(200, {"acks": ACKS})
        if parts[:1] == ["photos"] and method == "GET":
            names = sorted(n for n in os.listdir(PHOTOS) if n.endswith(".jpg"))
            if len(parts) == 1:
                return self.send(200, {"photos": [{"name": n, "url": "/photos/" + n} for n in names]})
            if len(parts) == 2 and parts[1] in names:
                with open(os.path.join(PHOTOS, parts[1]), "rb") as f:
                    return self.send(200, raw=f.read(), ctype="image/jpeg")
        return self.send(404, {"error": "not here; GET / lists what is"})

    def ack(self, key, v):
        """A device saying it saw change `seq` (the check's script writes
        {seq} to ack-<device> when a push arrives): the time from the change
        to here."""
        seq = v.get("seq") if isinstance(v, dict) else None
        e = next((e for e in EVENTS if e["seq"] == seq), None)
        if e:
            ACKS.append({"device": key[4:], "seq": seq, "topic": e["topic"],
                         "ms": round((time.time() - e["at"]) * 1000)})

    def events(self):
        """Server-sent events from `?since=<seq>` (default: from now)."""
        from urllib.parse import parse_qs
        q = parse_qs(urlparse(self.path).query)
        with CHANGED:
            last = int(q.get("since", [EVENTS[-1]["seq"] if EVENTS else 0])[0])
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream")
        self.send_header("Cache-Control", "no-cache")
        self.end_headers()
        try:
            while True:
                with CHANGED:
                    CHANGED.wait_for(lambda: EVENTS and EVENTS[-1]["seq"] > last, timeout=15)
                    new = [e for e in EVENTS if e["seq"] > last]
                for e in new:
                    self.wfile.write(("data: " + json.dumps(e, ensure_ascii=False) + "\n\n").encode())
                    last = e["seq"]
                if not new:
                    self.wfile.write(b": still here\n\n")
                self.wfile.flush()
        except (BrokenPipeError, ConnectionResetError):
            pass

    def do_GET(self):
        self.route("GET")

    def do_POST(self):
        self.route("POST")

    def do_PUT(self):
        self.route("PUT")

    def do_DELETE(self):
        self.route("DELETE")


if __name__ == "__main__":
    os.makedirs(os.path.dirname(LOG), exist_ok=True)
    print(f"Host on http://127.0.0.1:{PORT}", flush=True)
    ThreadingHTTPServer(("127.0.0.1", PORT), Handler).serve_forever()
