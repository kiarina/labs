"""Launch a Windows lab app on a new, never-activated Win32 desktop.

Run in a logged-in desktop session with pythonw, passing the lab executable
and a fresh output directory. The output folder contains the probe
screenshots and results.json. Requires Pillow; never switches desktops.
"""
import argparse
import base64
import ctypes as ct
from ctypes import wintypes as wt
import io
import json
import os
from pathlib import Path
import socket
import subprocess
import sys
import time
import traceback
from urllib.request import Request, urlopen
import uuid

from PIL import Image, ImageChops

user = ct.WinDLL("user32", use_last_error=True)
kernel = ct.WinDLL("kernel32", use_last_error=True)


def native(lib, name, result, *args):
    fn = getattr(lib, name)
    fn.restype = result
    fn.argtypes = list(args)
    return fn


class Startup(ct.Structure):
    _fields_ = [
        ("cb", wt.DWORD), ("reserved", wt.LPWSTR), ("desktop", wt.LPWSTR),
        ("title", wt.LPWSTR), ("x", wt.DWORD), ("y", wt.DWORD),
        ("width", wt.DWORD), ("height", wt.DWORD), ("columns", wt.DWORD),
        ("rows", wt.DWORD), ("fill", wt.DWORD), ("flags", wt.DWORD),
        ("show", wt.WORD), ("reserved_count", wt.WORD),
        ("reserved_bytes", ct.c_void_p), ("stdin", wt.HANDLE),
        ("stdout", wt.HANDLE), ("stderr", wt.HANDLE),
    ]


class Process(ct.Structure):
    _fields_ = [("process", wt.HANDLE), ("thread", wt.HANDLE),
                ("pid", wt.DWORD), ("tid", wt.DWORD)]


# No DESKTOP_SWITCHDESKTOP permission is requested.
DESKTOP_ACCESS = 0x0001 | 0x0002 | 0x0040 | 0x0080
create_desktop = native(user, "CreateDesktopW", wt.HANDLE, wt.LPCWSTR,
                        ct.c_void_p, ct.c_void_p, wt.DWORD, wt.DWORD, ct.c_void_p)
open_input = native(user, "OpenInputDesktop", wt.HANDLE, wt.DWORD, wt.BOOL, wt.DWORD)
close_desktop = native(user, "CloseDesktop", wt.BOOL, wt.HANDLE)
get_info = native(user, "GetUserObjectInformationW", wt.BOOL, wt.HANDLE,
                  ct.c_int, ct.c_void_p, wt.DWORD, ct.POINTER(wt.DWORD))
create_process = native(kernel, "CreateProcessW", wt.BOOL, wt.LPCWSTR, wt.LPWSTR,
                        ct.c_void_p, ct.c_void_p, wt.BOOL, wt.DWORD, ct.c_void_p,
                        wt.LPCWSTR, ct.POINTER(Startup), ct.POINTER(Process))
close_handle = native(kernel, "CloseHandle", wt.BOOL, wt.HANDLE)
wait = native(kernel, "WaitForSingleObject", wt.DWORD, wt.HANDLE, wt.DWORD)
kill = native(kernel, "TerminateProcess", wt.BOOL, wt.HANDLE, wt.UINT)
callback = ct.WINFUNCTYPE(wt.BOOL, wt.HWND, wt.LPARAM)
enumerate_windows = native(user, "EnumDesktopWindows", wt.BOOL, wt.HANDLE, callback, wt.LPARAM)
window_pid = native(user, "GetWindowThreadProcessId", wt.DWORD, wt.HWND, ct.POINTER(wt.DWORD))


def desktop_name(handle):
    name = ct.create_unicode_buffer(256)
    needed = wt.DWORD()
    if not get_info(handle, 2, name, ct.sizeof(name), ct.byref(needed)):
        raise ct.WinError(ct.get_last_error())
    return name.value


def windows(handle, pid):
    found = []

    @callback
    def visit(hwnd, _):
        owner = wt.DWORD()
        window_pid(hwnd, ct.byref(owner))
        if owner.value == pid:
            found.append(hwnd)
        return True

    if not enumerate_windows(handle, visit, 0):
        raise ct.WinError(ct.get_last_error())
    return len(found)


