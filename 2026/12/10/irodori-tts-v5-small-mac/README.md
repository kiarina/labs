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

## Call simulation

Spirits Garden の通話の声の作り（[qwen3-tts-ggml-call-segments](../../../10/23/qwen3-tts-ggml-call-segments/README.md) と同じ入力と届き方。`call.py` に写した）で、Irodori に話させます。
返事の文字が少しずつ届き、アプリと同じ規則（句読点で 8 文字以上、無ければ 24 文字）で区間に切り、区間ごとに 1 回ずつ順に作ってつなぎます。
Irodori は区間の音を作り終えてから一度に返すので、区間の音はできた時刻に全部届いたとして数えます。

- 返事: 前の lab の短い文（38 文字）と、長めの返事（72 文字）
- 届き方: `ordinary`（130 ms に 1 文字）、`recorded`（実際の通話の届き方の割合）、`pause`（途中で 2 秒止まる）、`full`（全文を一度に）。seed 42・43・44
- 作り方: `plain`（参照の声と区間の文だけ）、`style`（通話全体に話し方の説明を 1 つ）、`cont`（`style` に加え、2 つ目からの区間を前の区間の続きとして作る）。40 ステップと 20 ステップ
- 参照の声は本人の同意のある声（約 38 秒・6 文）。比べる qwentts.cpp（1.7B BF16）は同じ声の先頭 4 文（23 秒、アプリの 30 秒の上限に収まる長さ）と文字起こしで、前の lab の `call.py` を同じ機械で走らせた

### Observed (2026-12-10, Mac Studio M4 Max)

短い文。値は最初の文字から（3 seed の中央値）。「鳴り始め」は、qwentts.cpp は今のアプリと同じく最初の音から 1 秒ためて、Irodori はためずに鳴らしたとき。

| エンジン | 届き方 | 最初の音 | 鳴り始め | 途切れ |
|---|---|---:|---:|---|
| qwentts.cpp（1 秒ためる） | ordinary | 1.92 秒 | 2.92 秒 | 0 |
| qwentts.cpp（1 秒ためる） | recorded | 1.41 秒 | 2.41 秒 | 0 |
| Irodori style・20 ステップ（ためない） | ordinary | 2.81 秒 | 2.81 秒 | 0 |
| Irodori style・20 ステップ（ためない） | recorded | 2.30 秒 | 2.30 秒 | 0 |
| Irodori style・40 ステップ（ためない） | ordinary | 3.48 秒 | 3.48 秒 | 0 |
| Irodori style・40 ステップ（ためない） | recorded | 2.97 秒 | 2.97 秒 | 0 |

- **Irodori はためなくても途切れない**（`ordinary`・`recorded` は 2 つの文・3 つの作り方・2 つのステップ数の全部で 0）。区間の音が一度に届き、次の区間は今の区間を鳴らし終える前にできるため（区間 2.7〜3.6 秒の音を 1.0〜1.1 秒（20 ステップ）・1.6〜1.8 秒（40 ステップ）で作る）
- そのため、**20 ステップでためずに鳴らせば、鳴り始めは今の qwentts.cpp（1 秒ためる）と同じか 0.1 秒早い**。40 ステップは約 0.6 秒遅い
- 区間の長さによらず 1 回に約 1 秒（20 ステップ）・約 1.7 秒（40 ステップ）かかる。最初の音が遅いのはこのため（qwentts.cpp は区間の要求から 0.1 秒で最初の音が出る）
- 文字が 2 秒止まる `pause` は、どちらも途切れる（Irodori はためないと 0.8〜1.5 秒、qwentts.cpp は 1 秒ためても 0.1〜0.9 秒）。文字が来なければ声は出ない
- 書き起こしでは、長めの返事の「混む前に」が「来る前に」と聞こえることがあった: `cont` は 20 本中 20 本、`plain` は 11 本、`style` は 3 本。区間の頭の短い語の読み・抑揚が崩れている可能性があるが、Whisper の聞き違いかもしれない（聞いて確かめていない）。ほかの読みの誤りは無い

聞き比べ: `output/call-feel/`（seed 42 の短い文。最初の文字の時刻を 0 として、各 `results.json` の鳴り始めの時刻だけ無音を頭に足したもの。スクリプトにしていない）。

### Barge-in (`interrupt.py`, 2026-12-11, Mac Studio M4 Max)

長い返事（5 区間）を区間ごとに作って鳴らし、鳴り始めから 0.5・1.0・2.0 秒で割り込み、すぐ次の返事（「はい、どうしましたか？」）を頼みます。割り込みから次の返事の最初の音までを測ります（各 3 seed）。
Irodori は区間を一度に作るので、割り込んだときに作っている区間をどうするかで 3 通りにしました。

- `wait`: 止めない。作り終えてから次の返事を作る
- `cancel`: `step_callback`（サンプリングの 1 ステップごとに呼ばれる）から例外を投げて、次のステップで作るのをやめる
- `cancel-sync`: `cancel` に加え、ステップごとに GPU を待つ（MPS が Python より先に処理をためて、止めた後もそれが走るのを防ぐ）

| 作り方 | 20 ステップ | 40 ステップ |
|---|---:|---:|
| `wait` | 1.10〜1.63 秒（中央 1.43） | 1.77〜2.31 秒（中央 2.22） |
| `cancel` | 0.82〜0.89 秒（中央 0.88） | 1.40〜1.43 秒（中央 1.41） |
| `cancel-sync` | 0.82〜0.87 秒（中央 0.86） | 1.38〜1.44 秒（中央 1.42） |
| 比べ: qwentts.cpp（前の lab の `interrupt.py`、同じ機械・同じ声。HTTP の接続を切る） | 0.51〜0.54 秒 | |

- **`step_callback` で止めれば、古い区間は 0.01〜0.05 秒で止まり**、待ちは次の返事の最初の区間を作る時間だけになる。止めないと、作りかけの区間の残りぶん（最大 1 区間）が足される
- `cancel-sync` は効かない（`cancel` と同じ）
- 次の返事の最初の音は、qwentts.cpp が 0.5 秒、Irodori（20 ステップ・止める）が 0.85 秒ほど。ただし今のアプリは qwentts.cpp の最初の音から 1 秒ためてから鳴らし、Irodori はためなくてよい（上の「Observed」）ので、聞こえ始めは Irodori のほうが早い見込み（qwentts.cpp 約 1.5 秒、Irodori 約 0.85 秒）
- 1 回目の流しは途中（40 ステップの `cancel` の最後の 2 回）で止まり、40 ステップの `cancel` が 1.8〜2.2 秒と遅い回があった。出力を残して流し直したら再現せず、原因は分からない

まだ測っていないこと: 同時に 2 本の通話、Windows。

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
