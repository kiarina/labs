# LLM エージェントが、ARDY Mini（文から動きを作るモデル）で Flutter の VRM の体を動かす

Flutter（macOS）のアプリで、LLM エージェント（Codex の thread）が「A person waves with the right hand.」のような英文を道具で出し、
[ARDY Mini](https://huggingface.co/intsuc/Llama-3-ARDY-Mini-Core40-Browser)（NVIDIA の ARDY を WebGPU で動くようにした派生）がその動きを作り続け、
[flutter_vrm](https://github.com/kiarina/flutter_vrm) の VRM の体に流せるかを確かめます。

![エージェントとの 5 ターン（手を振る・喜ぶ・歩く・座る・踊る）の直後の様子](results/run4-turns.jpg)

続き: [ardy-mini-native-onnx](../../../12/05/ardy-mini-native-onnx/README.md)（ブラウザの外のネイティブの ONNX Runtime と Dart で動かした。2 秒分を Mac の CPU で 0.12〜0.41 秒、読み込み 1 秒前後）

関連: [spirit-canvas](../spirit-canvas/README.md)（同じ Codex の thread の作りと、Flutter の WebView の扱い。`../../../../docs/flutter-webview.md`）

## Purpose

1. ARDY Mini（ONNX Runtime Web の WebGPU 専用）を、Flutter のアプリの中の WebView（macOS の WKWebView）で動かせるか
2. 作った動きを flutter_vrm の正規化ボーンへ写して、途切れずに再生できるか（生成は再生より速いか）
3. LLM エージェントが会話の流れで動きを選び、指示から体が動くまでどれくらいかかるか

評価は、アプリの制御用 API（`/status`・`/screenshot`）で取る時間・止まった回数と、画面の撮影を目で見ることで行いました。

## Answer

- **同時に動かせる体の数は、Windows（RTX 3080 Ti）で 5 体、Mac（M1 Max）で 2 体まで**（[下の「同時に何体」](#同時に何体2026-12-02)）。1 つのモデルを読み込んだまま体ごとに生成の流れを持ち、生成は順番に回す
- **Windows でも動いた**（[下の「Windows」](#windows2026-12-02)）。WebView2 でも WebGPU と `shader-f16` が使え、続きの 40 フレームは 0.24〜0.37 秒で、Mac の 3 倍ほど速かった
- **動いた。** WKWebView の中で WebGPU が使え、`shader-f16` もあって fp16 版が選ばれた。モデルの 3 つの ONNX（約 650 MB）を読み込み、40 フレーム（20 FPS で 2 秒分）ずつ作り続けて、VRM の体が手を振る・跳ぶ・歩く・座る・踊った
- **生成は再生より速い。** 最初の 1 回は 5.2〜6.1 秒（初回のシェーダーの準備などを含む）。続きの 40 フレームは 0.68〜1.3 秒（2 秒分の動き）で、再生が生成を待って止まったことは、窓が見えている間は 1 度もなかった
- **エージェントの指示から体が動くまで、ターンの開始から 2.8〜4.2 秒。** 内訳は、LLM が `move` を呼ぶまで 1.9〜3.1 秒（gpt-6.1-terra、effort low）、そこから新しい動きが画面に出るまで 0.83〜1.06 秒。
  後者の大半は ARDY Mini の「1 秒先から切り替える」仕組み（20 フレームの余白）によるもので、生成そのものは 0.73〜1.05 秒
- **エージェントは会話に合った英文を自分で作った。**「一緒に喜んで」→ `A person jumps up and down with both arms raised.`、「疲れたでしょ」→ `A person sits down and rests.` など、5 ターンすべてで `move` を 1 回呼んだ
- **モデルの読み込みが重い。** キャッシュ済みでも、起動から使えるまで 76〜119 秒（窓が見えているとき）。大半は 3 つの ONNX のセッション作成（WebGPU のシェーダーの準備）とみられるが、内訳は測っていない
- **窓が隠れていると止まる。** 窓が他の窓の後ろにあった回は、読み込みが 231 秒、生成が 1.4〜4 秒に遅くなり、Flutter のフレームが進まず再生もほぼ止まった（[run5-hidden-window.jpg](results/run5-hidden-window.jpg)。T ポーズや同じ絵が並ぶ）。
  再生をフレームの刻みで進めているため。常に見せておく使い方が前提
- **落とし穴: 歩く動きで hips を原点から遠くへ動かすと、髪が消えた。** スキンメッシュの描画の範囲が休みの姿勢の場所のままになり、カリングされたとみられる（[walk-hips-only-hair-culled.jpg](results/walk-hips-only-hair-culled.jpg) の右端）。
  flutter_vrm `6cdf97d` では、ARDY Mini 自身のビューアと同じく水平の移動を VRM の根のノードに持たせて避けた（[walk-root-motion.jpg](results/walk-root-motion.jpg)）。
  原因は flutter_scene が skinned mesh のカリングの範囲を休止姿勢と glTF のアニメーションから焼くことで、flutter_vrm `1569bdb` で直した。
  **今の版は flutter_vrm `1569bdb` で、回避を外して hips に移動をそのまま渡しても髪は消えない**（[下の「flutter_vrm を上げた」](#flutter_vrm-を上げた2026-11-27)）

## 計測（MacBook Pro M1 Max 64GB、macOS 27.2.1、窓が見えている回）

エージェントとの 5 ターン（`drive.py`、run 4）。ターンは Codex の `turn/start` から `turn/completed` まで。「画面に出る」は、新しい動きの最初のフレームを再生が通った時刻。

| 発言 | エージェントが選んだ動き | ターン | `move` まで | 生成（40 フレーム） | 指示 → 画面に出る |
| --- | --- | ---: | ---: | ---: | ---: |
| こんにちは！ちょっと手を振ってみて | A person waves with the right hand. | 4.9 s | 3.0 s | 0.75 s | 0.83 s |
| 今日はいいことがあったんだ。一緒に喜んで！ | A person jumps up and down with both arms raised. | 4.3 s | 2.1 s | 0.73 s | 0.92 s |
| ちょっと向こうまで歩いてきて | A person walks forward slowly. | 3.4 s | 1.9 s | 0.91 s | 0.94 s |
| 疲れたでしょ、座って休んでいいよ | A person sits down and rests. | 4.8 s | 2.0 s | 0.74 s | 0.95 s |
| 最後にダンスを見せて | A person dances happily, moving both arms and stepping from side to side. | 5.2 s | 3.1 s | 1.05 s | 1.06 s |

- 再生が生成を待った回数: 0（run 4 の全体）。描画は 120 fps（デバッグ build）
- 続き（append）の 40 フレームの生成: run 4 は 0.68〜0.85 秒、直接指示した回（run 1）は 1.2〜1.3 秒。回によってばらつく理由は分かっていない
- 内訳の例（続きの 1 回）: 文のエンコード 27 ms、拡散（10 ステップ）627 ms、デコード 21 ms
- モデルの読み込み（キャッシュ済み）: 76 秒（run 2）、119 秒（run 4）、231 秒（run 5、窓が隠れていた）。初回のダウンロードを含む回は測っていない

![手を振る（直接の指示）](results/direct-wave.jpg)

## flutter_vrm を上げた（2026-11-27）

**この lab は、labs の「依存はバイト一致を示せるときだけ上げる」の例外です。** 作った翌日の続きとして、オーナーの指示で同じ lab のまま flutter_vrm を `6cdf97d` → `1569bdb`（skinned mesh のカリングの範囲を姿勢に合わせる修正）に上げました。
上の「計測」までの数字と画像は `6cdf97d` のときのもので、ここから下が `1569bdb` で取り直したものです。

- 根のノードに移動を持たせる回避を外し、ARDY の hips の位置をそのまま `setHipsPosition` に渡した。円を描いて歩かせ（約 20 秒）、髪も体も消えなかった（[walk-hips-1569bdb.jpg](results/walk-hips-1569bdb.jpg)）
- 同じ 5 つの発言（`drive.py`、run 7）。動きが画面に出てから 0.75 秒おきに 4 枚撮った（[run7-turns.jpg](results/run7-turns.jpg)、1 行が 1 ターン）

| 発言 | エージェントが選んだ動き | ターン | `move` まで | 生成 | 指示 → 画面に出る |
| --- | --- | ---: | ---: | ---: | ---: |
| こんにちは！ちょっと手を振ってみて | A person waves with the right hand. | 5.1 s | 2.9 s | 0.77 s | 0.96 s |
| 今日はいいことがあったんだ。一緒に喜んで！ | A person jumps with both arms raised. | 4.0 s | 2.1 s | 0.73 s | 0.97 s |
| ちょっと向こうまで歩いてきて | A person walks forward slowly. | 4.9 s | 2.6 s | 0.71 s | 0.92 s |
| 疲れたでしょ、座って休んでいいよ | A person sits down and rests. | 4.3 s | 2.0 s | 0.79 s | 0.81 s |
| 最後にダンスを見せて | A person dances energetically, swinging both arms and stepping side to side. | 5.4 s | 3.0 s | 0.75 s | 0.89 s |

- 再生が生成を待った回数: 0。モデルの読み込み（キャッシュ済み）は 53〜55 秒（run 6・7）
- 撮った絵では、手を振る・腕を上げて跳ぶ・こちらへ歩く・しゃがんで座り込む、が出た。**ダンスは座った姿勢から始まったので、撮った 3 秒の間は立ち上がって体を揺らすまでで、腕を振って左右に踏むところは写っていない**（続きは見ていない）
- `drive.py` の撮影が、デバッグ build の `RepaintBoundary.toImage` の assert（`!debugNeedsPaint`）で時々 500 になった。フレームの終わりを待ってから撮り、失敗したら撮り直すようにした

## Windows（2026-12-02）

同じアプリを Windows 向けにも build し（WebView は `webview_all_windows` の WebView2 に差し替え）、Windows の機で動かした。エージェントはつながず（`AGENT=0`）、制御用 API から英文を直接送った。

- **WebView2（Chromium 159）でも WebGPU が使え、`shader-f16` があって fp16 版が選ばれた**（GeForce RTX 3080 Ti）
- **モデルの読み込みは、初回のダウンロード（約 650 MB）を含めて 30 秒**（起動から 36 秒）。Mac のキャッシュ済みの 53〜119 秒より短い
- **生成は Mac の約 3 倍速い。** 最初の 1 回は 5.6 秒（文 1.9 秒・拡散 1.8 秒・デコード 1.8 秒）、続きの 40 フレームは 0.24〜0.37 秒（拡散 0.20〜0.31 秒）。再生が生成を待ったのは 0 回、描画は 144 fps（release build）
- 指示から画面に出るまで 0.83〜1.0 秒。生成は 0.24〜0.38 秒で、残りは「1 秒先から切り替える」余白
- 手を振る・円を描いて歩く・腕を上げて跳ぶ・床に寝転ぶ、を送り、どれも切り替わった。撮った絵（[windows-motions.jpg](results/windows-motions.jpg)、指示の 2 秒後から 1 秒おきに 3 枚）では、歩く・寝転ぶははっきり写った。手を振る・跳ぶは、撮った瞬間がちょうど腕を下ろしたところで、腕を上げた絵は写っていない

| 指示 | 生成（40 フレーム） | 指示 → 画面に出る |
| --- | ---: | ---: |
| A person waves with the right hand. | 0.38 s | 0.87 s |
| A person walks forward in a circle. | 0.25 s | 0.94 s |
| A person jumps with both arms raised. | 0.25 s | 1.00 s |
| A person lies down on the floor and falls asleep. | 0.24 s | 0.83 s |

Windows で踏んだもの:

- **アプリのフォルダに symlink があると、Flutter の build hook が `UnimplementedError`（`TracingDirectory.wrapLink`）で落ちる。** Mac から `app/macos` ごと送ったら、`macos/Flutter/ephemeral/.symlinks` が入って `flutter assemble` が MSB8066 で止まった。`tools/windows/send.sh` は `app/macos` を送らない
- build と起動は ssh のセッションからではなく対話のスケジュールタスクで走らせる（`tools/windows/task.ps1`）。git の依存（flutter_vrm・flutter_scene）のために `PUB_CACHE` を短いパスの専用のものにする
- ページの Cache Storage（モデル）は `%LOCALAPPDATA%\webview_all_windows\ardy_vrm_agent\EBWebView` に入った（約 830 MB）

## 同時に何体（2026-12-02）

`AVATARS=n` で n 体の VRM を並べ、体ごとに ARDY の生成の流れ（セッション）を 1 つずつ持たせた。モデルは 1 回だけ読み込み、ワーカーが生成を 1 回ずつ順番に（来た順に）回す。
`bench_streams.py` で、(1) 動きを変えずに続きを作るだけの 20 秒（steady）、(2) 1.2 秒おきに順番に 1 体ずつ動きを変える 40〜60 秒（changes）を流し、再生が生成を待って止まった時間と、動きを変えてから画面に出るまでを測った（エージェントなし）。

| 機 | 体数 | steady: 止まった時間（1 体あたり / 20 秒） | changes: 止まった時間（1 体あたり） | 指示 → 画面に出る（中央値・最大） | 1 回の生成 |
| --- | ---: | ---: | ---: | ---: | ---: |
| Windows（RTX 3080 Ti） | 5 | 0 秒 | 0 秒 / 64 秒 | 0.89 秒・1.0 秒 | 0.24 秒 |
| Windows（RTX 3080 Ti） | 8 | 0.02 秒 | 19〜20 秒 / 64 秒 | 2.6 秒・3.7 秒 | 0.26 秒 |
| Mac（M1 Max） | 2 | 0 秒 | 2.7 秒 / 44 秒 | 1.5 秒・1.6 秒 | 0.67〜0.77 秒 |
| Mac（M1 Max） | 3 | 2.1〜2.4 秒 | 12〜13 秒 / 44 秒 | 2.1 秒・2.3 秒 | 0.69〜0.74 秒 |
| Mac（M1 Max） | 5 | 8.0〜8.7 秒 | 34〜37 秒 / 63 秒 | 3.4 秒・4.4 秒 | 0.67 秒 |

- **1 回の生成（2 秒分）の時間で 2 秒を割った数が、ほぼそのまま上限になった。** 1 回の生成は体数で変わらず（Windows 0.24 秒・Mac 0.67〜0.77 秒）、順番待ちが体数に比例して伸びる。上限は Windows で約 8 体、Mac で約 3 体
- **ただし動きを変えると、その体は 1 秒先から作り直すので、生成の量が増える**（作ってあった先の分を捨てる）。そのため、動きを頻繁に変えると上限より手前で止まり始める。1.2 秒おきに変えると、Windows は 5 体まで止まらず 8 体で 3 割ほど止まり、Mac は 2 体でも少し止まった（短い停止が 10 回ほど）
- **Windows の 5 体は 1 体のときと変わらなかった**（指示 → 画面に出るまで中央値 0.89 秒）。Mac は 2 体で 1.5 秒、3 体で 2.1 秒と、待ちの分だけ遅れた
- 描画は Windows の 5 体で 105〜122 fps、8 体で 76 fps（release build）。Mac は 2〜5 体とも 113〜120 fps（デバッグ build）
- 並べた絵: [windows-5-avatars.jpg](results/windows-5-avatars.jpg)（窓の幅が狭く、両端の体は切れている）

作りの変更:

- 写した ARDY Mini の推論ワーカーと約束（`web/src/ardy/inference.worker.ts`・`runtime/protocol.ts`）に、`generate` の `stream`（体ごとのセッションの名前）を足した。無いときは元の 1 本のセッション
- ページ（`web/src/main.ts`）は生成の頼みを来た順の待ち行列に入れ、1 回ずつワーカーへ渡す。結果に `stream` と待った時間（`queueMs`）を付けて返す
- アプリは `AVATARS` の数だけ VRM を 1.5 m おきに並べ、体ごとに `MotionDirector`（`stream` は `s0`, `s1`, …）を持つ。制御用 API の `/motion?stream=<番号>` で体を選ぶ

## How it works

```text
app/                      Flutter（macOS）
  lib/main.dart           画面（VRM・WebView・会話）、道具 move、制御用 API（CONTROL_PORT）
  lib/agent.dart          codex app-server の thread 1 本（spirit-canvas の spirit.dart を写したもの）
  lib/rpc_client.dart     codex app-server との JSON-RPC（同上）
  lib/bridge.dart         web/dist を配るループバックの HTTP サーバーと、WebView とのやり取り（macOS は WKWebView、Windows は WebView2）
  lib/motion.dart         動きのタイムライン・再生位置・続きの生成と切り替え、VRM への書き込み
web/                      WebView の中のページ（UI なし）
  src/main.ts             推論ワーカーとアプリの橋渡し。生成した塊を VRM の正規化ボーンの回転へ写して送る
  src/ardy/               ARDY Mini の web/src から写したもの（runtime/・推論ワーカー・motion-data・vrm-retarget）
drive.py                  制御用 API で会話を流し、撮影と計測を出す
```

- **推論は ARDY Mini の推論ワーカーをそのまま使う。** ページはワーカーにモデルの読み込み（`loadModel`）と生成（`generate` の `replace`・`append`・`branch`）を頼むだけ。
  モデルは Hugging Face の固定した commit（`1c21362e`）から取り、ページの Cache Storage に残る
- **VRM への写し方も ARDY Mini のもの（`vrm-retarget.ts`）。** Core27 の骨の大域の回転から、VRM の正規化ボーンの局所の回転を作る。flutter_vrm の正規化ボーン
  （VRM 1.0 のモデル空間、+X が左、+Z が前）は three-vrm と同じ約束なので、四元数をそのまま `setNormalizedRotation` に渡せた
- **タイムラインはアプリ（Dart）が持つ。** 残りが 30 フレームを切ったら同じ文で続きを作る。文が変わったら、再生位置の 20 フレーム先から作り直す（ARDY Mini のアプリと同じ）。
  生成中に新しい文が来たら、終わってから作り直す
- **エージェントの道具は `move` 1 つ。** 指示（`_instructions`）で、英文の「A person ...」の形で書くこと、動きは次の `move` まで続くこと、返事は日本語で短くすることを伝えた

## 実行

```sh
mise run build          # web/dist（npm）と macOS のアプリ（Flutter）
CONTROL_PORT=18795 mise run run
python3 drive.py 18795 work/frames/   # 別の端末で。会話を流して撮影と計測を出す
```

- 同時に何体: `AVATARS=5 AGENT=0 CONTROL_PORT=18795 mise run run` で起動し、`python3 bench_streams.py 18795 --steady 20 --changes 60 --every 1.2`。Windows では `avatars.txt` に体数を書いてから `task.ps1 run`、Windows の機で同じ `bench_streams.py` を流す
- VRM は `VRM_PATH`（既定は `work/assets/Seed-san.vrm`。Git に入れていない。VRoid の Seed-san など VRM 1.0 を置く）
- エージェントのモデルは `MODEL`（既定 `gpt-6.1-terra`）、`EFFORT`（既定 `low`）。`AGENT=0` でエージェントなし（右の欄の「motion」に英文を直接入れられる）
- Codex の CLI（`codex app-server`）とそのログインが要る。モデルの一覧は `~/.codex/models_cache.json` から読む
- 初回はモデル（fp16 で約 650 MB、fp32 で約 685 MB）をダウンロードする
- Windows: `HOST=<ssh の宛先> tools/windows/send.sh` で送り、Windows の機で `tools\windows\task.ps1 build`、`task.ps1 run`（対話のスケジュールタスクで build・起動）、`task.ps1 stop`。制御用 API は `127.0.0.1:18795`

### 落とし穴

- `Info.plist` に `FLTEnableFlutterGPU` が要る（flutter_scene）。無いと例外の赤い画面になる
- `flutter create` の既定の Swift Package Manager の Xcode プロジェクトは、2 回目の build で「Cycle in dependencies between targets 'Runner' and 'Flutter Assemble'」で落ちた（Xcode 27.2）。
  CocoaPods へ切り替えても、`flutter clean` しない build は「Cycle inside Flutter Assemble」で落ちた。`flutter clean` してからだと通る。`mise run build` は落ちたら clean してやり直す
- ARDY Mini のマニフェストの `skeleton` は生の形（`joint_names` など）なので、`vrm-retarget.ts` に渡す前に `normalizeSkeletonMetadata` を通す。通さないと例外になり、ワーカーのイベントの中で黙って消えた

## 環境

- MacBook Pro M1 Max 64GB、macOS 27.2.1、Xcode 27.2
- Windows: Core i9-12900K・GeForce RTX 3080 Ti・64 GB、Windows 11、Visual Studio 2022 17.14、WebView2 Runtime 159.0.4402.13、`webview_all_windows` 1.5.2
- Flutter 3.47.2、`webview_flutter` 4.14.x（WKWebView）、flutter_vrm `1569bdb`（「計測」までは `6cdf97d`）、flutter_scene `0e263beb`
- Node 22、onnxruntime-web 1.27.0、@huggingface/tokenizers 0.1.3、vite 8.1.5
- ARDY Mini のソース `intsuc/ardy-mini@5e9ce2da`、モデル `intsuc/Llama-3-ARDY-Mini-Core40-Browser@1c21362e`
- Codex CLI 0.172.0、gpt-6.1-terra（effort low）

## 結論が成立する範囲・未確認のこと

- macOS（WKWebView、M1 Max）と Windows（WebView2、RTX 3080 Ti）の 1 台ずつ。iOS・Android の WebView、`shader-f16` の無い GPU（fp32 版）は見ていない。Windows ではエージェントをつないでいない
- エージェントのモデルは 1 つ、会話は 1 本（5 ターン）。英文の質で動きがどれだけ変わるかは比べていない
- 動きの質は目で大筋を見ただけ（ダンスは座った姿勢からのつなぎしか撮れていない）。足の滑り・接地・つなぎ目の不自然さは評価していない。指の骨は親指の付け根だけ動き、ほかの指は休みの姿勢のまま
- 読み込みの時間の内訳（キャッシュの検証・セッション作成）は分けて測っていない

## ライセンス

- `web/src/ardy/` は ARDY Mini（Apache-2.0、Copyright (c) 2026 intsuc。ARDY 本体は NVIDIA）から写したもの。`vrm-retarget.ts` は three-vrm の型の import を、この lab の中の別名に変えた。`inference.worker.ts`・`runtime/protocol.ts` には体ごとのセッション（`stream`）を足した。
  元の `LICENSE`・`NOTICE` と ONNX Runtime のライセンスは `web/notices/`
- モデルの重みはこのリポジトリに含めず、実行時に Hugging Face から取る。モデルは複合の条件（動きのモデルとデコーダーは NVIDIA Open Model License、文のエンコーダーは all-MiniLM-L6-v2 由来で Apache-2.0、教師は Meta Llama 3）で、
  詳細はモデルのページの `MODEL_TERMS.md`。Licensed by NVIDIA Corporation under the NVIDIA Open Model License.
