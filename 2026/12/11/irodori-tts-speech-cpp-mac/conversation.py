#!/usr/bin/env python3
"""A short call of six replies, spoken as Spirits Garden's call speaks (each reply's transcript arrives a few characters
at a time at the pace of a real call, is cut into spans by the app's rule, and the spans are made in order and played
back to back), on Irodori-TTS v5 / v5-mf through `speech worker` and on qwentts.cpp (Qwen3-TTS 1.7B Base, ICL: the
engine of the app today) through its `tts-server`.

For every reply: when its voice starts (from its first character), the gaps, and the audio, also written "as heard": a
beep where the reply's text starts arriving, the wait, then the voice where it would play.

    uv run conversation.py --ref voice.wav --ref-text "its words"
    # qwentts.cpp: QWENTTS_SERVER (tts-server), QWENTTS_TALKER and QWENTTS_CODEC (its .gguf files)
"""

from __future__ import annotations

import argparse
import base64
import http.client
import json
import math
import os
import queue
import subprocess
import tempfile
import threading
import time
from pathlib import Path

import numpy as np
import soundfile as sf

from call import STYLE, boundary
from worker import HERE, Worker

REPLIES = [
    "うん、聞こえてるよ。どうしたの？",
    "そっか、今日は朝から雨だったもんね。駅まで歩くの、大変だったでしょう。",
    "えっとね、明日の予定だけど、午前中は打ち合わせがいくつか入っていて、お昼からは空いてるよ。午後に行くなら、夕方の少し前がちょうどいいと思う。",
    "あはは、それはびっくりするね。",
    "なるほど。じゃあ、先にお店の場所を調べておくね。駅の東口から歩いてすぐのところだったはず。",
    "うん、わかった。また何かあったら、いつでも声をかけてね。",
]
CONFIGS = {
    "v5-steps40": ("speech", "irodori-tts-v5", {}, 0.0),
    "v5-steps20": ("speech", "irodori-tts-v5", {"steps": 20}, 0.0),
    "v5-mf": ("speech", "irodori-tts-v5-mf", {}, 0.0),
    "qwentts-hold1s": ("qwentts", None, {}, 1.0),  # the app holds 1 s after the first audio today
}
OUT_RATE = 48000


def cadence(text: str):
    """The recorded call's cumulative fractions (schedules.json), stretched to this text's length."""
    c = json.loads((HERE / "schedules.json").read_text())["ja"]
    scale = len(text) / c["source_characters"]
    return [(item["t"] * scale, item["fraction"]) for item in c["arrivals"]]


class SpeechCpp:
    def __init__(self, model, options, ref):
        self.worker = Worker(model, {"v": ref})
        self.options = options
        self.rate = self.worker.sample_rate
        self.worker.say("こんにちは。", voice="v", instructions=STYLE, seed=0, **options)

    def reply(self, spans: queue.Queue, seed: int, arrivals: list):
        answers = []
        while (piece := spans.get()) is not None:
            answers.append(self.worker.synthesize(piece, voice="v", instructions=STYLE, seed=seed, **self.options))
        for a in answers:
            a.done.wait()
            arrivals.extend(a.chunks)

    def close(self):
        self.worker.close()


class Qwentts:
    PORT = 18091

    def __init__(self, ref, ref_text):
        self.rate = 24000
        self.log = open(HERE / "output/qwentts-server.log", "w")
        self.proc = subprocess.Popen([os.environ["QWENTTS_SERVER"], "--model", os.environ["QWENTTS_TALKER"],
                                      "--codec", os.environ["QWENTTS_CODEC"], "--port", str(self.PORT)],
                                     stdout=self.log, stderr=subprocess.STDOUT)
        for _ in range(600):
            try:
                self._request("GET", "/v1/models")
                break
            except OSError:
                time.sleep(0.5)
        wav = Path(tempfile.mkdtemp()) / "ref24k.wav"
        audio, rate = sf.read(ref, dtype="float32")
        if audio.ndim > 1:
            audio = audio.mean(axis=1)
        n = int(len(audio) * 24000 / rate)  # linear resampling to 24 kHz mono (no afconvert on Windows)
        sf.write(wav, np.interp(np.arange(n) * rate / 24000, np.arange(len(audio)), audio), 24000, subtype="PCM_16")
        status, data = self._request("POST", "/v1/audio/voices", {"name": "v", "ref_text": ref_text,
                                                                   "wav_b64": base64.b64encode(wav.read_bytes()).decode()})
        assert status == 200, data
        self._stream("こんにちは。", 0, lambda t, p: None)

    def _request(self, method, path, body=None):
        conn = http.client.HTTPConnection("127.0.0.1", self.PORT, timeout=600)
        conn.request(method, path, json.dumps(body) if body is not None else None, {"Content-Type": "application/json"})
        r = conn.getresponse()
        return r.status, r.read()

    def _stream(self, text, seed, on_pcm):
        body = {"model": "x", "input": text, "voice": "v", "language": "Japanese", "response_format": "pcm", "seed": seed}
        conn = http.client.HTTPConnection("127.0.0.1", self.PORT, timeout=600)
        conn.request("POST", "/v1/audio/speech", json.dumps(body), {"Content-Type": "application/json"})
        r = conn.getresponse()
        pending = b""
        while data := r.read1(65536):
            pending += data
            usable = len(pending) - len(pending) % 2
            if usable:
                on_pcm(time.perf_counter(), np.frombuffer(pending[:usable], "<i2").astype(np.float32) / 32768)
                pending = pending[usable:]

    def reply(self, spans: queue.Queue, seed: int, arrivals: list):
        while (piece := spans.get()) is not None:  # one span at a time, in order, as voice_clone_tts does
            self._stream(piece, seed, lambda t, p: arrivals.append((t, p)))

    def close(self):
        self.proc.terminate()
        self.proc.wait(30)
        self.log.close()