def probe(port, out, result):
    base = 'http://127.0.0.1:' + str(port)

    def call(path, data=None, timeout=12):
        with urlopen(Request(base + path, data=data), timeout=timeout) as response:
            return json.load(response)

    def tool(name, args):
        r = call('/tool?name=' + name, json.dumps(args).encode())
        if not r['ok']:
            raise ValueError(r['text'])
        return r

    def snap(name):
        result[name + '_view_images'] = tool('canvas_view', {})['images']
        r = call('/snapshot?inline=1&name=' + name)
        png = base64.b64decode(r['png'])
        (out / (name + '.png')).write_bytes(png)
        return Image.open(io.BytesIO(png)).convert('RGB')

    def colors(im):
        w, h = im.size
        return [im.getpixel((round(w * f), h // 2)) for f in (.25, .75)]

    for _ in range(80):
        try:
            call('/state', timeout=1)
            break
        except OSError:
            time.sleep(.3)
    else:
        raise RuntimeError("control port never became ready")

    tool('canvas_clear', {'background':'#118833'})
    tool('canvas_put', {'elements': [{'id':'page','type':'web','x':'50%','w':'50%',
                                     'y':0,'h':'100%', 'html':
                                     '<body style="background:#dd1133">First page</body>'}]})
    time.sleep(1.5)
    a = snap('before')
    result['before_rgb'] = colors(a)
    tool('canvas_put', {'elements':[{'id':'flag','type':'svg','x':0,'y':0,
                                     'w':'50%','h':'100%','markup':
                                     '<svg viewBox="0 0 100 100"><rect width="100" '
                                     'height="100" fill="#eed011"/></svg>'}]})
    result['page_edit'] = tool('canvas_web_eval',{'id':'page','js':
        "document.body.style.background='#1144dd';document.body.innerText='Edited';document.body.innerText"})['text']
    time.sleep(.7)
    b = snap('edited')
    result['edited_rgb'] = colors(b)
    result['size'] = list(b.size)

    tool('canvas_clear', {'background':'#171717'})
    tool('canvas_put', {'elements':[
        {'id':'room','type':'world','x':0,'y':0,'w':'100%','h':'100%',
         'sky':'#90a8dd','cam_x':0,'cam_y':1,'cam_z':-3,'look_x':0,'look_y':.7,'look_z':0},
        {'id':'cube','type':'box','in':'room','x':0,'y':.7,'z':0,
         'w':1,'h':1,'d':1,'color':'#ee1133'}]})
    time.sleep(3)
    c = snap('world')
    tool('canvas_update', {'id':'cube','props':{'color':'#11ee55'}})
    time.sleep(1)
    d = snap('world-edited')
    result['world_center_rgb'] = [im.getpixel((im.width//2, im.height//2)) for im in (c,d)]
    result['world_change_bounds'] = ImageChops.difference(c, d).getbbox()
    for observed, expected in zip(colors(a) + colors(b),
                                  [(17, 136, 51), (221, 17, 51),
                                   (238, 208, 17), (17, 68, 221)]):
        if any(abs(x - y) > 12 for x, y in zip(observed, expected)):
            raise ValueError(f'wrong rendered RGB: {observed}, expected {expected}')
    (r1, g1, _), (r2, g2, _) = result['world_center_rgb']
    if not (r1 > g1 + 60 and g2 > r2 + 60):
        raise ValueError("the world's cube did not change from red to green")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('executable', type=Path)
    parser.add_argument('output', type=Path)
    args = parser.parse_args()
    exe, out = args.executable.resolve(), args.output.resolve()
    out.mkdir(parents=True, exist_ok=False)
    result = {}
    private = current = None
    process = Process()
    try:
        with socket.socket() as sock:
            sock.bind(('127.0.0.1', 0))
            port = sock.getsockname()[1]
        current = open_input(0, False, 0x0001 | 0x0040)
        if not current:
            raise ct.WinError(ct.get_last_error())
        result['input_before'] = desktop_name(current)
        name = 'CanvasLab-' + uuid.uuid4().hex
        private = create_desktop(name, None, None, 0, DESKTOP_ACCESS, None)
        if not private:
            raise ct.WinError(ct.get_last_error())
        # Older binaries predate NO_SPIRIT. Supply a system command that
        # exits immediately instead of connecting to a model.
        dummy_cli = Path(os.environ['WINDIR']) / 'System32/hostname.exe'
        os.environ.update(NO_SPIRIT='1', CODEX_BIN=str(dummy_cli), START_MODE='canvas',
                          CONTROL_PORT=str(port), LOG_DIR=str(out),
                          WEBVIEW2_USER_DATA_FOLDER=str(out/'web-profile'))
        si = Startup()
        si.cb = ct.sizeof(si)
        si.desktop = 'WinSta0\\' + name
        cmd = ct.create_unicode_buffer(subprocess.list2cmdline([str(exe)]))
        if not create_process(str(exe), cmd, None, None, False, 0, None,
                              str(out), ct.byref(si), ct.byref(process)):
            raise ct.WinError(ct.get_last_error())
        try:
            probe(port, out, result)
        finally:
            result['process_alive'] = wait(process.process, 0) == 258
            result['windows_on_private'] = windows(private, process.pid)
            result['windows_on_original'] = windows(current, process.pid)
            active = open_input(0, False, 0x0001 | 0x0040)
            if active:
                try:
                    result['input_after'] = desktop_name(active)
                finally:
                    close_desktop(active)
        if not (result['windows_on_private'] > 0 and result['windows_on_original'] == 0):
            raise RuntimeError("lab windows are not confined to the private desktop")
        if result.get('input_after') != result['input_before']:
            raise RuntimeError("the input desktop changed during this sample")
    except Exception:
        result['error'] = traceback.format_exc()
    finally:
        if process.process:
            if wait(process.process, 0) == 258:
                kill(process.process, 0)
                wait(process.process, 5000)
            close_handle(process.thread)
            close_handle(process.process)
        if private:
            close_desktop(private)
        if current:
            close_desktop(current)
        (out / 'results.json').write_text(json.dumps(result, indent=2), encoding='utf-8')
    return int('error' in result)


if __name__ == '__main__':
    sys.exit(main())
