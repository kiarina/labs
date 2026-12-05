# ARDY Mini text-to-motion outside the browser: native ONNX Runtime in Python and pure Dart (fonnx, and a small FFI for DirectML), bit-exact with the TypeScript engine; CPU vs CoreML on Apple silicon, CPU vs DirectML on Windows

[ARDY Mini](https://huggingface.co/intsuc/Llama-3-ARDY-Mini-Core40-Browser)（英文から体の動きを作るモデル）は、ブラウザの WebGPU で動かす前提で配られています。
[前の lab](../../../11/26/ardy-vrm-agent/README.md) では、Flutter のアプリの中の WebView で動かしました。この lab では、**ブラウザを使わずに、ネイティブの ONNX Runtime で動くか**を確かめます。
使う場所は、Spirits Garden の推論ノード（Dart のアプリが子プロセスでモデルを動かすノード）を想定しています。

## Purpose

1. 3 つの ONNX（文のエンコーダー・denoiser・デコーダー）が、ネイティブの ONNX Runtime でそのまま動くか。速さは WebGPU と比べてどうか。GPU の実行プロバイダ（macOS の CoreML、Windows の DirectML）は要るか
2. 生成の流れ（分かち書き・乱数・DDIM の 10 段・窓の組み直し・量子化・続きの状態）を Dart に写して、元の TypeScript と同じ動きが出るか
3. Dart の既存のパッケージ（[fonnx](https://pub.dev/packages/fonnx) 1.2.1）で足りるか。足りないなら何が足りないか

評価は、元の TypeScript のエンジンを Node で動かして作った出力（正解）とのビット単位・数値の差、2 秒分（40 フレーム）を作る時間、モデルの読み込みの時間で行いました。

## Answer

- **1. 動く。WebGPU よりずっと速く、読み込みは桁違いに短い。Mac は CPU が一番よく、Windows は DirectML が要る。**
  - **Mac（CPU）:** 2 秒分の動きを、M4 Max で 0.12 秒、M1 Max で 0.41 秒で作れた（前の lab の WebView の WebGPU は、M1 Max で 0.68〜1.3 秒）。読み込みは 0.3〜0.7 秒（WebView はダウンロード済みでも 53〜119 秒）
  - **Mac（CoreML）:** 作る時間は 0.10 秒で、CPU とほぼ同じ。そのうえ最初の読み込み（モデルの変換）に 110〜178 秒かかった。**Mac では GPU の実行プロバイダを使う理由が無い**
  - **Windows（Core i9-12900K の CPU）:** 0.7〜1.0 秒。1 体ならぎりぎり間に合う
  - **Windows（RTX 3080 Ti の DirectML）:** 0.05 秒、読み込み 5.7 秒
- **2. 写せた。Mac では、元の TypeScript とビット単位で完全に一致した。** 分かち書き 8 例の ID、乱数の状態、3 窓（手を振る 80 フレーム → 歩く 40 フレーム）のデコーダーの 7 つの出力と続きの状態のすべてが同じ。Windows（x64）では、出力の差は最大 0.0001 で、足の接地の判定は全部一致した（下の「観測したこと」）
- **3. fonnx は CPU なら足りる。DirectML が足りない。** fonnx は Flutter に依存しない純粋な Dart で、`dart build cli` で 1 つの実行ファイル（onnxruntime 込みで 48 MB）にでき、Mac と Windows の CPU で動いた。ただ、実行プロバイダを選ぶ口が無く、Windows 用に取ってくる onnxruntime も CPU 用の本体で、**Windows の GPU を使えない**。そこで、使う onnxruntime の本体・C API の版・実行プロバイダを選べる最小の FFI（`dart/lib/src/ort_direct.dart`、約 250 行）を書くと、DirectML 版の onnxruntime 1.24.4 で動いた（2 秒分を 0.05〜0.08 秒）

## 結果

条件: 1 窓 = denoiser を 10 回 + デコーダーを 1 回（2 秒分）。文のエンコーダーは文ごとに 1 回で、窓には含めない。fp32 の 3 グラフ（モデルの commit `1c21362e`）。

### Python の ONNX Runtime（`py/bench.py`）

続きの窓（履歴 10 トークン + 生成 10 トークン）を、最初の 1 回と、その後の 3 回で測った。読み込みは 3 つのセッションを作る時間の合計。

| 機 | 実行プロバイダ | onnxruntime | 読み込み | 最初の窓 | 窓（3 回） |
| --- | --- | --- | ---: | ---: | --- |
| Mac Studio M4 Max | CPU | 1.32.0 | 0.29 秒 | 130 ms | 115・120・116 ms |
| Mac Studio M4 Max | CoreML（`MLComputeUnits: ALL`、MLProgram） | 1.32.0 | 178 秒 | 2,367 ms | 100・107・104 ms |
| Mac Studio M4 Max | CoreML（`CPUAndGPU`） | 1.32.0 | 110 秒 | 210 ms | 104・103・105 ms |
| MacBook Pro M1 Max | CPU | 1.32.0 | 0.70 秒 | 426 ms | 413・411・411 ms |
| Core i9-12900K（ssh のセッション） | CPU | 1.32.0 | 3.24 秒 | 3,998 ms | 4,737・4,681・4,891 ms |
| Core i9-12900K（デスクトップのセッション） | CPU | 1.32.0 | 1.65 秒 | 732 ms | 986・912・993 ms |
| RTX 3080 Ti | DirectML（`onnxruntime-directml`） | 1.24.4 | 5.74 秒 | 217 ms | 51・50・49 ms |

### Dart の写し（`dart/bin/golden_check.dart`）

元の TypeScript で作った正解（`reference/`）と同じ seed・同じ手順で流した。窓は 3 つ（手を振る 2 窓、歩く 1 窓）。差は、正解との差の最大。

| 機 | 層 | 形 | 読み込み | 窓（3 つ） | 正解との差 | 接地の不一致 |
| --- | --- | --- | ---: | --- | --- | ---: |
| Mac Studio M4 Max | fonnx（onnxruntime 1.31.1、CPU） | `dart run` | 0.64 秒 | 116・112・111 ms | **0（ビット一致）** | 0 |
| Mac Studio M4 Max | fonnx（CPU） | `dart build cli` の実行ファイル | 1.00 秒 | 114・111・115 ms | **0** | 0 |
| Mac Studio M4 Max | 自前の FFI（同じ 1.31.1 の本体、API 24、CPU） | `dart run` | 0.29 秒 | 117・113・120 ms | **0** | 0 |
| Core i9-12900K | fonnx（CPU） | 実行ファイル | 1.58 秒 | 704・717・968 ms | 9.4e-5 | 0 |
| RTX 3080 Ti | 自前の FFI（DirectML 版 1.24.4、API 24、DirectML） | 実行ファイル | 2.70 秒 | 79・67・45 ms | 9.4e-5 | 0 |

- Mac の実行ファイルは、読み込みから 3 窓の生成と照合まで 0.71 秒で終わり、メモリの最大は約 0.94 GB（`/usr/bin/time -l` の peak memory footprint）
- 文のエンコーダーは CPU で 2〜6 ms。DirectML では最初の 1 回が 295 ms（Python でも 498 ms）
- 各結果の全体は `results/python/`・`results/dart/`、正解の出力の形と SHA-256 は `results/reference-index.json`

## How it works

```text
py/bench.py              Python の ONNX Runtime で 3 つのグラフを動かして時間を測る（モデルの入出力の形の確かめも兼ねる）
reference/               元の TypeScript を Node で動かして正解を作る
  src/engine.ts ほか     intsuc/ardy-mini@5e9ce2da の web/src/runtime/ から写したまま（engine・windows・random・ddim・tokenizer）
  src/sessions.ts など   ブラウザの部分の差し替え（onnxruntime-node の CPU、ファイルから読む素材）
  src/golden.ts          seed 42 で 120 フレームを作り、出力を work/golden に書く
dart/                    Dart の写し（パッケージ ardy_native）
  lib/src/engine.dart    生成の流れ（engine.ts の BrowserArdyGenerationSession）
  lib/src/windows.dart   窓・量子化・DDIM（windows.ts・ddim.ts）
  lib/src/random.dart    乱数（random.ts。Mulberry32 と Marsaglia の極座標法）
  lib/src/tokenizer.dart MiniLM の BERT WordPiece（tokenizer.json の設定を読む）
  lib/src/backend.dart   「グラフを名前つきのテンソルで走らせる」口と、fonnx の実装
  lib/src/ort_direct.dart 自前の最小の FFI（本体・API の版・実行プロバイダを選べる）
  bin/golden_check.dart  正解と照合し、時間と差を JSON に書く
tools/windows/run.ps1    Windows のデスクトップのセッションで build・照合する
```

- **写し方:** TypeScript が `Math.fround` で float32 に丸める所は、Dart では `Float32List` に書く所で同じに丸まる。乱数の 32 ビットの掛け算（`Math.imul`）は、Dart の 64 ビットの整数の積の下位 32 ビットで同じになる
- **分かち書き:** fonnx にも WordPiece があるが、写しでは tokenizer.json の設定（BertNormalizer: 小文字化・アクセントを落とす・CJK の前後に空白、BertPreTokenizer、WordPiece、`[CLS] A [SEP]`）を自分で読む形にした。Unicode の分類（句読点・空白・制御・結合文字）の表は `dart/tool/unicode_tables.py` が Python 3.13（Unicode 15.1）から作る。NFD は [unorm_dart](https://pub.dev/packages/unorm_dart)
- **自前の FFI:** fonnx が生成した C API の構造体の定義（`package:fonnx/onnx/ort_ffi_bindings.dart`）を借りて、onnxruntime の本体を自分で開く。`OrtApi` の構造体は後ろにだけ増えるので、古い本体（DirectML 版は 1.24 で止まっている）にはその版の番号を `GetApi` に渡す。DirectML は、DirectML 版の `onnxruntime.dll` が出している `OrtSessionOptionsAppendExecutionProvider_DML` を呼び、メモリのパターンを切って逐次実行にする

## 観測したこと

- **Windows の出力は、Mac の正解とビット一致しない。** fonnx（CPU）でも DirectML でも、デコーダーの出力の差は最大 9.4e-5（値の大きさは最大 4.1）、内部の状態（hybrid トークン）の差は最大 4.6e-6。CPU の x64 と ARM で行列の計算の中身が違うためと見ている（解釈。Windows で正解を作り直してはいない）。3 窓のあいだに差は広がらず、接地の判定（160 × 3）は全部一致した
- **fonnx の Mac の本体（1.31.1）と onnxruntime-node 1.31.1 は、同じ CPU で同じ結果を出した。** 自前の FFI で同じ本体を API 24 として呼んでも同じ
- **Windows の CPU は、ssh のセッションの中では約 5 倍遅かった**（4.7 秒 → デスクトップのセッションで 0.7〜1.0 秒）。原因は調べていない。測る・動かすときはデスクトップのセッションで
- **Mac の CoreML は、最初の読み込みでモデルを CoreML に変換するのに時間がかかる**（denoiser だけで 98〜159 秒）。変換後の窓は CPU より 1 割速いだけ。キャッシュの設定（`ModelCacheDirectory`）は試していない
- fp16 版の denoiser と文のエンコーダーは、fp32 版とバイト一致する（モデルの `SHA256SUMS`）。違うのはデコーダーだけで、この lab は fp32 版だけを使った

### 失敗した試行

- **最初の Dart の実行で、denoiser が `Invalid rank for input: text_conditions Got: 2 Expected: 3` で止まった。** TypeScript は文のエンコーダーの出力のテンソルをそのまま渡すので形が `[1, 1, 2048]` のまま残るが、写しでは `[1, 2048]` と書いていた
- Windows で照合の結果を PowerShell の `Out-File` で受けると、標準出力が日本語のコードページで読まれ、JSON の中の非 ASCII（分かち書きの試験の文）が壊れた。Dart から直接ファイルに書くようにした
- Windows の PowerShell で `$ErrorActionPreference = "Stop"` にすると、`dart build` が標準エラーに書く進み具合でスクリプトが止まった

## 結論が成り立つ範囲と、まだ見ていないこと

- 機は Mac Studio M4 Max・MacBook Pro M1 Max・Core i9-12900K + RTX 3080 Ti の 3 台。DirectML は NVIDIA の GPU だけで、AMD・Intel の GPU は見ていない。CUDA は試していない
- 時間は 1 体・1 本の生成の流れ。何体も同時に作るとき（前の lab の WebView では Mac 2 体・Windows 5 体まで止まらなかった）は測っていない
- スマートフォン（iOS・Android）では動かしていない
- 正解との照合は 1 つの seed・2 つの文・3 窓。分かち書きは 8 つの文（英語のほか、アクセント・句読点・日本語・300 文字の単語）
- 動きを VRM に写す部分（前の lab の `vrm-retarget.ts`）は写していない。この lab の出力は ARDY の骨格（Core27）の回転と位置まで
- `dart build cli` の実行ファイルは Mac と Windows で作った。署名・配布の形は見ていない
- DirectML 版の onnxruntime は 1.24.4 が最後（DirectML は保守のみ）。CPU 版の 1.31〜1.32 とは版がそろわない

## 次の一手（この lab の結果から）

1. **推論ノードでは CPU を既定にし、Windows で GPU があれば DirectML を使う。** Mac は CPU で足りる
2. **Dart のパッケージにするなら、fonnx に足りないのは「実行プロバイダを選ぶ口」と「DirectML 版の本体を取ってくる hook」。** fonnx の作者へ提案するか、自前のパッケージにするかを決める
3. VRM への写し（`vrm-retarget.ts`）を Dart に写し、flutter_vrm の体を動かす
4. 何体も同時に作るときの上限を、CPU と DirectML で測る

## その後（2026-12-06 追記）

- 「次の一手」の 2 は、自前のパッケージとして出した: [onnxruntime_ffi](https://pub.dev/packages/onnxruntime_ffi)（Flutter なしの Dart から ONNX Runtime。CPU と DirectML を選べ、本体は build hook で取る）と [ardy_mini](https://pub.dev/packages/ardy_mini)（この lab の写しと、VRM への写し）。どちらも macOS（M1 Max・M4 Max）と Windows（Core i9-12900K + RTX 3080 Ti）で確かめた
- 3 の VRM への写しは ardy_mini に入れた（元の `vrm-retarget.ts` との差は 1e-16 ほど）。4 の何体までは、Mac Studio M4 Max の CPU で 16 体まで止まらなかった（ardy_mini の README）
- **Windows の CPU の 0.7〜1.0 秒は、スレッドの数で 2.4 倍速くなった。** Core i9-12900K（P コア 8・E コア 8）で、ONNX Runtime の既定のスレッドの数では 1 窓 0.94〜1.06 秒、P コアの数の 8 に絞ると 0.39〜0.43 秒（Python の onnxruntime 1.32.0、同じ機・デスクトップのセッション）。ardy_mini は P コアと E コアが混ざる CPU でスレッドを P コアの数にする
- **RTX 3080 Ti の DirectML が後で 0.38 秒に落ちたのは、同じ機のほかのアプリが GPU のメモリを 12 GB のうち約 10.6 GB 使っていたため**で、止めると 0.042〜0.050 秒に戻った。この lab の 0.05 秒は、GPU が空いていたときの値
- 走る・踊るの動きは、モデル自身が 2.5〜3.5 秒ごとに止まって立つ（つなぎ目・頼む長さ・言い方・`cfg` では変わらない）。続けたいときは、作った中から手足が止まらない 1 回りを切り出して繰り返す形にした（Spirits Garden の組み込み）

## Run

```sh
mise -C 2026/12/05/ardy-mini-native-onnx run           # Dart の解析と単体テスト（モデルは要らない）
mise -C 2026/12/05/ardy-mini-native-onnx run model     # モデル（fp32、約 700 MB）を work/model に取り、SHA-256 を確かめて展開
mise -C 2026/12/05/ardy-mini-native-onnx run reference # 元の TypeScript で正解を work/golden に作る（Node 22）
mise -C 2026/12/05/ardy-mini-native-onnx run check     # Dart の写し（fonnx）を正解と照合し work/check.json に書く
mise -C 2026/12/05/ardy-mini-native-onnx run bench-py coreml 3   # Python で時間を測る（cpu・coreml・coreml-gpu）
```

- 自前の FFI で流すとき: `ARDY_BACKEND=direct ORT_LIBRARY=<onnxruntime の本体> ORT_PROVIDER=cpu|dml ORT_API_VERSION=<版> dart run bin/golden_check.dart ...`
- Windows の DirectML: NuGet の `Microsoft.ML.OnnxRuntime.DirectML` 1.24.4 の `runtimes/win-x64/native/onnxruntime.dll` と、`Microsoft.AI.DirectML` 1.15.4 の `bin/x64-win/DirectML.dll` を `%USERPROFILE%\work\ardy-native\ort-dml\` に置き、`dart/`・`work/model/fp32` の中身（`model\`）・`work/golden`（`golden\`）を `%USERPROFILE%\work\ardy-native\` に写して、デスクトップのセッションで `tools\windows\run.ps1 -Mode build` → `-Mode dml`
- Python の DirectML: `uv run --no-project --with numpy==2.5.5 --with tokenizers==0.23.3 --with onnxruntime-directml==1.24.4 python py/bench.py <model> dml 3`

## Dependencies

- モデル: `intsuc/Llama-3-ARDY-Mini-Core40-Browser@1c21362effeecec0454bfc0d818661525ae6b387`（fp32）。重みはこのリポジトリに入れない
- Python: onnxruntime 1.32.0・onnxruntime-directml 1.24.4・tokenizers 0.23.3・numpy 2.5.5（`uv` のスクリプトの依存）
- Node: onnxruntime-node 1.31.1・@huggingface/tokenizers 0.1.3（元の ARDY Mini と同じ版）・tsx 4.23.15（`reference/package-lock.json`）
- Dart 3.13.2: fonnx 1.2.1（onnxruntime 1.31.1 を hook で取る）・ffi 2.2.0・path 1.9.1・unorm_dart 0.3.4（`dart/pubspec.lock`）

## ライセンス

- `reference/src/` の `engine.ts`・`windows.ts`・`random.ts`・`ddim.ts`・`tokenizer.ts` は [intsuc/ardy-mini](https://github.com/intsuc/ardy-mini)（commit `5e9ce2da`、Apache-2.0、Copyright (c) 2026 intsuc。ARDY 本体は NVIDIA）から写したまま。元の `LICENSE`・`NOTICE` は `reference/` に置いた。`dart/lib/src/` の `engine.dart`・`windows.dart`・`random.dart` は、それらを Dart に写したもの
- モデルは複合の条件（動きのモデルとデコーダーは NVIDIA Open Model License、文のエンコーダーは all-MiniLM-L6-v2 由来、教師は Meta Llama 3）。**Built with Meta Llama 3.** Licensed by NVIDIA Corporation under the NVIDIA Open Model License. 詳細はモデルのページの `MODEL_TERMS.md`