def speak(engine, text: str, seed: int):
    spans: queue.Queue = queue.Queue()
    state = {"text": "", "cursor": 0, "closed": False}
    start = time.perf_counter() + 0.05

    def cut():
        while n := boundary(state["text"][state["cursor"]:], state["closed"]):
            spans.put(state["text"][state["cursor"]: state["cursor"] + n])
            state["cursor"] += n

    def producer():
        cursor = 0
        for t, fraction in cadence(text):
            time.sleep(max(0.0, start + t - time.perf_counter()))
            through = min(len(text), math.ceil(len(text) * fraction))
            if through > cursor:
                state["text"] += text[cursor:through]
                cursor = through
                cut()
        state["text"] += text[cursor:]
        state["closed"] = True
        cut()
        spans.put(None)

    threading.Thread(target=producer, daemon=True).start()
    arrivals: list = []
    engine.reply(spans, seed, arrivals)
    return start, arrivals


def heard(start, arrivals, rate, hold):
    """(voice start, gaps, the audio as heard from the reply's first character, the voice alone)."""
    first = arrivals[0][0] - start
    play = first + hold
    t, gaps, pieces = play, 0.0, []
    for at, pcm in arrivals:
        at -= start
        if at > t:
            if at - t >= 0.02:
                gaps += at - t
            pieces.append((t, np.zeros(int((at - t) * rate), np.float32)))
            t = at
        pieces.append((t, pcm))
        t += len(pcm) / rate
    voice = np.concatenate([np.concatenate([p for _, p in pieces])])
    out = np.concatenate([np.zeros(int(play * rate), np.float32), voice])
    if rate != OUT_RATE:
        out = np.interp(np.arange(int(len(out) * OUT_RATE / rate)) * rate / OUT_RATE, np.arange(len(out)), out).astype(np.float32)
    return play, gaps, out, np.concatenate([p for _, p in arrivals])


def beep():
    t = np.arange(int(0.12 * OUT_RATE)) / OUT_RATE
    return (0.25 * np.sin(2 * np.pi * 880 * t) * np.hanning(len(t))).astype(np.float32)


def main() -> None:
    p = argparse.ArgumentParser()
    p.add_argument("--ref", required=True, help="The voice's reference WAVE (any rate).")
    p.add_argument("--ref-text", required=True, help="Its words (qwentts.cpp's ICL needs them).")
    p.add_argument("--configs", nargs="*", default=list(CONFIGS))
    p.add_argument("--seeds", type=int, nargs="*", default=[42, 43, 44])
    p.add_argument("--label", default="tyc02")
    p.add_argument("--replies", type=int, nargs="*", help="Only these replies (their index), for a quick run.")
    args = p.parse_args()
    out_dir = HERE / "output" / f"conversation-{args.label}"
    out_dir.mkdir(parents=True, exist_ok=True)
    rows = []
    for config in args.configs:
        kind, model, options, hold = CONFIGS[config]
        engine = SpeechCpp(model, options, args.ref) if kind == "speech" else Qwentts(args.ref, args.ref_text)
        for seed in args.seeds:
            call = []
            for i, text in enumerate(REPLIES):
                if args.replies and i not in args.replies:
                    continue
                start, arrivals = speak(engine, text, seed)
                play, gaps, audio, voice = heard(start, arrivals, engine.rate, hold)
                sf.write(out_dir / f"{config}-s{seed}-r{i}.wav", voice, engine.rate, subtype="PCM_16")
                row = {"config": config, "seed": seed, "reply": i, "chars": len(text),
                       "first_audio_s": round(arrivals[0][0] - start, 3), "voice_starts_s": round(play, 3),
                       "gaps_s": round(gaps, 3), "audio_s": round(len(voice) / engine.rate, 2),
                       # Each piece of audio as it came (seconds from the first character, samples): what
                       # startup_policy.py plays again under other ways of starting the voice.
                       "rate": engine.rate,
                       "arrivals": [[round(at - start, 4), len(pcm)] for at, pcm in arrivals]}
                rows.append(row)
                print(json.dumps(row, ensure_ascii=False), flush=True)
                call += [beep(), audio, np.zeros(int(1.2 * OUT_RATE), np.float32)]
                time.sleep(0.5)
            if seed == args.seeds[0]:
                sf.write(out_dir / f"heard-{config}.wav", np.clip(np.concatenate(call), -1, 1), OUT_RATE, subtype="PCM_16")
        engine.close()
    (out_dir / "results.json").write_text(json.dumps({"replies": REPLIES, "rows": rows}, ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()
