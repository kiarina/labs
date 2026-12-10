"""A client of `speech worker` (speech.cpp's JSON Lines protocol, docs/worker.md): one process, one model, requests
answered one at a time, each answer's chunks timed as they arrive."""

from __future__ import annotations

import base64
import json
import os
import subprocess
import sys
import threading
import time
from dataclasses import dataclass, field
from pathlib import Path

import numpy as np

HERE = Path(__file__).resolve().parent
SPEECH = Path(os.environ.get("SPEECH_BIN", HERE / "vendor/speech.cpp/build/speech"))


def footprint_gb(pid: int) -> float:
    """Memory in GB: on macOS the process's phys_footprint (the GPU's memory is the process's on Apple silicon); on
    Windows the whole NVIDIA GPU's memory in use (nvidia-smi), which includes every other program's."""
    if sys.platform == "win32":
        out = subprocess.run(["nvidia-smi", "--query-gpu=memory.used", "--format=csv,noheader,nounits"],
                             capture_output=True, text=True).stdout
        return float(out.split()[0]) / 1024
    out = subprocess.run(["footprint", "-p", str(pid)], capture_output=True, text=True).stdout
    for line in out.splitlines():
        if "phys_footprint:" in line:
            value, unit = line.split("phys_footprint:")[1].split()[:2]
            return float(value) * {"KB": 1e-6, "MB": 1e-3, "GB": 1.0}[unit]
    return float("nan")


@dataclass
class Answer:
    id: str
    sent: float
    chunks: list[tuple[float, np.ndarray]] = field(default_factory=list)  # (perf_counter, samples)
    end: dict | None = None
    done: threading.Event = field(default_factory=threading.Event)

    @property
    def first(self) -> float | None:
        return self.chunks[0][0] if self.chunks else None

    @property
    def audio(self) -> np.ndarray:
        return np.concatenate([c for _, c in self.chunks]) if self.chunks else np.zeros(0, np.float32)


class Worker:
    def __init__(self, model: str, voices: dict[str, str] | None = None, extra: list[str] | None = None):
        args = [str(SPEECH), "worker", model]  # SPEECH_BIN: speech.exe of a release on Windows
        for name, path in (voices or {}).items():
            args += ["--add-voice", f"{name}={path}"]
        started = time.perf_counter()
        self.proc = subprocess.Popen(args + (extra or []), stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                     stderr=subprocess.DEVNULL, text=True, encoding="utf-8", bufsize=1)
        self.answers: dict[str, Answer] = {}
        self.lock = threading.Lock()
        self.ready = threading.Event()
        self.info: dict = {}
        self._next = 0
        threading.Thread(target=self._read, daemon=True).start()
        if not self.ready.wait(600):
            raise RuntimeError("speech worker did not become ready")
        self.load_seconds = time.perf_counter() - started
        self.sample_rate = int(self.info["model"]["sample_rate"])

    def _read(self):
        for line in self.proc.stdout:
            now = time.perf_counter()
            msg = json.loads(line)
            kind = msg["type"]
            if kind == "ready":
                self.info = msg
                self.ready.set()
                continue
            if kind == "fatal":
                raise RuntimeError(msg)
            answer = self.answers.get(msg.get("id"))
            if answer is None:
                continue
            if kind == "chunk":
                pcm = np.frombuffer(base64.b64decode(msg["pcm"]), dtype="<i2").astype(np.float32) / 32768
                answer.chunks.append((now, pcm))
            elif kind in ("end", "error", "cancelled"):
                answer.end = msg
                answer.done.set()

    def send(self, obj: dict):
        with self.lock:
            self.proc.stdin.write(json.dumps(obj, ensure_ascii=False) + "\n")
            self.proc.stdin.flush()

    def synthesize(self, text: str, **options) -> Answer:
        """Sends a request and returns at once; wait on `answer.done`."""
        with self.lock:
            self._next += 1
            rid = f"r{self._next}"
        answer = Answer(rid, time.perf_counter())
        self.answers[rid] = answer
        self.send({"type": "synthesize", "id": rid, "text": text, **options})
        return answer

    def cancel(self, answer: Answer):
        self.send({"type": "cancel", "id": answer.id})

    def say(self, text: str, **options) -> Answer:
        answer = self.synthesize(text, **options)
        answer.done.wait()
        if answer.end["type"] != "end":
            raise RuntimeError(answer.end)
        return answer

    def footprint_gb(self) -> float:
        return footprint_gb(self.proc.pid)

    def close(self):
        try:
            self.proc.stdin.close()
            self.proc.wait(30)
        except Exception:
            self.proc.kill()
