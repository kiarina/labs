"""Model-free check of screens kept as folders (Part 21): a screen whose page
and script are inside its JSON is loaded and saved again as a folder
(scene.json + the page's HTML + the script's .js, the JSON naming them),
loaded from the folder (files read before the canvas is made), its page and
script edited in place with canvas_file (what came from them reloads), and
the wrong edits refused. Results go to work/logs/<name>/files.json.

NO_SPIRIT=1 CONTROL_PORT=8813 mise run run
python3 files_check.py [name] [port] [ready-made screen] [web element id]
"""

import json
import os
import sys
import time
import urllib.parse
import urllib.request

NAME = sys.argv[1] if len(sys.argv) > 1 else "files"
PORT = int(sys.argv[2]) if len(sys.argv) > 2 else 8813
SRC = sys.argv[3] if len(sys.argv) > 3 else "family-buzzer"
PAGE = sys.argv[4] if len(sys.argv) > 4 else "family-quiz"
B = f"http://127.0.0.1:{PORT}"
HERE = os.path.dirname(os.path.abspath(__file__))
OUT = os.path.join(HERE, "work", "logs", NAME)
SAVED = os.path.join(HERE, "work", "scenes")
COPY = SRC + "-files"


def tool(name, args):
    data = json.dumps(args, ensure_ascii=False).encode()
    r = urllib.request.Request(B + "/tool?" + urllib.parse.urlencode({"name": name}), data=data)
    with urllib.request.urlopen(r, timeout=60) as res:
        d = json.loads(res.read())
    return d["text"]


def page(js):
    return tool("canvas_web_eval", {"id": PAGE, "js": js})


def main():
    os.makedirs(OUT, exist_ok=True)
    out = {}
    out["load_single_json"] = tool("canvas_load", {"name": SRC})
    out["save_folder"] = tool("canvas_save", {"name": COPY, "description": f"{SRC} as a folder"})
    folder = os.path.join(SAVED, COPY)
    scene = json.load(open(os.path.join(folder, "scene.json")))
    out["folder_files"] = {f: os.path.getsize(os.path.join(folder, f)) for f in sorted(os.listdir(folder))}
    out["json_page"] = [e.get("html") for e in scene["elements"] if e.get("type") == "web"]
    out["json_scripts"] = scene.get("scripts")
    single = os.path.join(HERE, "scenes", SRC + ".json")
    out["json_bytes"] = {"inside": os.path.getsize(single), "folder": os.path.getsize(os.path.join(folder, "scene.json"))}
    t0 = time.time()
    out["load_folder"] = tool("canvas_load", {"name": COPY})
    out["load_folder_wall_ms"] = round((time.time() - t0) * 1000)
    time.sleep(2)
    view = json.loads(tool("canvas_view", {"image": False}))
    out["view_page"] = [e.get("html") for e in view["elements"] if e.get("type") == "web"]
    out["view_script_files"] = view.get("script_files")
    out["title_before"] = page("document.querySelector('h1')?.textContent")
    # Finding the place to change, without reading the file.
    out["find"] = tool("canvas_file", {"action": "find", "path": f"{COPY}/{PAGE}.html", "query": "家族の早押しクイズ", "around": 30})
    out["find_regex"] = tool("canvas_file", {"action": "find", "path": f"{COPY}/{PAGE}.html", "query": "--accent:#[0-9a-f]+", "regex": True, "around": 20})
    out["read_cut_chars"] = len(tool("canvas_file", {"action": "read", "path": f"{COPY}/{PAGE}.html", "from_line": 1, "to_line": 6}))
    # A part of the page, in place.
    out["read_head"] = tool("canvas_file", {"action": "read", "path": f"{COPY}/{PAGE}.html", "from_line": 1, "to_line": 6})
    out["edit_page"] = tool("canvas_file", {"action": "edit", "path": f"{COPY}/{PAGE}.html",
                                            "old": "家族の早押しクイズ</h1>", "new": "わが家の早押しクイズ</h1>"})
    time.sleep(2)
    out["title_after"] = page("document.querySelector('h1')?.textContent")
    # A part of the script.
    scripts = scene.get("scripts") or {}
    if scripts:
        sid, ref = next(iter(scripts.items()))
        out["edit_script"] = tool("canvas_file", {"action": "edit", "path": f"{COPY}/{ref[2:]}",
                                                  "old": "function configureQuestions() {",
                                                  "new": "sg.set('edited_by_file', true);\nfunction configureQuestions() {"})
        time.sleep(1)
        out["script_ran_again"] = json.loads(urllib.request.urlopen(B + "/state").read())["behaviors"]["state"].get("edited_by_file")
    # Several changes in one edit; one that is not found writes nothing.
    f = f"{COPY}/{PAGE}.html"
    before = open(os.path.join(folder, f"{PAGE}.html")).read()
    out["edits_one_missing"] = tool("canvas_file", {"action": "edit", "path": f, "edits": [
        {"old": "わが家の早押しクイズ</h1>", "new": "うちの早押しクイズ</h1>"},
        {"old": "no such text", "new": "x"}]})
    out["edits_one_missing_unchanged"] = open(os.path.join(folder, f"{PAGE}.html")).read() == before
    out["edits_two"] = tool("canvas_file", {"action": "edit", "path": f, "edits": [
        {"old": "わが家の早押しクイズ</h1>", "new": "うちの早押しクイズ</h1>"},
        {"old": "<title>家族の早押しクイズ</title>", "new": "<title>うちの早押しクイズ</title>"}]})
    time.sleep(2)
    out["title_after_two"] = page("document.querySelector('h1')?.textContent + ' / ' + document.title")
    # A page packed on long lines gets a note.
    out["put_long_note"] = tool("canvas_put", {"elements": [{"id": "packed", "type": "web", "x": 0, "y": 0, "w": "10%", "h": "10%",
        "html": "<style>" + "a{color:red}" * 40 + "</style><p>x</p>"}]})
    tool("canvas_remove", {"ids": ["packed"]})
    # Loading again reads the edited files.
    tool("canvas_load", {"name": COPY})
    time.sleep(2)
    out["title_after_reload"] = page("document.querySelector('h1')?.textContent + ' / ' + document.title")
    # Refused.
    out["refused"] = {
        "not_found": tool("canvas_file", {"action": "edit", "path": f"{COPY}/{PAGE}.html", "old": "no such text", "new": "x"}),
        "many": tool("canvas_file", {"action": "edit", "path": f"{COPY}/{PAGE}.html", "old": "<div", "new": "<div"}),
        "outside": tool("canvas_file", {"action": "read", "path": f"{COPY}/../{SRC}.json"}),
        "ready_made": tool("canvas_file", {"action": "write", "path": f"{SRC}/x.html", "text": "x"}),
    }
    req = urllib.request.Request(B + "/snapshot?name=" + urllib.parse.quote(f"{NAME}/edited"), data=b"")
    urllib.request.urlopen(req)
    with open(os.path.join(OUT, "files.json"), "w") as f:
        json.dump(out, f, indent=1, ensure_ascii=False)
    print(json.dumps(out, ensure_ascii=False, indent=1))


if __name__ == "__main__":
    main()
