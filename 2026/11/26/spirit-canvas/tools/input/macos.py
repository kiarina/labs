"""Observe real macOS input routing in a dedicated lab window at its default size."""
import argparse
import json
import subprocess
import time
from pathlib import Path
from urllib.request import Request, urlopen


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--port", type=int, required=True)
    parser.add_argument("--out", type=Path, required=True)
    args = parser.parse_args()
    args.out.mkdir(parents=True, exist_ok=True)
    pid = subprocess.check_output(["lsof", "-tiTCP:" + str(args.port), "-sTCP:LISTEN"], text=True).strip()
    helper = args.out / "window_event"
    subprocess.run(["swiftc", Path(__file__).with_name("window_event.swift"), "-o", helper], check=True)

    def call(path, body=None):
        payload = None if body is None else json.dumps(body).encode()
        with urlopen(Request(f"http://127.0.0.1:{args.port}{path}", data=payload), timeout=10) as response:
            return json.load(response)

    def tool(name, **params):
        reply = call("/tool?name=" + name, params)
        assert reply["ok"], reply
        return reply["text"]

    def event(*parts):
        subprocess.run([helper, pid, *map(str, parts)], check=True)
        time.sleep(.15)

    def click(x, y):
        event("click", x, y)

    def key(code):
        event("key", code)

    def mode(expected):
        actual = call("/state")["mode"]
        assert actual == expected, (actual, expected)

    def tab(chat):
        click(.077 if chat else .21, .092)
        mode("chat" if chat else "canvas")

    def observe(phase):
        state = call("/state")
        data = {"mode": state["mode"], "button_presses": state["behaviors"]["state"].get("presses", 0)}
        for element in state["canvas"]:
            if element["id"] == "game":
                code = "JSON.stringify({downs:h.down,clicks:h.click,keys:h.keys,inputs:h.inputs,value:g.value,focus:document.hasFocus()})"
                data["web"] = json.loads(tool("canvas_web_eval", id="game", js=code))
            elif element["id"] == "field":
                data["field"] = element.get("typed", "")
        print(json.dumps({"phase": phase, **data}), flush=True)
        return data

    start = call("/state")
    if start["model"] is not None or start["canvas"] or start["entries"] or start["mode"] != "canvas":
        raise SystemExit("Start a fresh disposable NO_SPIRIT instance with START_MODE=canvas")
    page = """<input id="g" style="position:fixed;inset:0;width:100%;height:100%;box-sizing:border-box">
    <script>window.h={down:0,click:0,keys:[],inputs:0};
    addEventListener('pointerdown',()=>h.down++); addEventListener('click',()=>h.click++);
    addEventListener('keydown',e=>h.keys.push(e.key)); addEventListener('input',()=>h.inputs++);</script>"""
    tool("canvas_put", elements=[
        dict(type="button", id="button", x="5%", y="12%", w="40%", h="72%", label="Game button",
             notify="none", on={"press": [{"do": "add", "key": "presses"}]}),
        dict(type="web", id="game", x="52%", y="5%", w="46%", h="88%", html=page),
    ])
    time.sleep(1)
    click(.24, .46)
    click(.73, .46)
    key(0)
    visible = observe("web-visible-a")
    assert visible["button_presses"] == 1 and visible["web"]["value"] == "a", visible
    tab(True)
    key(11)
    key(8)
    key(124)
    observe("web-ui-chat-b-c-right")
    click(.24, .46)
    click(.73, .46)
    observe("covered-game-positions")
    click(.28, .94)
    for code in [15, 0, 15, 4]:
        key(code)
    observe("chat-editor-rarh")
    wid = subprocess.check_output([helper, pid, "window"], text=True).strip()
    subprocess.run(["screencapture", "-x", "-o", "-l", wid, args.out / "chat-editor.png"], check=True)
    tab(False)
    click(.24, .46)
    click(.73, .46)
    key(2)
    restored = observe("web-restored-d")
    assert restored["button_presses"] > visible["button_presses"] and "d" in restored["web"]["keys"]
    call("/mode?m=chat", {})
    mode("chat")
    key(14)
    observe("web-programmatic-chat-e")
    tab(False)

    tool("canvas_clear")
    tool("canvas_put", elements=[
        dict(type="input", id="field", x="4%", y="15%", w="80%", h="30%", placeholder="Game text"),
    ])
    click(.25, .32)
    key(0)
    assert observe("field-visible-a")["field"] == "a"
    tab(True)
    key(11)
    observe("field-ui-chat-b")
    tab(False)
    click(.25, .32)
    key(8)
    observe("field-visible-c")
    call("/mode?m=chat", {})
    mode("chat")
    key(2)
    observe("field-programmatic-chat-d")
    click(.28, .94)
    key(14)
    observe("field-chat-editor-e")
    tab(False)
    click(.25, .32)
    key(3)
    key(36)
    observe("field-restored-f-enter")

    tab(True)
    click(.28, .94)
    for number in range(1, 10):
        key(48)
        key(7)
        mode("chat")
        observe(f"chat-tab-{number}-then-x")


if __name__ == "__main__":
    main()
