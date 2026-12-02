"""Plays Sol's quick-press quiz (Part 20) from several devices at once: the
first device makes a room, the others join with its code, then each round
every device presses at the same moment, and the winner shown on every
screen is compared. Results go to work/logs/<name>/play.json.

python3 play_check.py <name> <scene> <device>:<port> ...
"""
import json
import os
import sys
import threading
import time
import urllib.parse
import urllib.request

NAME, SCENE = sys.argv[1], sys.argv[2]
DEVICES = [(d.split(":")[0], int(d.split(":")[1])) for d in sys.argv[3:]]
HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, "work", "logs", NAME)
NAMES = ["ママ", "パパ", "こども", "ばあば"]


def tool(port, name, args):
    data = json.dumps(args, ensure_ascii=False).encode()
    r = urllib.request.Request(f"http://127.0.0.1:{port}/tool?" + urllib.parse.urlencode({"name": name}), data=data)
    with urllib.request.urlopen(r, timeout=60) as res:
        return json.loads(res.read())["text"]


def js(port, code):
    return tool(port, "canvas_web_eval", {"id": "family-quiz", "js": code})


def text(port, id_):
    return js(port, f"(document.getElementById('{id_}')||{{}}).textContent")


def tap(port, id_):
    return js(port, f"var e=document.getElementById('{id_}'); if(e){{e.dispatchEvent(new PointerEvent('pointerdown',{{bubbles:true}})); e.click();}} !!e")


def main():
    os.makedirs(OUT, exist_ok=True)
    out = {"devices": [d for d, _ in DEVICES], "rounds": []}
    for _, port in DEVICES:
        tool(port, "canvas_load", {"name": SCENE})
    time.sleep(3)
    host = DEVICES[0][1]
    js(host, f"document.getElementById('name').value='{NAMES[0]}'; document.getElementById('entry-form').requestSubmit(); 1")
    time.sleep(2)
    code = text(host, "code-value").strip()
    out["code"] = code
    for i, (_, port) in enumerate(DEVICES[1:], 1):
        tap(port, "join-tab")
        js(port, f"document.getElementById('name').value='{NAMES[i]}'; document.getElementById('room-input').value='{code}'; "
                 "document.getElementById('entry-form').requestSubmit(); 1")
    time.sleep(2)
    out["roster"] = {d: text(p, "roster") for d, p in DEVICES}
    for r in range(3):
        for _ in range(3):
            if js(DEVICES[-1][1], "!document.getElementById('buzz').disabled && !document.getElementById('buzz').hidden") == "true":
                break
            tap(host, "advance")
            time.sleep(1.2)
        question = text(host, "question")
        ts = [threading.Thread(target=tap, args=(p, "buzz")) for _, p in DEVICES]
        for t in ts:
            t.start()
        for t in ts:
            t.join()
        time.sleep(1.5)
        shown = {d: text(p, "result-main") for d, p in DEVICES}
        out["rounds"].append({"question": question, "winner_on_each": shown,
                              "same": len(set(shown.values())) == 1})
        for d, p in DEVICES:
            urllib.request.urlopen(urllib.request.Request(
                f"http://127.0.0.1:{p}/snapshot?name=" + urllib.parse.quote(f"{NAME}/{d}-r{r + 1}"), data=b""))
        tap(host, "advance")
        time.sleep(1.2)
    with open(os.path.join(OUT, "play.json"), "w") as f:
        json.dump(out, f, indent=1, ensure_ascii=False)
    print(json.dumps(out, ensure_ascii=False, indent=1))


if __name__ == "__main__":
    main()
