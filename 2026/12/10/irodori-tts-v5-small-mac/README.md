# Irodori-TTS v5-Small on Apple Silicon (MPS / CPU)

[Irodori-TTS v5-Small](https://huggingface.co/Aratako/Irodori-TTS-v5-Small)（2026-12-07 公開、約 1.19B、MIT）を Mac で動かし、速さ・メモリ・読みを測ります。
公式には Mac の速さの数字が無く、量子化版は CUDA でしか確かめられていないためです。

前の Qwen3-TTS の lab（[ggml の比較](../../../10/23/qwen3-tts-ggml-compare/README.md)）と同じく、手元のアプリで声を作る候補として見ています。

## Purpose

- Mac の GPU（MPS）と CPU で、実時間の何倍で作れるか。モデルの読み込み時間とメモリ
- 既定の 40 ステップを 20 に減らすとどれだけ速くなるか
- 声を文章で作る（Voice caption・Style caption）、タグ、参照の声をまねる、の各使い方で読みが崩れないか（Whisper の書き起こしで補助的に見る。質は聞いて判断する）

## Summary

2026-12-10。Mac Studio（Apple M4 Max・128 GB）、macOS 27.2、PyTorch 2.10.0、upstream commit `8761685`。seed 0、各 2 回（1 回目は温め）。値は 2 回目。

| 設定 | 実時間に対する倍率（2 回目） | 例: 17.6 秒のナレーション |
|---|---|---|
| MPS fp32・40 ステップ（既定） | 0.29〜0.39 | 5.0 秒 |
| MPS fp32・20 ステップ | 0.18〜0.24 | 3.1 秒 |
| CPU fp32・40 ステップ | 0.77〜0.96 | 13.6 秒 |

- **MPS で実時間の 3 分の 1 ほどで作れる**。20 ステップならおよそ 5 分の 1
- **bf16 は MPS では使えない**（upstream が `precision='bf16' currently requires CUDA or XPU device.` で止める）。Mac は fp32 だけ。量子化版（torchao）も CUDA 向け
- 読み込みは MPS で 26 秒（初回。重み 4.7 GB）、CPU で 7 秒。MPS のメモリ（driver allocated）は 9.4〜11.9 GB
- 1 回目（温め）は 0.4〜0.96 倍と遅い。参照の声を使う最初の要求は、参照の符号化（約 1〜1.5 秒）と透かし（約 0.5 秒）の初期化が乗る。2 回目からは参照は使い回され、透かしは 0.03〜0.06 秒
- 書き起こしでは、どの設定・どの文も読みの誤りは見つからなかった（数字が算用数字になる・「町/街」の違いなど、書き方の差だけ）。20 ステップでも同じ
- 段ごとの内訳（MPS・40 ステップ・2 回目）: 生成（`sample_rf`）が 1.4〜4.0 秒で大半、波形に戻す（`decode_latent`）0.3〜0.6 秒

声の似かた・自然さ・20 ステップでの質の差は、聞いて判断する（`output/index.html`）。

## Run

macOS（Apple Silicon）、[uv](https://docs.astral.sh/uv/)、[mise](https://mise.jdx.dev/) が要ります。

```sh
mise -C 2026/12/10/irodori-tts-v5-small-mac run
```

`.mise/tasks/default` は upstream を固定の commit で `vendor/` に取り、`uv sync --extra cpu`（macOS の CPU/MPS）で入れてから、`bench.py` を MPS（40・20 ステップ）と CPU で走らせ、
`evaluate.py` で Whisper large-v3-turbo（mlx-whisper）の書き起こしと聞き比べのページ（`output/index.html`）を作ります。初回は重み 4.7 GB・コーデック・透かしのモデルを Hugging Face から取ります。

参照の声をまねる場合は、声の録音（短い文の wav を何本か）を置いたフォルダを渡します。録音はこの lab に含めません。

```sh
IRODORI_REFS="me=path/to/my-voice" mise -C 2026/12/10/irodori-tts-v5-small-mac run
```

上の表は、本人の同意のある 2 つの声（約 38 秒・6 文と、約 31 秒・9 文）で測りました。

## Notes

- upstream は Python のパッケージとして入らない（flat layout）ので、`PYTHONPATH=vendor/Irodori-TTS` で読み込む
- 出力は 48 kHz。透かし（SilentCipher）は 44.1 kHz に落として入れるため、毎回 `Reducing the sampling rate` の警告が出る
- MPS で `stft` の出力の大きさが変わる旨の UserWarning が出るが、結果には影響しない
