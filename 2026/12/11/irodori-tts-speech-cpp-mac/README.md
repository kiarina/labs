# Irodori-TTS v5 on speech.cpp (ggml, Metal) vs the PyTorch runtime

[speech.cpp](https://github.com/nyosegawa/speech.cpp)（v0.16.0、MIT）は、Irodori-TTS v5 を ggml（C++）で動かします。Python も PyTorch も要りません。
前の lab [Irodori-TTS v5-Small on Apple Silicon](../../10/irodori-tts-v5-small-mac/README.md)（公式の PyTorch の実装）と同じ機械・同じ声・同じ入力で、速さ・メモリ・通話の形・割り込み・2 本の通話を比べます。
速い蒸留版 `irodori-tts-v5-mf`（4 ステップ、ガイダンスを学習済み、文章で声を作る `voice_caption` は使えない）も並べます。

## Purpose

- speech.cpp の Irodori v5 は、Mac で PyTorch 版よりどれだけ速く、軽いか
- アプリから使うときと同じ形（子のプロセス `speech worker`、標準入出力の JSON Lines）で、通話の話し始め・割り込み・2 本の通話がどうなるか
- 読みが崩れないか（Whisper の書き起こしで補助的に見る。質は聞いて判断する）

## Summary

2026-12-11。Mac Studio（Apple M4 Max・128 GB）、macOS 27.2、speech.cpp v0.16.0（`3df264c`、ソースから Metal で build）、重みは Q8_0（`irodori-tts-v5` 1.66 GB、`irodori-tts-v5-mf` 1.65 GB）。
声は本人の同意のある 2 人の、前の lab と同じ録音から作った声のファイル（`speech voice`）。

| | PyTorch（前の lab） | speech.cpp v5・40 ステップ | speech.cpp v5・20 ステップ | speech.cpp v5-mf |
|---|---:|---:|---:|---:|
| 実時間に対する倍率（1 回の頼み） | 0.29〜0.39 | 0.24〜0.37 | 0.14〜0.21 | **0.054〜0.062** |
| 最初の音（1 回の頼み、声のまね） | 文を作り終えたとき | 1.0〜1.6 秒 | 0.5〜0.8 秒 | **0.10〜0.14 秒** |
| メモリ | 9.4〜11.9 GB | 1.9 GB | 1.9 GB | 1.9 GB |
| 読み込み | 26 秒 | 1.3 秒 | 0.6 秒 | 0.6 秒 |
| 通話の鳴り始め（短い返事、ためない、ordinary / recorded） | 2.81 / 2.30 秒（20 ステップ） | 2.79 / 2.27 秒 | 2.33 / 1.80 秒 | **1.90 / 1.40 秒** |
| 割り込みから次の返事の最初の音 | 0.82〜0.89 秒（20 ステップ、止める） | 0.83〜0.85 秒 | 0.44〜0.47 秒 | **0.12〜0.13 秒** |
| 2 本の通話（1 つのモデルを共有） | 20 ステップでまとめて作れば途切れない | 同時に始めると途切れる回（0.69 秒） | 途切れない | **途切れない** |

比べ: 今のアプリの qwentts.cpp（1.7B BF16、同じ機械・同じ声、[qwen3-tts-ggml-call-segments](../../../10/23/qwen3-tts-ggml-call-segments/README.md) の測り方）は、最初の音から 1 秒ためて鳴らすので、
通話の鳴り始めが 2.92 / 2.41 秒、割り込みから次の返事が鳴るまで約 1.5 秒（最初の音 0.51〜0.54 秒 ＋ 1 秒）。

- **v5-mf は、通話の鳴り始めが今の qwentts.cpp より約 1 秒早く**（ためなくても途切れない）、割り込みから次の返事まで 0.12 秒。区間 1 つを 0.1〜0.2 秒で作る
- speech.cpp の v5（40 ステップ）は、PyTorch の 40 ステップとほぼ同じ速さで、メモリは 5 分の 1。20 ステップなら PyTorch の 20 ステップより 0.5 秒早く鳴り始める
- 2 本の通話は、1 つの worker（モデル 1 つ、頼みを 1 つずつ順に作る）で足りる。モデルを 2 つ読み込んでも（メモリ 3.8 GB）、v5-mf・20 ステップでは良くならない
- 割り込み: worker の `cancel` で、待っている頼みはすぐ、作っている頼みは次のステップで止まった。v5-mf は速いので、鳴り始めて 1 秒後には返事の残りをもう作り終えていることが多い（その場合は取り消すものが無い）
- 文字が 2 秒止まる `pause` は、どの設定も途切れる（ためないと 1.2 秒強）。文字が来なければ声は出ない

### 読み

Whisper large-v3-turbo の書き起こしで、1 回の頼みはどれも読みの誤りが無かった（「下呂」が「ゲロ」、名前が「にーねこ」と書かれるなど、書き方の差だけ）。
通話の長い返事の「混む前に」が「来る前に」と聞こえたのは、v5（40・20 ステップ）で 10 本中 3 本、v5-mf で 10 本中 6 本（PyTorch で話し方の説明ありは 20 本中 3 本）。区間の頭の短い語の読みか抑揚の崩れか、Whisper の聞き違いかは、聞いて確かめていない。

聞き比べ: `output/compare/`（同じ声・同じ文を PyTorch・speech.cpp v5・v5-mf で。通話の形は、最初の文字から鳴り始めまでの無音を頭に足したもの）、`output/index.html`。

### 長い文を 1 回で（2026-12-11）

約 200 文字の文（約 44 秒）を 1 回で頼んだ（声はつくよみちゃん【04】悲しみの公式 WAV 10.7 秒、話し方の説明 1 つ、seed 1、`speech tts`）。比べに今の qwentts.cpp（Qwen3-TTS 1.7B BF16、ICL）でも同じ文を作った。

- v5（40 ステップ）: 43.9 秒の音を 9.3 秒（読み込み込み）。Whisper の書き起こしで読みの誤り無し
- **v5-mf: 2.3 秒で作れたが、途中の何か所かが崩れた**（「手を振ると」→「トンフラップ」、「春になったら」→「あれなったら」、「つい窓の向こうを探してしまいます」→「スクリックしてみています」、「もう一度だけ会えたら」→「もう言ってて、どうしたら」）。最初の文と最後の文は正しい
- qwentts.cpp: 34.3 秒の音、最初の音 0.07 秒、読みの誤り無し
- speech.cpp の説明には、v4 の `irodori-tts-mf` が長い文の 18 秒ほどから語を崩すことが書かれている。v5-mf でも、長い文を 1 回で頼むと同じことが起きるとみられる（1 seed だけ）。通話の区間（数秒）では崩れは見えていない

音声は `output/tsukuyomi-04/`（git 管理外。つくよみちゃんの条件で第三者に配らない）。

### 6 つの返事の会話（`conversation.py`、2026-12-11）

通話の 1 場面として、長さの違う 6 つの返事（15〜70 文字。相づちから予定の説明まで）を順に話させます。どの返事も、文字は実際の通話の届き方（`schedules.json` の割合を、文字数に合わせて引き伸ばした）で届き、アプリと同じ規則で区間に切って順に作ります。
声はつくよみちゃん【02】平静の公式 WAV（7.6 秒）と、その文字起こし（qwentts.cpp の ICL 用）。Irodori は話し方の説明を 1 つ付け、ためずに鳴らします。qwentts.cpp（今のアプリのエンジン、Qwen3-TTS 1.7B Base BF16）は今のアプリと同じく最初の音から 1 秒ためます。seed 42・43・44、18 返事ずつ。
読みは Whisper large-v3-turbo の書き起こしと文の文字誤り率（句読点・空白を除く。`score_conversation.py`）。

| 作り方 | 声の鳴り始め（返事の最初の文字から、中央値 / 平均 / 最大） | 途切れのあった返事 | 文字誤り率の平均（5% を超えた返事） |
|---|---|---|---|
| v5・40 ステップ（ためない） | 2.26 / 2.24 / 3.02 秒 | 3 / 18（最大 0.55 秒） | 0.1%（0） |
| v5・20 ステップ（ためない） | 1.89 / 1.87 / 2.59 秒 | 3 / 18（最大 0.41 秒） | 0.1%（0） |
| v5-mf（ためない） | 1.54 / 1.55 / 2.21 秒 | 3 / 18（最大 0.28 秒） | 0.7%（1） |
| qwentts.cpp（1 秒ためる） | 2.50 / 2.52 / 3.18 秒 | 0 / 18 | 2.1%（3） |

- 途切れはどれも 4 つ目の返事（「なるほど。じゃあ、先にお店の場所を…」）。最初の区間が短く（約 1 秒の音）、言い終えたとき次の区間の文字がまだ届いていない。エンジンの遅さではなく文字の届き方による。qwentts.cpp は 1 秒ためるので出ない。Irodori も 0.5 秒（20 ステップ）・0.6 秒（40 ステップ）ためれば、ここで見た途切れは全部覆える（そのときの鳴り始めの平均は、20 ステップ約 2.4 秒、40 ステップ約 2.8 秒）
- v5 は 40・20 ステップとも、18 返事で読みの誤りが無かった。qwentts.cpp は「あはは」が「アハは」（2 本）、「東口」が「しがし口」（1 本）。v5-mf は「あはは」が「あはっ」（1 本）
- 聞こえるとおりの会話: `output/conversation-tyc02/heard-<作り方>.wav`（seed 42。返事の文字が届き始めた所に短い音、待ち、声。返事の間は 1.2 秒）

### 通話の鳴らし始めの決まり（`startup_policy.py`、2026-12-11）

Spirits Garden の通話は、Irodori の最初の音が線（B 秒）に満たないときだけ、次の音か返事の終わりまで、長くても上限（W 秒）待ってから鳴らす（アプリの `CallSpeech` と同じ数え方）。
`conversation.py` が残す音の届いた時刻（`results.json` の `arrivals`）に、いくつもの B・W を後から当てはめて比べた。声はつくよみちゃん【02】（48 kHz）、6 つの返事 × seed 42〜46 = 30 返事。Mac Studio M4 Max と RTX 3080 Ti の Windows の機（ssh の session 0 でも Vulkan が動いた）。

| 作り方（20 ステップ、通話） | Mac: 鳴り始めの平均 / 途切れ | Windows: 鳴り始めの平均 / 途切れ |
| --- | --- | --- |
| ためない | 1.86 秒 / 5 返事（最大 0.37 秒） | 1.82 秒 / 5 返事（最大 0.34 秒） |
| 線 2 秒・上限 0.5 秒 | 2.14 秒 / 0 | 2.10 秒 / 5 返事（最大 0.14 秒） |
| 線 2 秒・上限 0.75 秒 | 2.26 秒 / 0 | 2.22 秒 / 0 |
| **線 2 秒・上限 1 秒（アプリの決まり）** | **2.34 秒 / 0** | **2.30 秒 / 0** |
| いつも 0.75 秒ためる | 2.61 秒 / 0 | 2.57 秒 / 0 |
| 線 1.5 秒 | 1.97 秒 / 2 返事（0.04 秒） | 1.91 秒 / 5 返事（0.34 秒） |

- 線は 2 秒が要る（1.5 秒では 4 つ目の返事の最初の区間を短いと見ない）。2.5 秒・3 秒は遅くなるだけ
- 上限は Windows で 0.75 秒が要った。アプリは、測っていない遅い Mac と 40 ステップ（Windows は 1 秒で途切れなし）の分の余裕で 1 秒にした
- 40 ステップ（`speak` の作り方）は通話に使わないが参考: 線 2 秒・上限 1 秒で Mac 2.71 秒 / 0、Windows 2.60 秒 / 0
- 全部の組は `output/conversation-startup-mac/startup_policy.json`、Windows は `output/win/conversation-startup-win/`

## Windows (Vulkan)

2026-12-11。Core i9-12900K・GeForce RTX 3080 Ti 12 GB・64 GB、Windows 11。speech.cpp v0.16.0 の公式リリース `speech-0.16.0-windows-x64-vulkan.zip`（SHA-256 は `SHA256SUMS` と一致）、`irodori-tts-v5`（Q8_0）。
qwentts.cpp は [qwen3-tts-ggml-compare](../../../10/23/qwen3-tts-ggml-compare/README.md) と同じ commit を CUDA で build。声はつくよみちゃん【02】平静・【04】悲しみの公式 WAV（Mac でも同じ声で測り直した: `output/mac-tyc-*`）。
ssh のセッション（session 0）からでも Vulkan は GPU を見つけた（`speech devices`）。同じ PC で Spirits のアプリが 2 つ動いていたが、声は作っていなかった（GPU の使用率 0%）。

| | Mac Studio M4 Max（Metal） | RTX 3080 Ti（Vulkan） |
|---|---:|---:|
| v5・40 ステップ（実時間に対する倍率 / 最初の音） | 0.27〜0.37 / 0.90〜1.32 秒 | 0.25〜0.42 / 0.98〜1.25 秒 |
| v5・20 ステップ | 0.16〜0.21 / 0.47〜0.70 秒 | 0.16〜0.24 / 0.59〜0.68 秒 |
| 読み込み | 0.9〜1.0 秒 | 2.2〜2.5 秒 |
| 割り込みから次の返事の最初の音（20 / 40 ステップ） | 0.44〜0.47 / 0.83〜0.85 秒 | **0.21〜0.23 / 0.41〜0.51 秒** |
| 通話の最初の音（短い返事、20 ステップ、ordinary / recorded の中央値） | 2.33 / 1.80 秒 | 2.19 / 1.66 秒 |
| 2 本の通話（1 つの worker を共有） | 20 ステップは途切れない、40 ステップは 0.69 秒の回 | 20・40 ステップとも途切れない |
| 6 つの返事の会話: 鳴り始めの平均（ためない）/ 途切れの最大 | 20 ステップ 1.87 秒 / 0.41 秒、40 ステップ 2.24 秒 / 0.55 秒 | 20 ステップ 1.91 秒 / **0.72 秒**、40 ステップ 2.07 秒 / **0.91 秒** |
| 同じ会話の qwentts.cpp（1 秒ためる） | 2.52 秒 / 0 | 2.51 秒 / 0 |

- 会話の途切れは Mac と同じく 4 つ目の返事（最初の区間が短い）だけ。Windows は最初の区間が早くできる（1.25 秒、Mac 1.39 秒）ぶん、次の区間の文字を待つ時間が長くなった。**ここで見た途切れを全部覆うには、20 ステップで 0.75 秒、40 ステップで 1 秒ためる**（Mac は 0.5・0.6 秒で足りた）
- GPU のメモリは nvidia-smi の GPU 全体の値（デスクトップのアプリの約 2.6 GB を含む）。`call.py --two` の `separate` の値は 2 つの worker のそれぞれが GPU 全体を測って足したもので、二重に数えている

### qwentts.cpp と同じ GPU に載せる（`coexist.py`）

推論ノードが 2 つのエンジンを出すときと同じく、qwentts.cpp（CUDA）と Irodori v5（Vulkan）を同じ GPU に読み込み、6 つの返事の会話の 3 つ目の文（70 文字）を、それぞれだけで、また同時に作った（seed 42・43・44）。

- GPU のメモリ（GPU 全体）: 何もしない 2.61 GB → qwentts.cpp を読み込んで 8.35 GB → Irodori も読み込んで 10.25 GB。両方が同時に作っている間の最大 10.28 GB（12 GB のうち）
- 速さ（実時間に対する倍率）: Irodori 20 ステップ 0.12 → 同時なら 0.19、40 ステップ 0.20 → 0.33。qwentts.cpp 0.16 → 0.30（Irodori 20 ステップと同時）・0.40（40 ステップと同時）。どれも実時間より速い
- 最初の音: Irodori 20 ステップ 0.53〜0.56 → 同時なら 0.90〜0.93 秒、qwentts.cpp 0.03〜0.05 → 0.07〜0.09 秒
- 収まるが、残りは 1.7 GB ほど。qwentts.cpp を同時に何本も作る（アプリの Windows の `max_streams` は 4）と足りなくなるかもしれない（測っていない）

### 走らせ方（Windows）

`run-win.cmd` の形（lab に置いていない。`SPEECH_BIN` にリリースの `speech.exe`、`QWENTTS_*` に qwentts.cpp の `tts-server.exe` と重み）で `bench.py`・`call.py`・`interrupt.py`・`call.py --two`・`conversation.py`・`coexist.py` を走らせる。
**`PYTHONUTF8=1` を付ける**（付けないと Windows の既定の cp932 で JSON を書く）。結果は Mac の `output/win/` へ写して読む。

## Run

macOS（Apple Silicon）、CMake、Xcode のコマンドラインツール、[uv](https://docs.astral.sh/uv/)、[mise](https://mise.jdx.dev/) が要ります。

```sh
vendor/speech.cpp/build/speech voice irodori-tts-v5 take-1.wav take-2.wav ... me.voice.gguf   # build の後に、声のファイルを作る
IRODORI_VOICE=me.voice.gguf IRODORI_VOICE2=other.voice.gguf mise -C 2026/12/11/irodori-tts-speech-cpp-mac run
```

`.mise/tasks/default` は speech.cpp を v0.16.0 で `vendor/` に取って build し、重みを取り（`~/Library/Caches/speech.cpp/`）、次を走らせます。
声の録音と声のファイルはこの lab に含めません。

- `bench.py`: 前の lab の `bench.py` と同じ文（文章で作る声・タグ・声のまね）を、v5（40・20 ステップ）と v5-mf で。各 2 回、2 回目の値。v5-mf は文章で声を作れないので、声のまねだけ
- `call.py`: 前の lab の `call.py` と同じ通話の形（文字の届き方 `ordinary`・`recorded`・`pause`・`full`、アプリと同じ区間の規則、seed 42・43・44）。区間ができたらすぐ worker に送り、worker は順に作る。話し方の説明（`instructions`）を 1 つ付ける
- `interrupt.py`: 前の lab の `interrupt.py` と同じ長い返事と次の返事。鳴り始めから 0.5・1.0・2.0 秒で、返事の残りの頼みを全部 `cancel` し、すぐ次の返事を送る
- `call.py --two`: 2 人の声で 2 本の通話（長い返事、同時か 1 秒遅れ、`ordinary`・`recorded`、seed 42・43）。1 つの worker を共有するか、1 本に 1 つの worker か
- `evaluate.py`: Whisper の書き起こしと聞き比べのページ

`worker.py` は `speech worker` の小さなクライアントで、届いた音の時刻と、`footprint` の phys_footprint（Apple silicon では GPU のメモリもここに入る）を測ります。

## Notes

- 同じ seed でも、PyTorch 版・speech.cpp の CPU・GPU で別の音になる（speech.cpp の説明のとおり）。比べるのは速さと、同じ文・同じ声の聞こえ方
- speech.cpp は透かし（SilentCipher）を入れない
- `speech voice` は初回だけ GPU の初期化で 5〜7 秒かかった
- speech.cpp の Qwen3-TTS は名前のある 9 人の話者だけで、声のまねは無い（今のアプリの qwentts.cpp の代わりにはならない）
