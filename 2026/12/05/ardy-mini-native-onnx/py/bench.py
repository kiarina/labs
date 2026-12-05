# /// script
# requires-python = ">=3.12"
# dependencies = ["onnxruntime==1.32.0", "tokenizers==0.23.3", "numpy==2.5.5"]
# ///
"""Time ARDY Mini's three ONNX graphs with native ONNX Runtime (no browser).

One "window" is what the browser runtime does per 40 generated frames
(2 seconds at 20 FPS): 10 DDIM denoiser runs and one decoder run. The text
encoder runs once per prompt. Inputs follow the browser runtime's shapes and
masks for a continuation window (10 history tokens + 10 generated tokens),
which is the steady-state case while a body keeps moving.

Usage: uv run py/bench.py <model dir> <provider> [repeats]
  provider: cpu | coreml | coreml-gpu | coreml-ane | cuda | dml
"""

import json
import sys
import time
from pathlib import Path

import numpy as np
import onnxruntime as ort
from tokenizers import Tokenizer


def providers(name: str) -> list:
    if name == "cpu":
        return ["CPUExecutionProvider"]
    if name.startswith("coreml"):
        units = {"coreml": "ALL", "coreml-gpu": "CPUAndGPU", "coreml-ane": "CPUAndNeuralEngine"}[name]
        return [
            ("CoreMLExecutionProvider", {"ModelFormat": "MLProgram", "MLComputeUnits": units}),
            "CPUExecutionProvider",
        ]
    if name == "cuda":
        return ["CUDAExecutionProvider", "CPUExecutionProvider"]
    if name == "dml":
        return ["DmlExecutionProvider", "CPUExecutionProvider"]
    raise SystemExit(f"unknown provider {name}")


def main() -> None:
    model_dir = Path(sys.argv[1])
    provider = sys.argv[2]
    repeats = int(sys.argv[3]) if len(sys.argv) > 3 else 5
    manifest = json.loads((model_dir / "model.json").read_text())
    dims = manifest["dimensions"]
    diffusion = manifest["diffusion"]
    graphs = manifest["graphs"]

    options = ort.SessionOptions()
    options.log_severity_level = 3
    sessions = {}
    timings = {"available": ort.get_available_providers(), "provider": provider, "ort": ort.__version__}
    for name in ("decoder", "text_encoder", "denoiser"):
        started = time.perf_counter()
        sessions[name] = ort.InferenceSession(
            str(model_dir / f"{name}.onnx"), options, providers=providers(provider)
        )
        timings[f"load_{name}_ms"] = round((time.perf_counter() - started) * 1000, 1)
    timings["used"] = {n: s.get_providers()[0] for n, s in sessions.items()}

    tokenizer = Tokenizer.from_file(str(model_dir / "tokenizer" / "tokenizer.json"))
    encoded = tokenizer.encode("A person waves with the right hand.")
    text_inputs = graphs["text_encoder"]["inputs"]
    text_feed = {
        text_inputs["inputIds"]: np.array([encoded.ids], dtype=np.int64),
        text_inputs["attentionMask"]: np.array([encoded.attention_mask], dtype=np.int64),
        text_inputs["tokenTypeIds"]: np.array([encoded.type_ids], dtype=np.int64),
    }

    max_tokens, hybrid_dim, max_frames = dims["max_tokens"], dims["hybrid_dim"], dims["max_frames"]
    history_tokens = dims["history_tokens"]
    history_frames = history_tokens * dims["num_frames_per_token"]
    rng = np.random.default_rng(0)
    x0 = rng.standard_normal((1, max_tokens, hybrid_dim), dtype=np.float32)
    history_mask = np.zeros((1, max_frames), np.float32)
    history_mask[0, :history_frames] = 1
    generation_mask = np.zeros((1, max_frames), np.float32)
    generation_mask[0, history_frames:history_frames + dims["generation_frames"]] = 1
    history_token_mask = np.zeros((1, max_tokens), np.float32)
    history_token_mask[0, :history_tokens] = 1
    generation_token_mask = np.zeros((1, max_tokens), np.float32)
    generation_token_mask[0, history_tokens:history_tokens + dims["generation_tokens"]] = 1
    den = graphs["denoiser"]["inputs"]
    dec = graphs["decoder"]["inputs"]

    def window(text_conditions: np.ndarray) -> tuple[float, float, list[float]]:
        x = x0.copy()
        steps = []
        started = time.perf_counter()
        for inference_index, timestep in enumerate(diffusion["timesteps"]):
            step_started = time.perf_counter()
            pred = sessions["denoiser"].run(None, {
                den["cfgWeight"]: np.array([2.0], np.float32),
                den["x"]: x,
                den["historyLength"]: np.array([history_frames], np.int64),
                den["generationLength"]: np.array([dims["generation_frames"]], np.int64),
                den["historyMask"]: history_mask,
                den["generationMask"]: generation_mask,
                den["historyTokenMask"]: history_token_mask,
                den["generationTokenMask"]: generation_token_mask,
                den["textConditions"]: text_conditions,
                den["timestep"]: np.array([timestep], np.int64),
                den["firstHeadingAngle"]: np.array([0.0], np.float32),
            })[0]
            alpha = diffusion["alphas_cumprod"][timestep]
            prev = diffusion["alphas_cumprod_prev"][timestep]
            eps = (x / np.sqrt(alpha) - pred) / np.sqrt(1 / alpha - 1)
            x = (pred * np.sqrt(prev) + eps * np.sqrt(1 - prev)).astype(np.float32)
            steps.append((time.perf_counter() - step_started) * 1000)
        denoise = (time.perf_counter() - started) * 1000
        started = time.perf_counter()
        pad = np.zeros((1, max_frames), np.float32)
        pad[0, : (history_tokens + dims["generation_tokens"]) * dims["num_frames_per_token"]] = 1
        sessions["decoder"].run(None, {
            dec["hybridTokens"]: x,
            dec["motionPadMask"]: pad,
            dec["globalTranslation"]: np.zeros((1, 3), np.float32),
        })
        decode = (time.perf_counter() - started) * 1000
        return denoise, decode, steps

    runs = []
    for index in range(repeats + 1):
        started = time.perf_counter()
        text_conditions = sessions["text_encoder"].run(None, text_feed)[0]
        text_ms = (time.perf_counter() - started) * 1000
        denoise, decode, steps = window(text_conditions)
        runs.append({
            "text_ms": round(text_ms, 1),
            "denoise_ms": round(denoise, 1),
            "decode_ms": round(decode, 1),
            "window_ms": round(denoise + decode, 1),
            "step_ms": [round(s, 1) for s in steps],
        })
    timings["first"] = runs[0]
    rest = runs[1:]
    timings["repeats"] = rest
    timings["window_ms_median"] = float(np.median([r["window_ms"] for r in rest]))
    timings["text_ms_median"] = float(np.median([r["text_ms"] for r in rest]))
    print(json.dumps(timings, indent=1))


if __name__ == "__main__":
    main()
