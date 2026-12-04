# A canvas mode for a spirit's chat: gpt-6.2-sol lays out text, SVG, a VRM body, media, buttons and web views with tools; actions, timelines and spirit-written JavaScript run without the model; screens are saved and reused with new values; a body that speaks over web slides, and a touchable 3D world of shapes, panels, Blender models and several bodies that look at things and play VRMA motions, with a moving camera; and a canvas inside the chat that stays live only while it is the last thing, then ends as a card; and canvases that read and write the family's PC (the Host) by path, and nowhere else, over a WebRTC tunnel with TURN relays; the Host pushes its changes so several devices share one screen; saved screens keep pages and scripts as files the spirit edits in part

チャットの画面に「キャンバス」のモードを足し、spirit（Codex の thread）が道具でキャンバスに好きなものを置けるかを確かめます。
入力欄はそのままです。上の履歴の代わりに、spirit が文字・絵・3D の自分の姿・写真・動画・音声・ボタン・選択肢・入力欄を座標を決めて置き、
アニメーションさせます。ユーザーが押した・選んだ・入れたことは、spirit へのメッセージとして返ります。

![秋を選ぶと描かれた絵（紅葉は 6 枚がそれぞれ別の軌道で舞い、川面の光がゆらめく）](results/s4-choose.jpg)

## Purpose

1. Flutter のアプリで、宣言した要素（JSON）だけからこの種類の画面を描けるか。VRM・動画を含めて、spirit が見るための画像に撮れるか
2. 本番級のモデル（gpt-6.2-sol）が、座標で配置して崩れない画面を自分で組めるか。押された・選ばれたことに画面で応えられるか
3. 1 画面にかかる時間とトークン。どこが重いか

評価は、画面の撮影（`canvas_view` と同じ撮り方）を目で見ることと、ターンごとの時間・道具の回数・トークン（Codex の `thread/tokenUsage/updated`）で行いました。

## Answer

- **作れた。** 見本（モデルなし）で 10 種類の要素がすべて描け、`RepaintBoundary.toImage` の撮影に VRM（flutter_scene）と動画も写った。アニメは止まらずに回る
- **gpt-6.2-sol は、整った画面を自分で組んだ。** 自己紹介では、カードの文・飾りの星・全身の VRM・「手を振り返す」ボタンを配置し、`canvas_view` で見て位置と構図を直した。
  季節の問いでは 4 枚の SVG の絵と選択肢を出し、「秋」を押すと夕暮れの川辺を描き直して、紅葉 6 枚に別々の軌道のアニメを付けた
- **画面のボタンを実際に押すと spirit に届き、画面で応えた。** 「手を振り返す」を押すと、VRM を `cheer` のポーズと `happy` の表情にし、星を脈打たせた（10 秒、道具 2 回）
- **遅い。** 新しい画面を作るターンは 50 秒〜4 分。特に SVG の絵を描くターンは、出力が 8,000〜11,000 トークンになり、最初の道具の呼び出しまで 12〜21 秒かかった
- **`canvas_view` が自分の書いた SVG を毎回全文返していたのが、入力を膨らませていた。** 長い SVG を長さだけにすると、同じ「秋の絵」のターンの入力が 435,461 → 178,919 トークン、時間が 240 → 168 秒になった（絵は別物なので条件は揃っていない。下の表）
- チャットのモードでは道具を使わずに普通に返した（6 秒）。チャットのまま「絵で見たい」と頼むと、キャンバスに描いて「切り替えると見える」と案内した
- **Part 2: spirit を通さずに動かす仕組み（要素の `on`、状態と `{{name}}`、タイムライン、spirit が書く JavaScript、通知の区別）を足すと、押したときの反応が 4〜9 ms になった。**
  Sol は 4 つのシナリオをすべて自分で書いたスクリプトで作り、タイマーの終わりにはスクリプトから spirit を起こした（[Part 2](#part-2-spirit-を通さずにアプリだけで動かす)）
- **Part 3: 画面を丸ごと JSON 1 つに保存し、値を差し替えて呼び出せるようにした。** 数学の脱出ゲームをゼロから作ると 276 秒、別の会話で英語版を頼むと、作り置きを呼び出して 39 秒（出力 11,577 → 1,415 トークン）。
  効果音と、クロスフェードする BGM も足した（[Part 3](#part-3-作り置きの画面と音)）
- **Part 4: WebView の要素で、`asset://` の差し込み、ページの JS のイベントを spirit へ、spirit が外からページの状態を読む、の 3 つができた。** Sol が web で作ったもぐらたたきは、10 秒で spirit を起こして応援させ、終わりに結果を話させた。
  spirit に見せる撮影には WebView が写らない（[Part 4](#part-4-web-要素webview)）
- **Part 5: キャンバスを端末の大きさにし、`%` と `anchor` で置けるようにした。** 窓を縦長・横長にすると要素が追従し、向きが変わると spirit が起きて確かめた（[Part 5](#part-5-画面の大きさに合わせる)）
- **Part 6: WebView も spirit に見せる撮影に入るようにした。** WebView 自身にページを撮らせ、舞台の撮影に重ねる。窓をしまったままでも撮れた（[Part 6](#part-6-webview-も-spirit-に見せる撮影に入れる)）
- **Part 7: iOS（Simulator・iPad Air 4 の実機）と Android（Pixel 6）で、画面の側がすべて動いた**（モデルなし）。WebView の撮影も重なった。Android はアプリが裏にある間は古い絵になる（[Part 7](#part-7-ios-と-android-で確かめる)）
- **Part 8: Windows でも全部動き、spirit（gpt-6.2-sol）もつながった。** WebView は Windows だけ WebView2 の `webview_all_windows` に差し替え、動画は `video_player_win` を足し、
  スクリプトの JS が UTC になるのを直した（[Part 8](#part-8-windows-で確かめる)）
- **Part 9: WebView のスライドの上に VRM を重ね、声で解説させられた。** 前面の層・OS の声の読み上げ・声に合わせた口・スクリプトからページを送る、を足した。前面の要素の下のページは、どの OS でも押せない（[Part 9](#part-9-webview-のスライドの上に体を重ねて声で解説する)）
- **Part 10: ページの部屋の上で、体が歩く・仕事する・うたた寝し、触ると部位ごとに反応する作り置きを作った**（モデルなし。[Part 10](#part-10-部屋の背景の上で-spirit-がうろちょろし触ると反応する)）
- **Part 11: 3D の世界（flutter_scene）を、今までと同じ要素の延長で置けた。** 形・文字や絵の板・VRM・カメラが `canvas_update` の遷移とスクリプトでそのまま動き、触った物と体の部位が出来事になる。
  2D の要素を HUD に重ね、予定に寄る・戻るを作った。Sol は 1 回で 44 個の部屋を破綻なく組んだ。4 つの OS で動いた（デバッグで Pixel 6 だけ 55 fps）（[Part 11](#part-11-3d-の世界flutter_sceneに文字絵形体を置きカメラを動かす)）
- **Part 12: 3D の世界を、物理の空と太陽・点光源・ブルーム・霧・粒子・大量の配置まで広げた。** 浮島の庭（148 要素、草や星など 5,446 個）で、夕暮れから夜・朝が移り、灯籠・ホタル・回る結晶が動く。macOS のデバッグで 80〜113 fps。Sol に「夜の海辺の灯台」を頼むと、12 分・349 要素で、回る灯台の光・月の道・移ろう空・触る反応まで作って保存した。最初の数回だけ約 20 秒後に 5 fps へ落ちて戻らず、原因は分かっていない（追記（2026-12-04）: macOS の App Nap と分かった。Part 12 の「踏んだこと」）（[Part 12](#part-12-3d-の世界でどこまでリッチにできるか)）
- **Part 13: Blender で作ったモデル（`.glb`）を、要素 `model` で 3D の世界に置けた。** Blender をスクリプトで動かして作った風車が、島の上で羽を回し、夜は窓が光り、実際のクリックで反応した（[Part 13](#part-13-blender-で作ったモデルを-3d-の世界に置く)）
- **Part 14: 画像を貼ったモデル（絵のイーゼル・写真の地球儀）も写った。** モデルの大きさとアニメーションを spirit に渡すと、Sol は 3 つのモデルで「風待ち岬」を 8 分で組み、触る反応を付けて保存した（[Part 14](#part-14-画像を貼ったモデルとspirit-にモデルで場面を作らせる)）
- **Part 15: 体が物を見る（目・首・頭が物を追う）、体を 5 体並べる（3D の世界で 5.1 秒・約 1.4 GB・93〜106 fps）ができた。** 窓が別の画面にあるとフレームが 0 になることも分かった（[Part 15](#part-15-体が物を見る体を-5-体並べる)）
- **Part 16: VRMA を 2D でも 3D でも、体ごとに好きなだけ流せるようにした。** 自作の 8 本で、5 体が別々に踊る・跳ぶ・走る・拍手する・椅子に座るを流し、切り替えもなめらかにつないだ（3D で 84〜97 fps）（[Part 16](#part-16-体ごとに好きな-vrma-を流す2d3d-とも)）
- **Part 17: チャットの流れの中にキャンバスを置き、一番下にあるあいだだけ使えるようにした。** 誰かが次に書くと、最後の様子の絵と結果の 1 行の札になる（[Part 17](#part-17-チャットの流れの中にキャンバスを置く)）
- **Part 18: キャンバスから家族の PC（Host）へ、パスだけで読み書きできるようにした。** スクリプトの `sg.http(path)`、ページの `host://`、spirit の `host_http` が同じ Host に届き、ほかの宛先は断る。
  別の端末の書き込みに 0.6 秒で追従した。Sol に家族のメモの画面を頼むと、Host のメモを読み書きし 5 秒ごとに更新する画面を 7.7 分で作って保存した（[Part 18](#part-18-キャンバスから家族の-pchost読み書きする)）
- **Part 19: その口を WebRTC のデータチャネル越しにした（TURN の中継も）。** Mac と Pixel 6 から、つなぐまで 0.8〜1.3 秒、小さな要求の中央値は直接 2〜16 ms・TURN の中継 14〜22 ms、約 300 KB の写真は 63〜215 ms。
  Host 側が落ちても約 5 秒で張り直した。Sol は TURN の中継越しに、写真のアルバムと家族で共有するお気に入りを 4.3 分で作った（[Part 19](#part-19-家族の-pc-への口を-webrtc-のトンネルにする)）
- **Part 20: Host から変化を押し出す口（スクリプトの `sg.on('host', …)`、ページの `sg.onHost`）を足した。** TURN の中継越しの 3 台（Mac 2 つ・iOS Simulator）で、変化が各端末に届いて Host へ返るまで中央値 11〜15 ms、
  3 台で同時に押した 30 回はすべて数えられ、全員の画面が同じ数になった。Sol は早押しクイズを 7.4 分で作り、3 台で同時に押した 3 問とも、全員の画面に同じ勝者が出た（[Part 20](#part-20-host-から変化を押し出す複数の端末で同じ画面)）
- **Part 21: 保存した画面をフォルダにし、ページの HTML とスクリプトをファイルにした。** JSON は URI で指し、読み込むときに文字列へ戻してから今までどおり作る。spirit は `canvas_file` でファイルの一部を直し、その部分だけ読み直される。
  ただ、Sol に同じアプリを 5 往復で育てさせると、JSON に入れたままの形のほうが速く安かった（直す 4 往復で 393 秒・出力 15,959 トークン、ファイルの形は 678 秒・23,518、`find`（grep の形）を足しても 778 秒・31,052）。Sol は JSON の形でも、HTML を文字列で置き換えるスクリプトを自分で書いて 1 回でまとめて直していた。まとめて置き換える口（`edits`）と「全文を 1 回読み、まとめて 1 回で直し、1 回見る」の指示で、346 秒・道具 22 回と JSON の形を抜いた。CSS も 1 ルール 1 行で書いた（[Part 21](#part-21-ページとスクリプトをファイルにする)）

| | |
| --- | --- |
| ![見本](results/demo.jpg) | ![自己紹介](results/s1-intro.jpg) |
| 見本（モデルなし）。左は VRM（`wave`、`happy`）、右上は写真と動画、太陽は回転、顔は 2 コマのパラパラ、丸は跳ねる | 自己紹介。spirit が組んだもの（VRM は `framing: full`） |
| ![季節の問い](results/s3-ask.jpg) | ![街の一日](results/s5-media.jpg) |
| 「好きな季節を選択肢で聞いて」。4 枚の絵は SVG で spirit が描いた | 手元の写真・動画・音声で「街の一日」。朝・午後・夜の切り替えと再生はボタン |

## How it works

```text
app/lib/
  main.dart               画面（チャット / キャンバスの切り替え、入力欄、字幕）、道具の実行、イベントを spirit へ
  spirit.dart             codex app-server の thread 1 本（dynamicTools、code mode を切ったモデル表）
  spirit_tools.dart       道具の定義（JSON Schema）と spirit への指示
  canvas/canvas_model.dart  要素・アニメ（キーフレーム）・イベント
  canvas/canvas_view.dart   1280x800 の舞台を窓に合わせて縮める。要素ごとの描画、撮影
  canvas/vrm_element.dart   VRM（flutter_vrm）。ポーズ・表情・.vrma・構図・口パク
  control_server.dart     検証用のローカルの HTTP（送る・モード・イベント・撮影・状態）
  demo_scene.dart         モデルを使わない見本
drive.py / wait_turn.py   検証の操作と記録
```

### 道具

| 道具 | すること |
| --- | --- |
| `canvas_view(image?)` | 今のキャンバスを画像と要素の一覧で見る。ユーザーがどちらのモードかも返す |
| `canvas_put(elements[])` | 要素を置く（同じ id は置き換え）。1 回で画面全体を置ける |
| `canvas_update(id, props, transition_ms?, easing?)` | 一部の属性を変える。`transition_ms` で位置・大きさ・透明度などをなめらかに動かす |
| `canvas_animate(id, keyframes[], duration_ms, repeat, alternate, easing)` | キーフレームのアニメ。アプリが再生し、spirit はフレームごとに呼ばない |
| `canvas_remove(ids)` / `canvas_clear(background?)` | 消す |
| `canvas_media()` | 見せてよい写真・動画・音声・VRM・VRMA の名前 |

要素の種類は `text`・`shape`・`image`・`svg`（`frames` でパラパラ）・`video`・`audio`・`vrm`・`button`・`choices`・`input`。
すべて `id`・`x`・`y`・`w`・`h` を持ち、`z`・`opacity`・`scale`・`rotation`・`tappable` が共通です。属性の一覧は `spirit_tools.dart` の `_elementSchema`。

ユーザーの操作は `press`（ボタン）・`choose`（選択肢）・`submit`（入力欄）・`tap`（`tappable` の要素）・`ended`（動画・音声の終わり）で、
250 ms 以内のものをまとめて 1 通にし、`<canvas_event event="press" id="..."/>` の形で送ります。spirit の turn が動いていれば `turn/steer` で差し込みます。
ユーザーのメッセージにも毎回 `<ui mode="canvas"/>` を付けて、今どちらを見ているかを渡します。spirit の普通の返事は、キャンバスの下に字幕として出ます。

キャンバスの大きさは 1280x800 の固定で、窓に合わせて縮めます（spirit がいつも同じ座標で置けるように）。チャットのモードの間もキャンバスは描かれ続けます（spirit が見られるように）。

### Codex の設定

[司令塔の lab](../../../10/06/flutter-agent-orchestrator/README.md) と同じく、道具は `thread/start` の `dynamicTools`（`experimentalApi`）。
[API のように使う lab](../../../10/07/agent-runtimes-as-llm-api/README.md) で見つけた code mode を、`~/.codex/models_cache.json` を写して `tool_mode` などを null にしたモデル表（`model_catalog_json`）で切ります。
code mode のままだと道具の結果が 1 つの文字列になり、`canvas_view` の画像が画像として届きません。シェル・Computer Use・ブラウザなどの機能は thread ごとに切っています。

## Results

条件: MacBook Pro（M1 Max、macOS）、Flutter 3.47.2（Dart 3.13.2）、Codex CLI 0.172.0、`gpt-6.2-sol`（推論 effort は既定の low）、
ChatGPT のサブスクで実行。各シナリオ 1 回ずつ（ばらつきは見ていない）。

1 本の thread で続けて流した（s1〜s7）。トークンは累計の差分。「道具」の括弧内は `canvas_view` の回数。

| シナリオ | 時間 (s) | 最初の道具まで (s) | 道具 | 入力 | うちキャッシュ | 出力 |
| --- | ---: | ---: | --- | ---: | ---: | ---: |
| s1 自己紹介して | 56 | 4 | 10 (5) | 139,692 | 108,672 | 1,635 |
| s2 「手を振り返す」を押す（画面で実際にクリック） | 10 | 3 | 2 (0) | 51,124 | 50,432 | 177 |
| s3 好きな季節を選択肢で聞いて、答えたら絵を | 57 | 6 | 5 (2) | 121,399 | 113,536 | 2,325 |
| s4 「秋」を選ぶ（画面で実際にクリック） | 240 | 21 | 12 (2) | 435,461 | 395,264 | 10,773 |
| s5 写真・動画・音声で「街の一日」 | 116 | 3 | 10 (3) | 589,465 | 578,432 | 4,150 |
| s6 チャットのモードで朝ごはんの相談 | 6 | — | 0 | 59,007 | 58,624 | 166 |
| s7 チャットのまま「それ、絵で見てみたいな」 | 121 | 20 | 3 (1) | 253,026 | 242,176 | 5,339 |

`canvas_view` が長い SVG（300 文字を超える `markup`・`frames`）を長さだけ返すようにして、新しい thread で s3・s4 を流し直した:

| シナリオ | 時間 (s) | 最初の道具まで (s) | 道具 | 入力 | うちキャッシュ | 出力 |
| --- | ---: | ---: | --- | ---: | ---: | ---: |
| v2-s3 好きな季節を…（同じ文） | 49 | 4 | 3 (2) | 41,978 | 29,056 | 2,043 |
| v2-s4 「秋」を押す | 168 | 12 | 8 (1) | 178,919 | 167,168 | 7,845 |

- v2-s4 の差分には、間に挟まった空のイベントの 1 ターン（下の「失敗した試行」、入力 12,605）を含む
- v2 では spirit が選択肢ではなく 4 つのボタンで季節を聞いた。描いた絵も別物（[v2-s3](results/v2-s3-ask.jpg)、[v2-s4](results/v2-s4-choose.jpg)）で、比べは「同じ依頼で入力がどれだけ減ったか」の目安にとどまる
- 各ターンの記録（道具の引数・結果の先頭、要素の一覧）は `results/*.json`。長い文字列は 2,000 文字を超えると切ってある

### 観測したこと

- spirit は `canvas_view` で自分の画面を見て直した（s1 で 5 回）。直したのは位置・大きさ・VRM の構図で、文字のはみ出しはどのシナリオでも起きなかった
- s4 で spirit は、最初に 1 枚の SVG で背景を描き、葉を別の要素にして `canvas_animate` を 6 回、川面の光に 1 回呼んだ。そのあと見て、木の葉の層を別の SVG で足した
- 字幕として出る spirit の最初の一言（「キャンバスで、手を振ってごあいさつするね。」）は道具の前に出るので、待っている間の手がかりになった
- s5 の「朝・午後・夜」の切り替えボタンは、押すたびに spirit への往復になる作り（spirit が押されたら `canvas_update` で動画を替える前提）。押したときの反応は s2 から見て 10 秒前後になるはず（押していない）
- s7 で spirit はチャットのモードのまま描き、`canvas_view` の `mode: chat` を見て「切り替えると見える」と書いた。モードを切り替える道具は無い

### 失敗した試行・都合の悪い結果

- **VRM が背中を向けた。** 最初の版の `framing: full` は、カメラを +Z に置いていた。flutter_vrm の `VrmPortrait.bust` が返す向きを使うように直した。直す前の s1 で、spirit は撮影を 5 回見たが背中であることには触れず、そのまま「はじめまして」と返した
- **検証のスクリプトの誤り:** v2 で選択肢を探すスクリプトが、ボタンで聞かれたため空の `choose` イベントを送った。spirit は「季節がまだ選ばれていないみたい」と返した（5 秒）。そのあと「秋」のボタンを押し直した
- **2 回目以降のビルドが Xcode で失敗した。** `Cycle in dependencies between targets 'Runner' and 'Flutter Assemble'`。`build/macos` だけを消しても直らず、`flutter clean` からなら通った。
  そこで設定を `--dart-define` から環境変数に変え、`mise run build`（clean から）と `mise run run`（ビルド済みのアプリを環境変数付きで起動）に分けた
- `codex app-server` の既定のモデルは `gpt-6.2-astra` だった。この lab では `MODEL` の既定を `gpt-6.2-sol` にしている

## Part 2: spirit を通さずにアプリだけで動かす

Part 1 では、押すたびに spirit を往復した（ボタン 1 回で約 10 秒）。spirit が考えるのは組み立てるときだけにし、動かすのはアプリに任せる仕組みを足した。

### 足したもの

| | すること |
| --- | --- |
| 要素の `on` | 押した・選んだ・入れた・タップ・終わったときに、アプリがその場で動作の列を行う（`update`・`animate`・`put`・`remove`・`set`・`add`・`timeline`・`notify`）。`choose` は値ごとに分けられ、`$value` で値を差し込める |
| 要素の `notify` | ユーザーの操作をどう spirit に伝えるか。`now`（起こす）・`later`（次に話すときにまとめて渡す）・`none`。既定は、キャンバスの上で誰も扱わなければ `now`、`on` かスクリプトが扱えば `later` |
| 状態と `{{name}}` | 共有の値。文字・ボタンの文字の `{{name}}` に差し込まれ、値が変わるとすぐ表示も変わる。spirit は `canvas_state` で一部だけ書き換えられる |
| `canvas_timeline` | 時刻ごとの動作の列。繰り返し・1 周の長さを指定できる |
| `canvas_script` | spirit が書く JavaScript を、アプリの中で動かす。`sg.every`・`sg.after`・`sg.on`（操作・状態）・`sg.set`・`sg.update`・`sg.put`・`sg.animate`・`sg.notify(text, {wake})` |
| 通知 | 後回しの通知（`<canvas_notice>`、`handled` の付いた `<canvas_event>`）は、次に spirit へ送るメッセージの先頭にまとめて付く。起こす通知は 5 秒に 1 回までに間引き、間のものはまとめて送る |

スクリプトは、`flutter_js` 0.8.7 の 1 つの JavaScript の文脈（macOS では JavaScriptCore）で、fetch・XHR を入れずに動かす。
タイマーは JavaScript 側に持ち、アプリが 50 ms ごとに `__sg.tick` を呼ぶ。スクリプトからアプリへは `sendMessage` で、値を同期で返す。
ハンドラの中の例外は spirit への通知になり、3 回落ちたスクリプトは止める。読み込みの時点の構文エラーは道具の結果で返る。

**安全の範囲（lab の時点）:** ネットワーク・ファイル・DOM は無い。ただし、無限ループは止められない（UI と同じスレッドで同期に動くため、アプリが固まる）。製品にするなら、別の isolate かプロセスと実行時間の上限が要る。

### モデルなしの確認

`/tool` で道具を直に呼んで確かめた（`results/behaviors-demo.jpg`）: 毎秒進む時計（スクリプトが `sg.set`、文字は `{{time}}`）、`on` で数える回数と星のアニメ、0.7 秒ごとのスライドのタイムライン、
3 の倍数でスクリプトが後回しの通知を残す、構文エラーが道具の結果で返る、毎回落ちるスクリプトが 3 回で止まり通知は 2 件だけ残る。単体テスト（`test/behaviors_test.dart`）で `on`・`choose` の振り分け・テンプレート・タイムライン・通知の間引きを見ている。

### gpt-6.2-sol に流した結果

新しい thread で、b1〜b4 を続けて流した。

| シナリオ | 時間 (s) | 最初の道具まで (s) | 道具 | 入力 | うちキャッシュ | 出力 |
| --- | ---: | ---: | --- | ---: | ---: | ---: |
| b1 地理クイズを 3 問、答えたらその場で正誤と点数 | 69 | 14 | clear, put, script, view | 60,822 | 32,384 | 2,868 |
| b1 を解いた後「終わったよ！どうだった？」 | 31 | 5 | view, put, view | 68,858 | 61,184 | 1,160 |
| b2 1 分のタイマーと時刻、スタートボタン、終わったら声をかけて | 50 | 11 | media, clear, put, script, view | 127,650 | 122,624 | 2,066 |
| b2 のタイマーが終わってスクリプトが spirit を起こした | 2 | — | — | 23,444 | 23,040 | 21 |
| b3「タイマーは 3 分、時刻はオレンジに。ほかはそのまま」 | 24 | 20 | script, view | 73,016 | 62,208 | 982 |
| b4 自己紹介を 3 枚のスライドで 4 秒ごと、最後に「もう一度」 | 79 | 11 | view, clear, put, view, script, view | 198,340 | 184,704 | 3,365 |

| | |
| --- | --- |
| ![クイズ](results/b1-quiz-done.jpg) | ![タイマー](results/b2-timer.jpg) |
| b1 を 3 問解いた後。答え合わせ・点数・進み具合・次へはすべてスクリプト | b2 の集中タイム |

spirit が書いたスクリプトは `results/scripts/`（46〜61 行）。

- **押したときの反応が、spirit の往復なしになった。** クイズの選択・次へを 5 回押し、押してから画面の値が変わるまで 4〜9 ms（制御のポートから押して状態を読むまで。描画の時間は含まない）。その間 spirit は一度も起きなかった
- **時間で spirit を起こせた。** タイマーのスタートを画面で実際にクリックし、ちょうど 1 分後にスクリプトが `sg.notify(..., {wake: true})` で起こした。spirit は道具を使わず 2.5 秒で「1分経ったよ。集中タイム終了、おつかれさま！」と返した
- **Sol は 4 つとも JavaScript のスクリプトで作った。** `on`・`canvas_timeline`・`canvas_state` は一度も使わなかった。スライドショー（b4）もタイムラインではなくスクリプトだった
- **spirit は答えのボタンに自分で `notify: "none"` を付けた。** 押されたことを自分に知らせない選択で、「どうだった？」と聞かれると `canvas_view` で画面を読み、「3問中2問正解、第2問の正解は琵琶湖」と答えた（31 秒）
- **「ほかはそのまま」の部分の変更（b3）は、スクリプトの丸ごとの書き直しになった。** タイマーの長さと時刻の色をスクリプトの中に持っていたため。画面は作り直さず 24 秒で済んだが、長さを状態に出していれば `canvas_state` の 1 回で済んだはず（解釈）
- 「終わったら教えて」（b1）は、spirit を起こすのではなく、画面に「全3問終了！ 3問中2問正解」を出す形にした
- スライドは約 4 秒ごとに切り替わり、最後のスライドでだけ出る「もう一度」で最初に戻った。表示中に押しても何も起きない作り

## Part 3: 作り置きの画面と音

使ってみたオーナーから、spirit の字幕が出続けて邪魔だったことと、作っておいた画面をすぐ流したい、音や BGM を鳴らし・変えたい、という声があった。

### 足したもの

| | すること |
| --- | --- |
| 字幕 | 流れてくる間と、読み終える程度の時間（4 秒 + 1 秒に 8 文字）だけ出して消える。キャンバスに触ると消える |
| `canvas_save` | 画面を丸ごと 1 つの JSON に保存する（要素・背景・状態・タイムライン・スクリプトの元のコード・BGM）。`params` に、呼び出すときに差し替える状態の名前と説明を書く |
| `canvas_load` | 保存した画面を、`values` で params を差し替えて一度に出す |
| `canvas_scenes` | 作り置き（lab の `scenes/`、Git に入る）と spirit が保存したもの（`work/scenes/`）の一覧。名前・説明・params だけ |
| `canvas_audio`、動作の `sound`・`bgm`、`sg.sound`・`sg.bgm` | 効果音を 1 回鳴らす。BGM は 1 本で、曲を替えるとクロスフェード、同じ曲なら音量だけ動かす、`stop` でフェードアウト |
| 音の素材 | `make_sounds.py` が標準ライブラリだけで合成する（効果音 7 個、8 小節の BGM 3 曲）。ライセンスの要る素材は使わず、生成物は Git に入れない |

指示には「作る前に `canvas_scenes` を見て、合うものがあれば値を差し替えて呼び出す」「使い回せそうな画面は、変わりうる値を状態に出してから保存する」を足した。

### 結果

| シナリオ | 時間 (s) | 最初の道具まで (s) | 道具 | 入力 | うちキャッシュ | 出力 |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| c1 中1数学の宇宙基地からの脱出ゲーム、5 問、BGM と効果音つき、別の教科でも使えるよう保存して | 276 | 5 | 17 | 454,601 | 416,000 | 11,577 |
| c2 （アプリを起動し直した新しい thread で）「宇宙基地からの脱出ゲーム、今度は中学1年の英語でやりたい」 | 39 | 4 | 4 | 67,594 | 38,784 | 1,415 |

| | |
| --- | --- |
| ![呼び出した英語版](results/c2-reuse.jpg) | ![不正解でヒント](results/c3-wrong.jpg) |
| c2 で呼び出した英語版の開始画面（数学版と同じ作り） | 1 問目を間違えたところ |
| ![正解でロック解除](results/c3-right.jpg) | |
| 正解すると 1 つ目のロックが外れる | |

- **作り置きを呼び出すと、7 分の 1 の時間になった。** c2 は `canvas_scenes` → `canvas_load`（英語の 5 問を `values` で渡す）だけで、出力は 1,415 トークン。ゼロから作った c1 は 276 秒・出力 11,577 トークン
- **Sol は使い回すつもりの画面を、状態から描く作りにした。** 題名・教科・問題（問い・選択肢・答え・ヒント・解説）を状態に置き、6,278 文字のスクリプトがそこから描く。`params` は `gameTitle`・`subject`・`questions`。保存したあと、理科の 2 問で試しに呼び出して確かめ、数学に戻した
- c2 では、一度呼び出して `canvas_view` で見たあと、問題の文を短く直してもう一度呼び出した
- 呼び出し（`canvas_load`）は 15〜36 ms。保存したファイルは 22,238 バイト（要素 35、スクリプト 1）。[`scenes/space-station-escape.json`](scenes/space-station-escape.json) に作り置きとして入れた
- 効果音・BGM は、モデルなしで鳴らし・替え・止めて、エラーが出ないことと BGM の状態（曲・音量）を見た。耳で聞いての確かめは、この記録の時点ではしていない

### 失敗した試行

- **呼び出した英語版で、押しても画面が変わらなかった。** Sol のスクリプトは、自分の `sg.set` の後に `sg.on("state")` の描画が走る前提で書かれていた。こちらの実装は、spirit（`canvas_state`）と動作（`set`）からの変更でしか状態のハンドラを呼んでいなかった。
  道具の説明もそこをはっきり書いていなかった。スクリプトの `sg.set` の後も、ハンドラが返ってから状態のハンドラを呼ぶように直した（1 回の流れで 3 回まで）。直した後、同じ `values` で呼び出し、不正解→ヒント、正解→ロック 1/5 まで画面と音が動いた。
  c1 の中で Sol が試した呼び出しは、spirit 側から `canvas_state` で状態を動かして確かめていたので、この不具合に当たらなかった

## Part 4: web 要素（WebView）

オーナーの問い: WebView の中の画像や素材を `asset://` で指定して差し込めるか、中の JS のイベントを外で受けて spirit に届けられるか、途中の状態を spirit が外から取れるか。Windows・Mac・Android・iOS に対応しているか。

### 作り

| | どうしたか |
| --- | --- |
| WebView | `webview_flutter` 4.14（公式。macOS・iOS は WKWebView、Android は Android WebView）。要素の型 `web` に `html`（または https の `url`） |
| `asset://` | アプリの中に、ループバックだけの小さな HTTP サーバーを立てる。ページはそこから配り、HTML の `asset://<名前>` を `http://127.0.0.1:<port>/asset/<名前>` に書き換える。ページが後から足す要素（`src`・`href`・`poster`・`style`・`<style>`・`fetch`・`new Audio`）は、先頭に差し込む小さな JS が書き換える。WebView の独自スキームの仕組みに頼らないので、WebView の種類を選ばない |
| JS → 外 | ページの `sg.emit(name, data, {wake})` が JavaScript channel（`SGHost`）でアプリに届き、`event="web"` のイベントとして spirit へ。`wake` で、すぐ起こすか次にまとめて渡すかをページが決める。`on`・スクリプトの `sg.on("web")` でも受けられる |
| 外から状態 | ページの `sg.setState(obj)` をアプリが持ち、`canvas_view` の `web` に入れる（JS を走らせずに読める）。加えて `canvas_web_eval(id, js)` でページの中の JS を走らせて値を受け取る。`canvas_view` はページの本文（`innerText` の先頭 800 文字）も返す |

### モデルなしの確認

1 つのページ（[`results/web-test-page.json`](results/web-test-page.json) を `/tool?name=canvas_put` に渡した）で:

- **`asset://` の差し込み:** `<img src="asset://…">` は 1254 px で読めた。CSS の `url(asset://…)` は `url("http://127.0.0.1:…/asset/…")` になった。押すたびに JS が `img.src = 'asset://…'` で足した画像も 1536 px で読めた
- **JS → 外:** ページのボタンを 2 回押すと、`sg.emit('pressed', {count}, {wake: false})` が 2 件、次に spirit へ渡す通知として積まれた
- **外から状態:** `canvas_web_eval` で `window.secret()` が「inner 2」を返した。`canvas_view` の `web` に `{"state": {"count": 2}, "text": "…押した回数: 2…"}` が入った
- **ページの中の音:** 最初は `new Audio('asset://…').play()` が `NotSupportedError` で失敗した。WebKit が利用者の操作なしの再生を止める設定を外しても同じだった。原因は配信の側で、WebKit は音声・動画を部分取得（HTTP の Range）で読む。サーバーが 206 で返すようにすると鳴った（`played ok`）

### gpt-6.2-sol に流した結果

w1「web ブロックで、20秒のもぐらたたきゲームを作って。手元の効果音とBGMを使って。途中で様子を見て応援してくれて、終わったら結果について話しかけてね」

| | 時間 (s) | 道具 | 入力 | うちキャッシュ | 出力 |
| --- | ---: | --- | ---: | ---: | ---: |
| 作る（新しい thread） | 308 | 22（うち `canvas_web_eval` 11） | 550,072 | 486,272 | 13,462 |
| 10 秒の時点でページが起こした | 4 | 0 | 29,960 | 29,568 | 117 |
| 終わってページが起こした | 2 | 0 | 30,208 | 29,056 | 45 |

![もぐらたたきの終わり。spirit の字幕は結果への声かけ](results/w1-finished.jpg)

- Sol は 20,130 文字の HTML を 1 つの `web` 要素に書き、`asset://sounds/…` で BGM と効果音を鳴らした。10 秒と 20 秒に `sg.emit(…, {wake: true})` を置き、`sg.setState` で得点などを外に出した
- **Sol は `canvas_web_eval` でページの中に試験用の仕組みを差し込み、10 秒の応援と 20 秒の終わりまで自分で通しの試験をした。** そのうえで、ゲームの秒数を状態に出して `mole-garden` として保存した（[`scenes/mole-garden.json`](scenes/mole-garden.json)）
- 遊んだとき: スタートと、もぐらを叩く操作は、こちらが `canvas_web_eval` でページのボタンを押した（窓が後ろにあるとき、コンピューター操作のクリックが WebView の中に届かなかった）。10 秒の時点で spirit が起きて 4 秒後に「折り返しで16匹、ここまで全部命中！ あと10秒、その調子！」、終わりで 2 秒後に「20秒で32匹！ 出てきた33匹のうち、逃したのはたった1匹。…最後までいいペースだったね！」と言った（32 匹は JS で叩いた数）

### 分かった制約

- **spirit に見せる撮影（`RepaintBoundary`）に WebView は写らない。** プラットフォームのビューなので。代わりに `canvas_view` は本文と `sg.setState` の状態を返す（Part 6〜8 で、どの OS でも WebView の絵を重ねて撮るようにした）。Sol は `getBoundingClientRect` などを `canvas_web_eval` で読んで配置を確かめていた
- macOS の WebView は透明な背景に対応していない（`setBackgroundColor` が `UnimplementedError: opaque`）。ページが自分の背景を塗る
- **WebView は、キャンバスのほかの要素より常に上に出る。** 縮める枠の外に置いているため（下の不具合の直し）。`opacity`・`scale`・`rotation` も WebView には効かない（位置と大きさのアニメは効く）

### 操作の速さ: もぐらと「音あり」が遅い

オーナーが試すと、もぐらを叩いたときと「音あり」を押したときの反応が、「もう一回」より遅く感じた。Sol が書いたページの作りが原因だった。

- もぐらは `click` で受けていた。`click` は離したときに起きるので、押してから離すまでの分だけ遅れる。「もう一回」は普通のボタンなので、離して反応しても自然に感じる
- 効果音を `<audio>` で鳴らし、1 つの要素の `src` をクリック音とファンファーレで差し替えて使い回していた。差し替えるたびに読み直しになり、鳴り始めるまで 56〜171 ms（3 回）。差し替えのないもぐらの音は、再生の開始の通知までは 0〜1 ms（出力までの遅れはページの中からは測れない）
- 同じページで Web Audio を試すと、出力の遅れ（`outputLatency`）は 16 ms

作り置き（`scenes/mole-garden.json`。オーナーの試用中に spirit が手直しした版）を、もぐらは `pointerdown` で叩く、効果音は先に展開した Web Audio で鳴らす、に直した。
直した後、3 つの効果音が展開され（pop 80 ms・click 30 ms・fanfare 720 ms の長さ）、スタート・叩く・「音あり」の効果音が Web Audio、BGM だけが `<audio>` で鳴り、`pointerdown` で得点が 0 → 1 になった。
spirit への `web` の説明にも「すぐ反応させたいものは `pointerdown`、効果音は先に展開した Web Audio、`<audio>` は音楽に」を足した（足した後の Sol での確かめはしていない）。

ここまでの WebView の知見は、ほかの lab でも使えるよう [`docs/flutter-webview.md`](../../../../docs/flutter-webview.md) にまとめた。

### 失敗した試行: WebView の中のボタンが押せなかった

オーナーが試すと、Sol が作ったもぐらたたきの「もう一回」をクリックしても反応しなかった。
最初の版は、WebView もほかの要素と同じく 1280x800 の舞台に置き、舞台ごと `FittedBox` で窓に合わせて縮めていた。
見た目は縮んで描かれるが、WebView のネイティブのビューは縮める前の大きさのままで、クリックは縮める前の位置として届いていた。
窓の (400, 400) のクリックがページの (398, 323) に届いた（見た目どおりなら、およそ (663, 538)）。アクセシビリティの座標も見た目とずれていた。
Sol の自己試験や `canvas_web_eval` での操作は JS からボタンを押していたので、この不具合に当たらなかった。

直し方: WebView だけを舞台の外に出し、窓の上の実際の位置と大きさ（舞台の座標 × 縮みの割合）で置く。ページは同じ割合の CSS `zoom` で縮め、ページの中の CSS の画素は舞台の座標のままにする（ページの URL の `zoom` と `sg.setZoom`）。
直した後、右下 4 分の 1 に置いたページのボタンを見た目の位置でクリックすると、ボタンの上に届いて押された。もぐらたたきのスタートも、画面のクリックで始まった。アクセシビリティの座標も見た目と合った。

### 対応する OS

| OS | WebView | この lab での状態 |
| --- | --- | --- |
| macOS | `webview_flutter`（WKWebView） | 確かめた |
| iOS | 同じ（WKWebView） | 確かめた（[Part 7](#part-7-ios-と-android-で確かめる)） |
| Android | 同じ（Android WebView） | 確かめた。中の音は「タップしてから再生」を外す（[Part 7](#part-7-ios-と-android-で確かめる)） |
| Windows | `webview_flutter` は非対応。API 互換の `webview_all_windows`（WebView2）に差し替えた | 確かめた（[Part 8](#part-8-windows-で確かめる)） |

使っているのは、ページの読み込み・JavaScript channel・JS を走らせて結果を受け取る、の 3 つだけ。`asset://` は WebView の独自スキームではなくループバックのサーバーで解くので、Windows も WebView の差し替えだけで済んだ。

## Part 5: 画面の大きさに合わせる

ここまでのキャンバスは 1280x800 の固定で、窓に合わせて縮めていた。スマートフォンの縦の画面ではとても小さくなるので、他の OS で確かめる前に、端末の大きさに合わせる形にした。

### 作り

| | すること |
| --- | --- |
| キャンバスの大きさ | 端末で実際に使える大きさ（論理ピクセル）。毎回のメッセージの `<ui canvas="430x758" orientation="portrait">` と `canvas_view` で spirit に渡す |
| 位置と大きさ | `x`・`y`・`w`・`h` は px のほか `"N%"`（x と w は幅、y と h は高さに対して）。`anchor`（`center`・`bottom-right` など 9 か所）で、x, y をどこから測るかを決める（キャンバスと要素の同じ点を合わせる） |
| 決まった大きさで作る画面 | `canvas_clear` の `design: {width, height}` で、その大きさで描いて窓に合わせて縮める（今までの形）。保存した画面にも `design` が入る。`design` を持たない古い作り置き（脱出ゲーム・もぐらたたき）は 1280x800 として呼び出す |
| 大きさが変わったら | スクリプトは `sg.width`・`sg.height` がすぐ変わり、`sg.on("resize", "canvas", fn)` が呼ばれる。spirit には、大きさが 0.7 秒落ち着いてから、向きが変わったか面積が 4 分の 1 以上変わったら起こし（`<canvas_event event="resize">`）、それより小さければ次のメッセージにまとめて渡す |
| アニメ | `%` や `anchor` で置いた要素は、アニメが終わると、置き方の位置に戻る（数字だけで置いた要素は、今までどおり最後の位置に留まる） |
| 撮影 | spirit に見せる画像は長い辺 960 px まで（小さい画面はそのまま） |
| WebView | 縮めないときは CSS の `zoom` も 1。ページが自分の CSS で幅に合わせる |

指示には「キャンバスは利用者の画面（広い窓のことも、縦に持ったスマートフォンのこともある）。`<ui>` の大きさで組み、`%` と `anchor` で大きさが変わっても崩れないように。向きが変わったら起こされるので、合わなくなったところを直す」を足した。

### 確かめたこと

- モデルなし: 見出し（`anchor: top`、幅 90%）・中央のカード（`center`、80%×40%）・右下の OK ボタン（`bottom-right`、-16, -16）を置き、窓を 430×900 と 1200×800 に変えた。キャンバスは 430x758（縦）と 1200x658（横）になり、3 つとも置き方どおりに追従した
- 単体テスト: `%` と `anchor` の位置、大きさの変化の通知、`design` の縮み、置き方に戻るアニメ
- 起動直後の最初の配置まで「大きさが変わった」と数えて spirit を起こしていたので、最初の 1 回は数えないように直した
- Sol: 窓の向きを変えると spirit が起き、`canvas_view` で見て「横向きの画面で、見出し・カード・OKボタンが重ならずに表示されているよ」と返した（8 秒）
- Sol: 縦の窓（430x766）で「今日の予定を確認できる画面を作って…終わったらチェックできるようにして」と頼むと、画面全体（`100%`×`100%`）の web 要素 1 つを CSS で組み、予定を状態に出して `today-planner` として保存した（99 秒）。アプリを起動し直した別の会話で同じ文を送ると、それを呼び出して 23 秒で出した

| | |
| --- | --- |
| ![縦の窓](results/size-portrait.jpg) | ![横の窓](results/size-landscape.jpg) |
| 430x758 | 1200x658（同じ要素のまま） |

### 確かめられなかったこと

- 縦の窓で作った予定の画面の見た目は、こちらでは撮れなかった。後ろにある窓の WebView は描画が止まり、窓の撮影では黒く写った（アプリの中の撮影には WebView は写らない）。中身は `canvas_view` の本文で確かめた
- その後、窓を横に変える操作（System Events）が窓を取れずに失敗し、横向きにしたときに spirit が予定の画面をどう直すかは見ていない

## Part 6: WebView も spirit に見せる撮影に入れる

Flutter の撮影（`RepaintBoundary.toImage`）にはプラットフォームのビューが写らないので、spirit には WebView の本文と状態だけを渡していた。
各ページの絵を WebView 自身に撮らせ、舞台の撮影の同じ場所に重ねて 1 枚にした。ここでは macOS の作りを書く（iOS・Android は [Part 7](#part-7-ios-と-android-で確かめる)、Windows は [Part 8](#part-8-windows-で確かめる)）。

- `webview_flutter_wkwebview` の公開の口で、ページの裏の WKWebView を取り出す（Dart の `WebKitWebViewController.webViewIdentifier` と、Swift の `FWFWebViewFlutterWKWebViewExternalAPI.webView(forIdentifier:withPluginRegistry:)`）
- アプリの Swift（`macos/Runner/MainFlutterWindow.swift`）に MethodChannel `spirit_canvas/webview` を足し、`WKWebView.takeSnapshot` の PNG を返す
- Dart で、舞台の画像の上に、各 web 要素の位置（キャンバスの座標 × 撮影の倍率）へページの画像を描いて 1 枚にする。撮れなかったページは、理由を `canvas_view` の文に添える

| | | |
| --- | --- | --- |
| ![予定の画面](results/shot-planner.jpg) | ![もぐらたたき](results/shot-mole.jpg) | ![窓をしまったまま](results/shot-minimized.jpg) |
| 全面の WebView（525x777） | 固定の大きさ（1280x800）を縮めた WebView | 窓をしまったまま、ページの中で 1 件目にチェックを入れて撮った |

- **窓が後ろにあっても、しまってあっても撮れた。** しまった窓で、ページの中の 1 件目にチェックを入れると、その後の状態（1/3、33%）が 0.6 秒で撮れた。窓の撮影（OS の機能）では、後ろの窓の WebView は黒く写ったが、`takeSnapshot` はページを描き直して撮る
- **窓をしまうと、Flutter はフレームを描かない。** 呼び出しと撮影の中で「次のフレームを待つ」処理が終わらず、道具が返らなくなった。待ちを 500 ms までにした。しまったまま新しく置いた要素は、窓を戻すまで作られない（WebView も作られないので撮れない。その理由を返す）。舞台の画像は、描かれていない変更があると撮れないことがある（理由を返す）
- **固定の大きさの画面を縦長の窓で見ると、WebView の中の CSS の `@media` は窓の幅で効く。** もぐらたたきは 1280x800 で作られているが、525 px の窓では縮めた WebView の幅が 525 px になり、ページの狭い画面向けの組み方に変わった。`zoom` ではページから見える幅は変わらない
- spirit の操作（作り置きの呼び出しや `design` の指定）で大きさが変わったときは、spirit を起こさないようにした（起動直後に、作り置きを呼び出しただけで「大きさが変わった」と起こしていた）

iOS は同じ `takeSnapshot`、Android は `WebViewFlutterAndroidExternalApi` で取り出した WebView の `draw`、Windows は WebView2 の `takeScreenshot` で撮る（それぞれ Part 7・Part 8）。

## Part 7: iOS と Android で確かめる

スマートフォンでは Codex を起動できないので、spirit はつながない。画面の側（描画・VRM・動画・音・スクリプト・WebView・撮影・画面の大きさ・作り置きの呼び出し）を、
制御のポートから道具を直に呼んで確かめた（`check_device.py`。結果は `results/device-ios.json`・`results/device-android.json`）。

- iOS: iPhone 18 Pro Max の Simulator（iOS 27.2）。`mise run run-ios`（`flutter run`。Simulator は Mac のファイルをそのまま読む）
- Android: Pixel 6（実機、ワイヤレスデバッグ。表示密度は 460 に上書きされていた）。`mise run run-android`（素材をアプリの内側の保存先へ `run-as` で写し、ポートを `adb forward`）

| 確かめたこと | iOS | Android |
| --- | --- | --- |
| 見本（VRM・写真・動画・SVG・選択肢・入力欄・音声）、1280x800 を縮めて | 描けた | 描けた |
| キャンバスの大きさ・`%`・`anchor` | 440x734（縦）で置き方どおり | 376x640（縦）で置き方どおり |
| スクリプト（JS）・状態と `{{}}`・タイムライン・`on`・効果音・BGM | 動いた（JavaScriptCore） | 動いた（QuickJS） |
| WebView: `asset://`（HTML・CSS・後から足した画像）、イベント、状態、`canvas_web_eval` | 動いた | 動いた |
| WebView の中の音（`new Audio('asset://…')`） | 鳴った | 鳴った（Android の「タップしてから再生」を外して） |
| WebView の撮影を spirit に見せる画像へ重ねる | 重なった（`takeSnapshot`。Swift は AppDelegate） | 重なった（`WebView.draw` で Bitmap に。Kotlin は MainActivity）。アプリが裏にある間は古い絵になる |
| 作り置きの呼び出し（脱出ゲーム・もぐらたたき・予定） | 2〜19 ms | 6〜73 ms |
| 画面の実際のタップが WebView に届く | 予定の 2 件目にチェック、もぐらたたきのスタート | 同じ（`adb shell input tap`） |

| | | |
| --- | --- | --- |
| ![iOS の予定](results/ios-planner.jpg) | ![Android の予定](results/android-planner.jpg) | ![Android のもぐらたたき](results/android-mole.jpg) |
| iOS Simulator | Pixel 6 | Pixel 6。1280x800 で作った画面は縦の画面では小さい |

### 踏んだこと

- **Android の WebView から返る値は、もう一段 JSON の引用符で包まれる。** ページの値を `JSON.stringify` して返すと、WKWebView はその文字列のまま、Android はさらに引用符付きで返した。文字列の包みを 2 回まで外すようにした
- **iOS の WebKit では、JS の `label.click()` で中のチェックボックスが切り替わらなかった**（macOS と Android では切り替わった）。`input.click()` と、画面の実際のタップでは切り替わった。検証のスクリプトの書き方の問題で、アプリの不具合ではない
- **Android では、`adb` が先に作った `/sdcard/Android/data/<pkg>` は、アプリのものにならない。** アプリから読めず（配信が 404）、書けなかった（`Permission denied`）。アプリの内側の保存先（`/data/user/0/<pkg>/files`）へ、`run-as` で tar を流し込んで写すようにした
- **Android のビルド:** `flutter_js` 0.8.7 は Kotlin を JVM 1.8、Java を 11 で作り、Kotlin の Gradle プラグインが食い違いを拒んだ。`gradle.properties` の `kotlin.jvm.target.validation.mode=warning` で警告にとどめた。
  また、作り直しのビルドで、Gradle 9 が「`compileFlutterBuildDebug` が `mergeDebugNativeDebugMetadata`・`mergeDebugAssets` の出力を依存なしに読む」と止めた（クリーンなビルドは通る）。原因は分かっていない。`run-android` は毎回 `build/app` を消してから作る
- iOS は `NSAllowsLocalNetworking`、Android は `INTERNET` と `usesCleartextTraffic` がないと、WebView がループバックの HTTP（`asset://` の配信）を読めない
- **Android の WebView の撮影は、アプリが裏にある間は古い。** `WebViewFlutterAndroidExternalApi.getWebView` で取り出した WebView を `draw(Canvas(bitmap))` で描くと、前面では今のページが写った。
  アプリを裏に回してからページの中で 3 件目にチェックを入れて撮ると、裏に回す前の絵（2/3）が写り、前面に戻すと 3/3 が写った。`draw` は最後に描いたものを写すため（macOS・iOS の `takeSnapshot` はページを描き直すので、しまった窓でも今の絵）。
  アプリが裏にある間の `canvas_view` には「絵が古いかもしれない。状態と本文を読んで」と添えるようにした

| | | |
| --- | --- | --- |
| ![Android の撮影](results/android-web-picture.jpg) | ![裏にある間](results/android-background-stale.jpg) | ![前面に戻して](results/android-foreground-again.jpg) |
| 試験のページ（`asset://` の画像 3 枚） | 裏に回して 3 件目にチェックした後の撮影（2/3 のまま） | 前面に戻した後（3/3） |

- スマートフォンでは spirit がいない（`no spirit`）。製品では、別のマシンの spirit から端末のキャンバスを動かす形になる（この lab の範囲外）

### iPad の実機

iPad Air（第 4 世代、Wi-Fi でつながった実機）で、release の版に入れた自己試験（`lib/self_test.dart`。`check_device.py` と同じ手順をアプリが自分で流し、
結果と画像を自分の Documents に書く）を `tools/ios/device-selftest.sh` で動かした。素材は `devicectl device copy to` でアプリの Documents へ写し、
設定のパスは `@app/…`（アプリのフォルダからのパス）で渡した。Wi-Fi の実機には Mac から端末のポートへつなげないため、制御のポートは使っていない。

| 確かめたこと | iPad Air 4（実機） |
| --- | --- |
| 見本（VRM の MToon・写真・動画・SVG・選択肢・入力欄・音声） | 実機の GPU で描けた（Simulator と見た目が同じ） |
| 大きさ・`%`・`anchor` | 820x997（縦）で置き方どおり |
| スクリプト・状態・タイムライン・`on`・効果音・BGM | 動いた（スクリプトの時計は地方時） |
| WebView: `asset://`・イベント・状態・中の音・撮影 | 動いた（`played ok`、撮影も重なった） |
| 作り置きの呼び出し | 4 ms〜 |

| | | |
| --- | --- | --- |
| ![iPad の見本](results/ipad-1-demo.jpg) | ![iPad の動き](results/ipad-3-behaviors.jpg) | ![iPad の画面](results/ipad-screen.jpg) |
| 自己試験の撮影（見本） | 時計・回数・スライド | 実機の画面（`devicectl` の撮影） |

- **画面の実際のタップも WebView に届いた。** Wi-Fi の実機は Appium から見えない（`Unknown device or simulator UDID`）ので、WebDriverAgent を `xcodebuild` で直接起動し（オーナーが iPad で UI Automation を承認）、
  端末の 8100 番の `/wda/tap` で予定の 2 件目と 3 件目を押した。1/3 から 3/3 になった

| | |
| --- | --- |
| ![タップの前](results/ipad-tap-before.jpg) | ![タップの後](results/ipad-tap-after.jpg) |
| 自己試験の後（1/3） | `/wda/tap` を 2 回（3/3） |
- 自己試験の `behaviors` の `state` に、後の段の状態が入っていた（状態の表そのものを結果に入れていた）。写しを入れるように直した

## Part 8: Windows で確かめる

Windows 11 の開発機（Core i9-12900K・RTX 3080 Ti、Flutter 3.47.2）で、`tools/windows/` の手順で動かした（`send.sh` でソースと素材を送り、
`build.cmd`・`run.cmd` を対話のスケジュールタスクで走らせ、制御のポートは ssh のトンネルで Mac へ）。Windows では Codex が動くので、spirit 込みでも確かめた。

### Windows のための変更

- **WebView:** `webview_flutter` は Windows に対応していない。Windows だけ `webview_all_windows` 1.5.2（WebView2）を使う。両方を `WebPage`（`lib/canvas/web_page.dart`）の裏に隠した。
  WebView2 の版は Flutter のテクスチャとして描かれ（プラットフォームのビューではない）、撮影の口（`takeScreenshot`）を自分で持つ
- **動画:** `video_player` は Windows の実装を持たない（`UnimplementedError: init() has not been implemented`）。`video_player_win` 3.3.2 を足すと再生された
- **スクリプトの時刻:** Windows のスクリプトの JS（QuickJS）は時間帯を知らず、`new Date().getHours()` が UTC になった（15 時が 6 時）。アプリが時差（分）を渡し、
  JS の `Date` の地方時の読み出しを時差で直すようにした（書き込みの側と `toString` は直していない）。WebView の中の JS は時間帯を知っていた
- Codex の場所: `%LOCALAPPDATA%\OpenAI\Codex\bin\<id>\codex.exe`（Codex のアプリが入れたもの、0.167.0-alpha.3.2）を探すようにした。ホームは `USERPROFILE`
- Windows の runner で Flutter GPU を有効に（VRM）、`/utf-8` を足した

### 結果

| 確かめたこと | Windows |
| --- | --- |
| 見本（VRM・写真・動画・SVG・選択肢・入力欄・音声） | 描けた（動画は `video_player_win` を足してから） |
| 大きさ・`%`・`anchor` | 1266x580（横）で置き方どおり |
| スクリプト・状態・タイムライン・`on`・効果音・BGM | 動いた（時刻は直した後に地方時） |
| WebView: `asset://`・イベント・状態・`canvas_web_eval`・ページの中の音 | 動いた（`played ok`） |
| WebView の撮影を重ねる | 重なった（WebView2 の `takeScreenshot`） |
| 作り置きの呼び出し | 11〜17 ms |
| spirit（gpt-6.2-sol）「今の時刻と、今日やることを書き込めるメモの画面を作って」 | 64 秒、道具 6 回（`canvas_web_eval` で書き込みの保存を確かめ、`daily-clock-memo` として保存）、出力 2,542 トークン |

| | | |
| --- | --- | --- |
| ![Windows の見本](results/windows-1-demo.jpg) | ![Windows の WebView の撮影](results/windows-4-web.jpg) | ![Windows で spirit が作った画面](results/windows-win-spirit.jpg) |
| VRM と動画も描けた | WebView2 の撮影 | 時計とメモ（web 要素 1 つ） |

- **窓が前面でないとき・最小化のときの撮影**（`tools/windows/window.ps1` を対話のタスクで走らせて窓を最小化・復元し、その間にページの中でチェックを入れて撮った）:

| 窓 | WebView2 の撮影 | spirit に見せる画像 |
| --- | --- | --- |
| 前面でない（ほかのアプリが前） | 撮れた（0.3 秒、今の 1/3） | 今の絵 |
| 最小化 | 返らない（3 秒で打ち切り） | 前に撮れた絵（1/3。今は 2/3）を描き、「最小化のため撮れず、15:13:09 の絵で古いかもしれない」と添える |
| 復元した後 | 撮れた（今の 3/3） | 今の絵 |

  最初の版は最小化のとき WebView の部分が空になったので、最後に撮れた絵とその時刻を残し、撮れないときはそれを描いて古いことを伝えるようにした（macOS・iOS・Android でも同じ）。
  ページの状態と本文は、最小化の間も `canvas_view` で読めた。復元（`ShowWindow` の 9）は窓を前面に出した

| | | |
| --- | --- | --- |
| ![前面でない](results/windows-window-A-as-is.jpg) | ![最小化](results/windows-window-B-minimized.jpg) | ![復元](results/windows-window-C-restored.jpg) |
| 前面でない: 1/3 | 最小化: 古い絵（1/3、今は 2/3） | 復元: 3/3 |

- **画面の実際のクリックが WebView に届くことは、オーナーが Windows の機で手で触って確かめた**（2026-11-26、「OK だった」）
- 最初の `build.cmd` は、置き場所の解釈を 1 段まちがえて `tools\` で `flutter` を走らせて失敗した（直した）

## Part 9: WebView のスライドの上に体を重ねて、声で解説する

WebView でスライドを作り、その上に spirit の体（VRM）を VTuber のように重ねて、声で解説させられるかを確かめた。

### 作り

- **前面の層（`layer: "front"`）:** WebView は Flutter の要素より常に手前に出る（Part 4）。そこで WebView のさらに上にもう 1 枚、舞台と同じ大きさの層を置き、
  `layer: "front"` の要素だけをそこに描く。前面の要素は、枠全体（透明なところも）でクリックを受け止め、下のページへは通さない（隠れているものは押せない）。
  `tappable` を付ければ、体へのタッチが spirit への出来事になる。spirit に見せる撮影は、舞台 → WebView の絵 → 前面の層の順に重ねる
- **読み上げ（`canvas_speak`、アクション `speak`・`stop_speaking`、スクリプトの `sg.speak`・`sg.stopSpeaking`）:** OS の声を [tts_pcm](https://pub.dev/packages/tts_pcm) 0.2.0 で PCM にし、
  WAV にして audioplayers で鳴らす。並べた順に 1 文ずつ話し、話し終わると `spoken` の出来事（id 付き）が来る。spirit へは起こさずに後で伝える（`later`）
- **声に合わせた口:** PCM の 40 ms ごとの大きさ（RMS、大きいほうから 5% の値を 1 にそろえる）を、鳴らし始めの時刻から読んで VRM の `aa` に入れる。
  `caption` を渡すと、その文字の要素に話している文を出す
- **スクリプトからページを動かす（アクション `web`、`sg.web(id, js)`）:** 「話し終わったら次のスライドへ」をモデルなしで回すために足した。結果は返らない
- **細い枠でも体が収まる:** VRM は枠の高さに合わせて映していたので、縦長の画面で細い枠にすると肩から先が切れた。
  枠の縦横比が足りない（胸から上で 0.9、全身で 0.55 より細い）ときは、その分カメラを引く
- **同じ id でページを置き直したら読み込み直す:** `canvas_clear` の直後に同じ id・同じ HTML の web 要素を置くと、前のページ（3 枚目まで進んだ状態）が残っていた。
  置き直した要素は新しいページとして読み込む

### 確かめたこと

モデルなしの確認は `present_check.py`（3 枚のスライドの web 要素、右下に前面の VRM、下に前面の字幕を置き、スクリプトが 1 文ずつ `sg.speak` して、
3 枚目まで `sg.web` で送る）。

| | macOS | iOS（Simulator） | Android（Pixel 6） | Windows |
| --- | --- | --- | --- | --- |
| 3 枚を読み上げて送り切る（5 文） | 28.3 秒 | 24.4 秒 | 25.7 秒 | 28.8 秒 |
| 実際の画面で WebView の上に体と字幕が出る | 出た | 出た（端末の画面を撮った） | 出た（`screencap`） | 出た（デスクトップを撮った） |
| 体・字幕の上のクリック | 届かない（オーナーが触った） | 未確認 | 届かない（`adb shell input tap`。体の外のタップはページに届く） | 未確認 |

- 口は声に合わせて開いた（話している間に続けて撮った 5 枚のうち、声の大きいところで開いている）
- 撮影（spirit に見せる画像）にも前面の層が重なった
- 最初は前面の要素を `IgnorePointer` にしてクリックを下のページへ通そうとした。Android では通ったが、macOS ではオーナーが体の下の「次へ」を何度押しても届かなかった。
  macOS では、Flutter が WebView の上に描いた部分のクリックを OS が Flutter へ渡し、Flutter はそれを WebView へ渡さない。JS で作り物のクリックを送り直す手もあるが、
  座標の変換と、作り物のクリックで動かないページの問題がある。オーナーと相談し、「隠れているものは押せない」にどの OS も揃え、体へのタッチは spirit への出来事に使う形にした
  （背景をページにして、その上で spirit が歩く・寝る・仕事をする場面で、触ると反応するのに使える）

| | | |
| --- | --- | --- |
| ![macOS の撮影](results/present-macos.jpg) | ![iOS の画面](results/present-ios.jpg) | ![Android の画面](results/present-android.jpg) |
| macOS: 撮影に前面の層が重なる | iOS: 細い枠でも体が収まる | Android: 重なった実際の画面 |
| ![Windows の画面](results/present-windows.jpg) | ![口](results/present-mouth.jpg) | |
| Windows: WebView2 の上に重なる | 話している間の口（右 2 枚で開く） | |

### gpt-6.2-sol に流した結果

「キャンバスで、Spirits Garden を紹介するスライドを 3 枚作って、あなたの体をスライドの上に出して、声で解説して。1 枚ずつ読み終わったら次へ進めて。」（macOS）

- 195 秒、道具 14 回、出力 6,026 トークン。スライドは web 要素 1 つ（字幕もページの中）、体は `layer: "front"` の VRM、スクリプトが文ごとに `sg.speak` し、
  `spoken` で次の文・次のスライドへ進めた。最後に「もう一度聞く」を出し、`spirits-garden-intro` として保存した（[results/present-sol-scene.json](results/present-sol-scene.json)）
- spirit は最後まで読み上げを見届けてから返事をした（スクリプトを 1 回書き直した）
- 後で窓を広げたとき、resize の通知で起き、字幕を体と重ならない左下へ動かした

![Sol が作ったスライド](results/present-sol.jpg)

### 分かった制約

- 前面の要素の枠は四角い。体のまわりの透明なところもページを塞ぐので、枠は体に合わせて小さくし、ページのボタンの上に置かない（spirit への指示にも書いた）
- 声は OS のもの。tts_pcm の lab の計測では、Apple の Kyoko は全部できてから届く（0.75〜1 秒）ので、話し始めに間が空きうる（ここでは測っていない）。spirit の本番の声（クローン TTS）にするなら、PCM を受けて同じ形で口を動かせる
- 口は `aa` だけ（母音の形は見ていない）

## Part 10: 部屋の背景の上で spirit がうろちょろし、触ると反応する

オーナーの想定する使い方（ページで背景を作り、その上で spirit が歩いたり、寝ていたり、仕事をしていたりして、触ると反応する）を、作り置き `scenes/spirit-room.json` にした
（`make_room_scene.py` が書く。`canvas_load` で `spirit-room`）。モデルは使わず、スクリプトだけで動く。

- **背景:** web 要素 1 つの部屋（窓・ベッド・植木・机とノート PC・本棚・時計）。時計は端末の時刻で、18 時から 6 時は窓の外が夜になる
- **体:** 前面の層の VRM（全身、`tappable`）。スクリプトが、歩き回る・机の横で仕事・ベッドのそばでうたた寝（Zzz）・考えごと、を 2〜18 秒ずつ乱数で選ぶ
- **触ると:** 寝ていれば驚いて起き（「むにゃ…あ、おはよう。」）、頭なら照れてうなずき、仕事中なら手を止め、6 秒に 4 回つつくと怒る。ほかは手を振る。声で話し、吹き出しを出す。
  寝ていたのを起こした・何度もつついたことは、spirit へ後で伝える（起こさない）
- **VRM に足したもの:** ポーズ `walk`（脚と腕を振る）・`sleep`（頭を垂れ、目を閉じる）・`work`（前腕を前へ、手を小刻みに）、体の向き `turn`（度。90 で右向き、なめらかに回る）。
  向きはアバターでなくカメラを反対へ回して作る（正面向きで決めた映し方を保つ）。目を閉じるには、ライブラリ（flutter_vrm）の自動まばたきを止める必要があった（毎フレーム `blink` を上書きする）
- **スクリプトに足したもの:** `sg.element(id).now`（動いている途中の今の位置）。触ったところで止めるのに使う

macOS で、仕事・うたた寝・触って起こすまでを撮った（触るのは `tap` の出来事を送った。実際のクリックはオーナーが触る）。

| | |
| --- | --- |
| ![歩く](results/room-walk.jpg) | ![仕事・うたた寝・起こす](results/room-work-sleep-woke.jpg) |
| 右へ歩く（横向き） | 机の横で仕事、ベッドのそばでうたた寝、触ると起きる |

- 寝るのは立ったまま（横になるポーズは作っていない）。歩きは手で書いた脚の振りで、足の滑りは合わせていない。歩く・寝るの .vrma があればそれに替えられる
- 体は前面の層なので、ベッドや机より常に手前に描かれる（奥行きは無い）

## Part 11: 3D の世界（flutter_scene）に文字・絵・形・体を置き、カメラを動かす

今のキャンバスの延長として、`world` という要素を 1 つ足した。2D のキャンバスの上では、写真や WebView と同じ 1 つの要素（`x / y / w / h`・`anchor`・`layer`）で、
その中に 3D の物を持つ。中の物も今までと同じキャンバスの要素で、`in: <world id>` で属する世界を書く。そのため `canvas_put`・`canvas_update`（`transition_ms`）・
`canvas_animate`・`on`・タイムライン・スクリプト・作り置きの保存が、そのまま 3D にも効く（`lib/canvas/world_view.dart`）。

- **座標:** メートル。x が右、y が上、z が奥。x と z は物の真ん中、y は物の底（y 0 で床に乗る）。`rx / ry / rz` は度（`ry` 90 で、こちらを向いている物が右を向く）、`scale`
- **形:** `box`・`sphere`・`cylinder`・`cone`・`plane`・`torus`・`capsule`（`w / h / d` がメートルの大きさ、`color`・`roughness`・`metallic`・`glow`・`opacity`）。
  単位の大きさの形を作り、大きさは拡大で付ける（大きさが変わっても作り直さない）
- **板:** 2D の要素（文字・画像・SVG・図形・ボタン・選択肢・入力欄）に `in` を付けると、flutter_scene の `WidgetComponent` で 3D の板になる（`w / h` が画素、`size_m` が高さのメートル、
  `face_camera` で常にこちらを向く）。板のボタンは、3D の中でクリックしてもそのまま `press` になった
- **体:** `vrm` に `in` を付けると、世界の中に立つ（ポーズ・表情・声の口は 2D と同じ処理を関数に切り出して共有）。体は机の後ろへも回れる
- **カメラ:** 世界の `cam_x / cam_y / cam_z`（位置）・`look_x / look_y / look_z`（見る点）・`fov`。数字なので、`canvas_update` の `transition_ms` でカメラが動く。
  `camera_mode` は `fixed`・`orbit`（見る点の周りを回る）・`follow`（物を追う）。`user_camera` でドラッグして見回せる
- **光・空:** 太陽（影あり）と既定の環境光。`sky` で背景の色（無ければ透明で、Web の上にも重ねられる）
- **触る:** `tappable` の物（または世界が `tappable` なら全部）を触ると、触った 3D の点付きの `tap` の出来事が来る。体は触った部位（`head`・`spine` など）も付く

### モデルなしの確認（macOS）

`world_check.py`: 床・壁・机・ランプ・植木・ボール・金の輪・壁の予定表（文字の板）・机のボタン（ボタンの板）・体・名札（`face_camera`）を 17 個の要素で置き、
カメラを机へ寄せ、体を歩かせ、回り込んだ。

![部屋・机へ寄る・歩く・回り込む](results/world-check.jpg)

- 実際のクリック: ボール → `tap`（点 `-1.17, 0.23, 0.44`）、机の上の板のボタン → `press`、体の頭 → `tap`（部位 `head`）、胸 → `spine`
- 踏んだこと:
  - **板の文字が左右反転した。** 板は手前から表が見えるが、貼られた絵は鏡に映った向きになる（ビューの座標が左手系のため）。板の中身を `Transform.flip` で反転して打ち消した
    （ボタンの押す位置も合っていた）。板を半回転させると、裏が描かれず消えた
  - **VRM は最初から手前（-z）を向いている**（2D の VRM の要素ではカメラを +z 側に置いていた）
  - **体に当たり判定が掛からなかった。** flutter_scene の `Scene.raycast` は、骨で動く形を T ポーズのまま判定する（既知。agent の `docs/guides/flutter-3d-vrm.md`）。
    体は flutter_vrm の `hitTest`（骨に沿うカプセル）で判定し、`raycast` からは骨入りの形を外した（`where: (n) => n.skin == null`）。触った部位も分かる
  - `Camera.screenPointToRay` の向きは単位ベクトルでないので、正規化してから両方の判定に渡した（既知）
  - ボールのタップは既定で spirit を起こした。窓の大きさが変わると spirit が起き、置き方を直した（予定表と名札が重ならないように動かす、など）

### gpt-6.2-sol に流した結果

「キャンバスに 3D の部屋を作って。今日の予定（10時 散歩、14時 本を読む、20時 おしゃべり）を壁に飾って、あなたの体も部屋に立たせて。最後にカメラをゆっくり予定に寄せて。」（macOS）

- 141 秒、道具 10 回、出力 5,873 トークン。1 回の `canvas_put` で 44 個（箱 23・文字の板 7・円柱 6・球 4・床 1・円錐 1・体 1・世界 1）を置き、窓（枠と桟）・植木（鉢と葉）・ラグ・
  机とランプ・額入りの予定表を作った。カメラは、全景を見せてから 6.8 秒かけて予定表へ寄るスクリプトにし、画面の縦横比で寄る距離を変えた。見出しや予定を差し替えられる
  作り置き `room-schedule` として保存した（[results/world-sol-scene.json](results/world-sol-scene.json)）
- 撮影を見て直す前に、1 回目の配置で破綻が無かった（物が浮く・めり込む・文字が切れる、は無かった）

![Sol が作った部屋と、予定表へ寄るカメラ](results/world-sol.jpg)

### 触って動かす・HUD を重ねる

作り置き `scenes/world-room.json`（`make_world_scene.py` が書く）: 上の部屋を触れるようにし、2D の要素を HUD として上に重ねた。モデルは使わない。

- 3D の物にも 2D と同じ `on` が効く。壁の予定の `on.tap` で、世界のカメラを `transition_ms` 付きで予定の前へ動かし、HUD の「戻る」を出し、案内の文字を変える
- HUD は `in` を付けない今までの文字とボタン（`world` より後ろに置くと上に重なる）。「戻る」の `on.press` でカメラを元の位置へ戻し、自分を隠す
- スクリプトで: 壁の絵（画像の板）を触ると次の絵へ、ランプか HUD の「明かり」で明かりと空の色を切り替え（夜になる）、HUD の「ひと回り」で 9 秒回り込んで戻る、
  体は触った部位で反応を変える（頭ならうなずく、ほかは手を振る。声で話す）。ボールは `on.tap` の `animate` で跳ねる

macOS の実際のクリックで、予定 → 寄る → 「戻る」で戻る、明かり、絵の差し替え（2 / 3）、ボールが跳ねる、頭（`head`）と胸、ひと回り → 元の固定のカメラ、をすべて確かめた。
`visible: false` の「戻る」は、隠れている間クリックを止めなかった（描かれないため）。

![予定に寄る・戻る・明かりを消す・ひと回り](results/world-touch.jpg)

### iOS・Android・Windows

`world_check.py` に、触れる部屋（`world-room`）を読み込んで予定を触る・戻る・ひと回りする段と、ひと回りの 6 秒のフレームの時間（制御のポートの `/frames`）を足し、4 つの OS で流した。
すべてデバッグビルド。

| | macOS（MacBook Pro M1 Max） | iOS Simulator（iPhone 18 Pro Max） | Android（Pixel 6） | Windows（Core i9-12900K・RTX 3080 Ti） |
| --- | --- | --- | --- | --- |
| 部屋・カメラの移動・歩く・回り込み・板の文字 | 描けた | 描けた | 描けた | 描けた |
| 実際のタップ: 予定 → 寄る → 「戻る」、体の頭（`head`）、ボール | 確かめた | 確かめた（Simulator のタップ） | 確かめた（`adb shell input tap`） | 未確認（出来事を送って確かめた） |
| ひと回りの間の fps | 119.9 | 59.6 | 55.2 | 120.7 |
| build の時間（平均 / 90%） | 4.7 / 4.9 ms | 6.6 / 8.0 ms | 11.7 / 20.8 ms | 5.4 / 6.0 ms |
| raster の時間（平均 / 90%） | 0.4 / 0.4 ms | 0.5 / 0.6 ms | 2.6 / 3.4 ms | 0.6 / 0.7 ms |

- 端末で直したこと:
  - **縦長の画面で左右が切れた。** `fov` は横長（16:10）の画面での縦の画角とし、細い画面では横の見える幅を保つまで画角を広げるようにした（VRM の細い枠と同じ考え）
  - **作り置きが 1280x800 の横長に固定されていた。** `design` の項目が無い作り置きは古い形式として 1280x800 で扱われる。自分で書く作り置き（`world-room`・`spirit-room`）に `"design": null` を入れて画面いっぱいにした
  - 狭い画面で HUD の「戻る」が「ひと回り」の下に隠れたので、上の段へ移し、案内の幅を `%` にし、ボタンを詰めた。「ひと回り」は半径が大きく壁の外へ出たので、部屋の中から回るようにした
- Android は 60 fps に届かない場面がある（build の 90% が 20.8 ms）。デバッグビルドの値で、リリースビルドでは測っていない

| | |
| --- | --- |
| ![iOS と Android の実際のタップ](results/world-phones.jpg) | ![Windows](results/world-windows.jpg) |
| iOS（左 3 枚: 部屋・予定に寄る・頭を触る）と Android（右 2 枚） | Windows: 部屋・歩く・予定に寄る・ひと回り |

### 分かった制約・まだ見ていないこと

- リリースビルドの速さ、iPhone・iPad の実機、Windows の実際のクリックは見ていない。Windows は新しいシェーダーの組の初回描画で止まる既知の問題があり、起動の時間は測っていない
- 板は毎フレーム撮り直している（`WidgetComponent` の既定）。この部屋（板 4 枚）では足りたが、板が多いときは見ていない
- WebView は世界の中に貼れない（画面に重ねるビューのため）。Web の上に透明な世界を重ねる、の組み合わせだけ
- 物どうしを基準にした置き方（「机の上」）は無い。Sol は座標だけで破綻なく組めたが、1 回だけ
- 世界は画面に 1 つが前提（世界ごとに 3D の描画を 1 つ持つ）

## Part 12: 3D の世界でどこまでリッチにできるか

オーナーの問い: 3D のキャンバスで、すごくリッチな表現はどこまでできるか。flutter_scene の本家（固定先 `0e263beb`）には、物理の空と太陽・点光源・ブルーム・霧・
光の筋・被写界深度・画面の反射・隅の陰・粒子・大量の配置・曲線の管まであった。これらを今までと同じ要素の延長で使えるようにし、作り置き 1 つにまとめた
（`scenes/spirit-isle.json`、`make_isle_scene.py` が書く。モデルなし）。

### 足したもの

- **世界の見た目（`world` の値。数字はすべて `transition_ms` で動く）:** `sky: "physical"`（太陽の高さ `sun_elevation`・向き `sun_azimuth` から空を描き、その光で照らす。
  影の向きも空の太陽に合う）、`bloom`、`fog`・`fog_color`、`exposure`、`warmth`、`saturation`、`vignette`、`god_rays`、`focus`（被写界深度）、
  `reflections`（画面の反射）、`ao`（隅の陰）。夕暮れから夜は、`canvas_update` 1 回で太陽を沈めるだけで空・光・霧が移る
- **新しい物（`in` で世界に入れる）:** `light`（点光源。`flicker` で炎のゆらぎ）、`particles`（`fireflies`・`snow`・`petals`・`embers`・`sparkles`・`rain`・`dust`・`magic`。
  `burst` と `trigger` で触ったときのはじけ）、`scatter`（1 つの形を最大 2 万個まとめて置く。草・花・小石・雲。`dome` で空一面の星）、`tube`（点を通るなめらかな管。輪・螺旋）
- 形の `glow` を強さ（1 で自分で光る、2〜6 で明るく、ブルームで光があふれる）にし、`intensity`・`glow`・`rate` も動かせる値にした
- spirit への道具の説明にも同じことを書いた（`lib/spirit_tools.dart`）。粒子のプリセット・配置・管は `lib/canvas/world_fx.dart`

### 浮島の精霊の庭

148 要素（うち `scatter` 13 個で 5,446 個の草・花・小石・雲・星）、点光源 9、粒子 7、管 3、VRM 1、板 2、HUD のボタン 6。

- 夕暮れ・夜・朝（HUD）: 太陽が 6 秒かけて動き、灯籠がともり（光と灯りの面が 4 秒で明るくなる）、星と月が出て、ホタルが池の上に飛ぶ。夜は精霊がうたた寝する
- 触ると: 結晶はきらめきがはじけて光が強まり、精霊が話す。灯籠は 1 つずつ点く・消える。池は触った点できらめく。精霊は触った部位で反応する
- 寄る: カメラが精霊の前へ動き、背景がぼける（`focus`）。ひと回り: 島の上から回り込んで戻る
- 結晶と光の螺旋と 2 本の金の輪は回り続け、まわりの小島は上下に漂う（`canvas_animate` の `repeat: -1`）

![夕暮れ・結晶・夜・寄る・ひと回り・朝](results/isle.jpg)

動きは [results/isle-film.mp4](results/isle-film.mp4)（夜になる 8 秒と、ひと回りの 12 秒。撮影を続けて並べたもので、1 秒に約 6 枚）。

| macOS（MacBook Pro M1 Max、デバッグビルド） | fps | build（平均 / 90%） | raster（平均） |
| --- | --- | --- | --- |
| 夕暮れ（読み込んで約 9 秒後） | 80.6 | 9.7 / 13.3 ms | 0.4 ms |
| 夜 | 113.3 | 7.6 / 11.5 ms | 0.4 ms |
| ひと回り | 98.4 | 9.0 / 12.0 ms | 0.4 ms |
| 朝 | 110.9 | 7.2 / 11.9 ms | 0.4 ms |

読み込みは 30〜130 ms。

### 踏んだこと

- **夕暮れの空が真っ黒だった。** 太陽をカメラの後ろ（向き 235 度）に置くと、見ている側の空は暗いまま。太陽を正面寄り（28 度）にすると、夕焼けの光が空と霧に出た
- **ブルームが強すぎて、朝が白く飛んだ。** 太陽で照らした面も明るさ 1 を超えるので、しきい値 1・強さ 0.55 では画面全体があふれた。強さ 0.08〜0.25、しきい値 1.6 にした。
  朝は霧（0.012）と太陽に向かう霧の光でも白くなったので、霧を 0.004 にした
- **夜なのに、霧が太陽の側で光っていた。** 太陽に向かう霧の光（`sunInScatter`）を、太陽の高さに合わせて弱め、沈んだら 0 にした
- **金の輪（`torus`）が太いドーナツになった。** 単位の輪を大きさで広げると、管の太さも一緒に太る。輪は `tube` で円を描くようにした
- **最初の数回の起動で、約 20 秒後に 5 fps へ落ち、そのまま戻らなかった。** 落ちた後は、空・効果・粒子・配置・光・板・体を外しても、別の簡単な部屋を読み込んでも 5 fps のままで、
  GPU は 40% ほど使われていた（Dart の CPU 時間は少なかった）。起動し直した 17 回（粒子と空・効果・体・板・配置・光の組み合わせ 8 回、作り置きから粒子を 1 つずつ外したもの 5 回、同じ作り置きそのもの 1 回、確認の流れ 3 回）では一度も起きず、
  数分たっても 116 fps のままだった。原因は分かっていない。Part 15 で、別の画面の位置に開いた窓がフレーム 0 になり、主画面へ動かすと戻ったので、窓の位置を疑っている（この時の窓の位置は確かめていない）
  追記（2026-12-04）: 原因は macOS の App Nap（前面に無い・見えていないアプリの描画とタイマーを間引く）だと見ている。MacBook Pro（M1 Max）、macOS 27.2.1 で、ビルド済みのアプリ（デバッグ）を窓を前面に出さずにシェルから起こし、作り置き `world-room` を `canvas_load` して、5 秒ごとに `/frames?reset=1` で数えた。そのまま起こした回は、5〜30 秒が 99〜121 fps、35 秒の区間から 70 秒まで 4.7〜4.9 fps（5 秒に 24〜25 フレーム）のままだった。引数 `-NSAppSleepDisabled YES` を付けて起こした回は、70 秒まで 119〜121 fps のままだった（各 1 回）。flutter_scene・粒子・窓の位置（外部の画面）のせいではなかったと見ている。Part 15 の「別の画面の位置に開いた窓がフレーム 0」は別の現象かもしれず、確かめていない

### gpt-6.2-sol に作らせた結果

「3D の世界で、思いきりリッチな場面を作って。テーマは「夜の海辺の灯台」。あなたの体もそこに立たせて。時間とともに移ろう演出と、触ると反応するところも入れて。できたら作り置きとして保存して。」（macOS）

- 12 分 5 秒、道具 51 回（`canvas_view` 10・`canvas_script` 9・`canvas_update` 6 など）、出力 28,697 トークン（うち推論 9,235）。入力は 406 万トークン（キャッシュ 390 万）
- 最初に作り置きの一覧を見て、浮島の庭（`spirit-isle`）を読み込んで中身を読み、使い方の手本にした。その後は空にしてから作り直した
- 物の多くを、自分が書いた JavaScript で計算して置いた（地形・灯台・建物・水面を分けた 4 本のスクリプト）。349 要素（管 123・球 73・箱 51・円柱 39・平面 31・点光源 9・配置 4・粒子 4 など）、配置で星 1,170・小石 215・草 455
- 赤白の灯台・番小屋・石段・柵・月と、海に映る月の道・浮標。灯台の光は、半透明の円錐 3 本を回し、先がレンズに留まるように 73 個のキーフレームを計算した（Part 12 の道具には「光の筋」が無いので、自分で組んだ）
- 時間: 132 秒で「月夜 → 潮霧の夜 → 夜明け前」が移ろい、HUD の「時を進める」で次へ。「浜辺に寄る」で精霊の前へ寄り、「全景に戻る」で戻る。画面の幅でボタンの幅と文言を変える
- 触ると: 灯台は光を二度送り、浮標は青い波紋とともに光り、精霊は話す。道の灯りも触れる
- 作り置き `moonlit-lighthouse` として保存し、読み込み直してから、光の筋がレンズに留まっているかをスクリプトで確かめて終えた（[results/lighthouse-sol-scene.json](results/lighthouse-sol-scene.json)）
- 読み込んで 4 秒後の 5 秒で 65.0 fps（build 平均 12.6 / 90% 15.4 ms）。浮島より物が多い（349 要素）
- 寄った画面で、左上に黒いくさびが入った（何が写っているかは調べていない）

![Sol が作った夜の海辺の灯台](results/lighthouse.jpg)

上から: 月夜・灯台を触る・浮標を触る・精霊を触る・潮霧の夜・夜明け前・浜辺に寄る。

### 分かった制約・まだ見ていないこと

- iOS・Android・Windows では、この作り置きを動かしていない（Part 11 の部屋は 4 つの OS で動いた。Android はそこでも 60 fps に届かない場面があった）
- 光の反射は画面に映っているものだけ（画面の反射）。鏡のような平面の反射は、flutter_scene では `.fmat` の材質が要るので使っていない
- 点光源は影を落とさない設定のまま。粒子は光を受けない（自分で光る色だけ）
- 落ちて戻らなかった原因が分からないので、長く動かす使い方では見張りが要る

## Part 13: Blender で作ったモデルを 3D の世界に置く

オーナーの問い: Blender で作ったモデルを置けるか。flutter_scene の `Node.fromGlbBytes` で、glTF の `.glb` を実行中に読み込めるので、要素 `model` を足した。

- **`model`（`in` で世界に入れる）:** `src` は素材の `.glb`（`canvas_media` の `model` に並ぶ）。位置・向き・`scale`・`on`・`tappable`・保存は、ほかの 3D の物と同じ。
  モデルの原点を x, y, z に置き、大きさはモデル自身のメートル × `scale`。`animation` でモデルの中のアニメーションを名前（複数、または `all`）で繰り返し再生し、`animation_speed` で速さを変える
- **モデル:** `make_windmill_model.py` を Blender 5.1.2 で `blender --background --python` として流し、石の塔・屋根・扉・光る窓・4 枚の羽・旗の風車を組み、
  羽が回る `spin` と旗が揺れる `flag` のアニメーションを付けて書き出した（48,676 バイト、18 メッシュ、材質 8。[results/windmill.glb](results/windmill.glb)）。
  Blender の MCP は使っていない（このマシンにはアドオンが無く、スクリプトなら作り直しも同じ手順で済む）
- `model_check.py`: 浮島の庭に風車を 1 つと、小島に小さな同じ風車を 2 つ置き、寄る・夜にする・速さを変える・旗だけにする

![Blender のプレビュー・島に置いた風車・回る羽（0.5 秒差）・夜](results/model.jpg)

上の段: Blender のレンダリングと、島に置いたところ。中の段: 0.5 秒あけた 2 枚（羽が回っている）。下の段: 夜（窓が光ってブルームであふれる）。

- 読み込みは 3 つで 1.5 秒以内（`canvas_put` から絵になるまで）。アニメーションは名前のまま読めた（`[flag, spin]`）
- Blender の正面（-Y）が、世界では手前（-z、見る側）を向いた。1 単位 = 1 m のまま、大きさも合った
- 材質は Principled BSDF の色・粗さ・金属感がそのまま移り、窓の発光（Emission の強さ 6、`KHR_materials_emissive_strength`）は夜にブルームで光った
- **実際のクリックで触れた。** 塔をクリックすると `on.tap` が走り、羽が 4 倍速になった（spirit は起こさない）。骨の無いモデルは、今の当たり判定のままで物の id が取れる
- 寄った画面の 4 秒で 61.1 fps（build 平均 13.0 / 90% 38.2 ms、macOS のデバッグ）。浮島だけのときより遅いが、何が効いているかは分けていない

まだ見ていないこと: 骨で動くモデル（キャラクター）の当たり判定（VRM と同じく、骨入りの形は今の判定から外している）、大きなモデルの読み込み時間、iOS・Android・Windows（画像を貼ったモデルは Part 14）。

## Part 14: 画像を貼ったモデルと、spirit にモデルで場面を作らせる

- **画像を貼ったモデル:** `make_textured_models.py`（Blender 5.1.2、`--background --python`）で、絵（labs の試験の画像）を掛けたイーゼルと、街の写真を巻いた地球儀（回る `spin`）を作った。
  材質は Image Texture を Base Color につないだだけで、画像は `.glb` の中に JPEG で入る（イーゼル 234 KB、地球儀 431 KB）。アプリでは、絵も写真もそのまま貼られて写った

![Blender のレンダリング（イーゼルと地球儀）](results/textured-models-blender.jpg)

- **spirit がモデルの大きさを知れるようにした:** `canvas_media` に `model_info` を足し、各モデルの大きさ（幅・高さ・奥行きのメートル）・底の高さ・アニメーションの名前・画像の有無を返す。
  アプリが `.glb` の中の記述（ノードの位置と各メッシュの範囲）から計算する
- **これで自分の作ったモデルの誤りが見つかった。** 風車の高さが 8.01 m と出た（作ったつもりは約 4.2 m）。Blender の `transform_apply(scale=True)` が位置までメッシュに焼き込み、
  親の下に入れた旗が 2 回持ち上がって、8 m の高さに浮いていた。位置と回転を焼かないように直し、4.25 m になった（[results/windmill.glb](results/windmill.glb) は直した版）

### gpt-6.2-sol に作らせた結果

「手元にある 3D モデル（canvas_media の model）を全部使って、3D の場面を作って。モデルの大きさや動きも生かして、あなたの体もそこに。触ると反応するところも入れて。できたら作り置きとして保存して。」（macOS）

- 7 分 57 秒、道具 41 回、出力 18,538 トークン（うち推論 6,291）。入力 263 万（キャッシュ 250 万）
- 海に浮かぶ小島「風待ち岬」に、風車・イーゼル・地球儀の 3 つと体を置いた（178 要素。球 106・円柱 60 で岩・草むら・花・雲）。地球儀は台の上に載せ、イーゼルは 1.12 倍にした
- 触ると: 風車は風が岬を渡り（光の粒が走る）、地球儀は光の輪がひと巡りし、イーゼルはカメラが絵の前へ寄って、もう一度で全景へ戻る。体は跳ねて「ここ、いい風が吹くね。」と話す。効果音と BGM のボタンも付けた
- 作り置き `windward-cape` に保存し、読み込み直して動きが続くかをスクリプトで確かめて終えた（[results/cape-sol-scene.json](results/cape-sol-scene.json)）
- 119.4 fps（build 平均 4.3 / 90% 6.4 ms、macOS のデバッグ）

![Sol が作った風待ち岬](results/cape.jpg)

上から: 全景・風車を触る・地球儀を触る・イーゼルを触る（絵の前へ寄る）・視点のボタン。右下は、画像を貼ったモデルを手で置いて確かめたもの。

まだ見ていないこと: 骨で動くモデル、大きな画像（`maxTextureSize` 2048 で縮める）の読み込み時間、他の OS。

## Part 15: 体が物を見る、体を 5 体並べる

オーナーの優先: 見る先を物にする、VRM を 5 体まで並べる。

- **`look_at`（3D の世界の体）:** `"viewer"`（既定。カメラ）、同じ世界の物の id（体ならその顔、形なら真ん中、板なら板の真ん中）、`[x, y, z]`、`"none"`。
  目は flutter_vrm の視線（`VrmLookAt.target`）、首と頭はポーズの上に足して回す（首 4 割・頭 6 割、横 70 度・上下 35 度まで、なめらかに追う。真後ろなら正面のまま）。
  首と頭が回るので、離れて見ても誰を見ているかが分かる。目は首と頭で回しきれなかった分を受け持つ
- **体を何体も:** `VRM_DIR`（`:` 区切りのフォルダ）の `.vrm` を、ファイル名で `src` に書ける。`canvas_media` の `vrm` にも並ぶ。
  公開の lab には VRM を入れず、手元のフォルダを `VRM_DIR=<folder> mise run run` で渡す（ここでは VRoid Studio のサンプル A〜D と Seed-san）
- `crowd_check.py`: 世界に 5 体を半円に並べ、全員がカメラ → 動くボール → 真ん中の 1 体（その 1 体は端の 1 体）を見る。続けて 2D のキャンバスに 5 体を並べる

![5 体が見る先](results/crowd.jpg)

左上から: 全員がカメラを見る・左上のボールを見る・左上から右下へ動くボール（途中 2 枚）・真ん中の 1 体を見る（真ん中は手を振る）・2D のキャンバスに 5 体。
動きは [results/crowd-look-film.mp4](results/crowd-look-film.mp4)（ボールが 4 秒で横切る間、約 7 枚/秒）。

| macOS（MacBook Pro M1 Max、デバッグビルド） | 読み込み | メモリ（phys_footprint） | fps | build（平均 / 90%） |
| --- | --- | --- | --- | --- |
| 何も無い | | 734 MB | | |
| 3D の世界に 5 体（カメラを見る） | 5.1 秒 | 2,140 MB | 92.7 | 8.2 / 10.8 ms |
| 同じ（全員がボールを追う） | | | 106.4 | 7.9 / 9.1 ms |
| 2D のキャンバスに 5 体（体ごとに 3D の描画を 1 つ） | 4.9 秒 | 2,157 MB | 56.6 | 15.9 / 16.7 ms |

- 5 体で約 1.4 GB（1 体約 280 MB。VRM のファイルは 15〜22 MB）。iPad Air 4 は 16 体で落ちた記録があり（Spirits Garden の箱庭の lab）、スマートフォンでの 5 体は別に確かめる
- 2D のキャンバスでは体ごとに 3D の描画を持つので、同じ 5 体でも 3D の世界の中より重い（56.6 fps）。並べるなら 3D の世界に入れるほうが軽い
- **窓を別の画面に置いたままだと、フレームが 0 になった。** アプリを起動し直すと窓が外部の画面の位置（`-412, -670`）に開き、`/frames` が 0 だった（画面の撮影はできる）。
  System Events で窓を主画面へ動かすと 108 fps になった。`crowd_check.py` は最初に窓を主画面へ動かす。Part 12 の「5 fps へ落ちて戻らない」も、窓の位置が関わっていた疑いがある（確かめていない）
  追記（2026-12-04）: Part 12 の落ち方は、窓の位置ではなく macOS の App Nap だと分かった（Part 12 の「踏んだこと」）。ここのフレーム 0 が同じ原因かは確かめていない

まだ見ていないこと: 2D のキャンバスの体の `look_at`（体ごとにカメラが別なので、画面の上の別の要素を見る形は作っていない）、スマートフォンでの 5 体、体どうしが目を合わせ続ける場面での見え方の評価、spirit に 5 体の場面を作らせること。

## Part 16: 体ごとに好きな VRMA を流す（2D・3D とも）

オーナーの依頼: VRMA を 3D でも再生する、2D でも 3D でも任意の VRMA を好きなだけ使えるようにする。

- **どの体も同じ形で:** 体の `animation` に VRMA の名前を書くと、2D のキャンバスでも 3D の世界でも、体ごとに別のモーションが流れる（`lib/canvas/vrma_driver.dart`）。
  `animation_speed`、`animation_loop`（false で 1 回流してからポーズへ戻る）、`"none"` でポーズへ。切り替えは 0.35 秒かけて、直前に見えていた姿勢からなめらかにつなぐ
- **毎フレーム、ポーズを当ててから、モーションが持つ骨だけを上書きする。** 脚の無いモーションならポーズの脚のまま、前のフレームの回転は残らない
- **好きなだけ:** `VRMA_DIR`（`:` 区切り）と素材のフォルダの `.vrma` を、拡張子を除いたファイル名で選べる（`canvas_media` の `vrma` に並ぶ）。同じファイルは 1 回だけ読み、使う体すべてで共有する
- **モーションを自分で書いた:** `make_vrma_motions.py`（ライブラリなし）が、T ポーズの骨格（`VRMC_vrm_animation`）と骨の回転・腰の位置のキーフレームから、
  dance・jump・run・clap・stretch・spin・sit（座面 0.45 m の椅子）・sway の 8 本を書く（各 5〜26 KB、[results/vrma/](results/vrma/)）。pixiv の VRMA Motion Pack などの配布物も、同じフォルダに置けば並ぶ
- `motion_check.py`: 5 体にそれぞれ別のモーション（ダンス・ジャンプ・走る・拍手・椅子に座る）→ 全員を別のモーションへ切り替え（1 体は回転を 1 回してから手を振るポーズへ戻る）→ 2D のキャンバスでも 5 体

![5 体のモーション](results/motion.jpg)

左上から: 5 体が別々のモーション（2 枚）・切り替えの途中（0.15 秒後）・切り替えた後・1 回きりの回転の後（手を振るポーズへ戻った）・2D のキャンバス。
動きは [results/motion-film.mp4](results/motion-film.mp4)（約 8 枚/秒）。

| macOS（MacBook Pro M1 Max、デバッグビルド） | 読み込み | fps | build（平均 / 90%） |
| --- | --- | --- | --- |
| 3D の世界に 5 体、それぞれ別のモーション | 5.3〜6.1 秒 | 83.5〜96.6 | 8.6〜9.8 / 9.6〜10.4 ms |
| 2D のキャンバスに 5 体、それぞれ別のモーション | 4.7〜5.3 秒 | 45.0〜55.5 | 15.8〜17.9 / 16.8〜20.4 ms |

### 踏んだこと

- **モーション中の体が、物を見ると頭が後ろへ回った。** 自作のモーションが首を持たないと、首の回転が前のフレームのまま残り、見る先へ向ける回転が毎フレーム積み重なった
  （拍手とダンスの体だけ頭が真後ろ。fps も 44 に落ちていた）。ポーズを先に当て直してからモーションを上書きする形にして直った
- 切り替えの元を「このフレームのポーズ」にすると、動いていた姿勢から一瞬ポーズへ飛ぶ。直前に見えていた姿勢を覚えておき、そこからつなぐようにした
- 2D のキャンバスでは、体の向きに合わせてカメラを置くので、体が回ってしまう誤りが見えにくい。3D の世界で並べると分かった

まだ見ていないこと: 配布されている VRMA（VRMA Motion Pack など。この PC には無かった）、モーションの表情・視線のトラック、spirit にモーションを選ばせること、他の OS。
自作の拍手は前腕が少し交差しすぎる。

## Part 17: チャットの流れの中にキャンバスを置く

オーナーの依頼: 普通のチャットの、流れていく中身の一部としてキャンバスを流す。リッチなインターフェースとして使う前提で、
一番下にあるとき以外は使えなくてよい（終了したキャンバスとして残す）。

- **一番下にあるあいだだけ生きている:** spirit が `chat_canvas`（`action: "post"`、`title`、`aspect` = 幅 / 高さ）でチャットの一番下に空のキャンバスを出し、
  いつもの `canvas_*` の道具で作る。**誰かが次に書いたとき**（spirit が次のキャンバスを出したとき、`action: "end"` のときも）に終わる。
  スクロールの位置では決めない（上を見て戻ったら死んでいた、を避ける）。spirit の続きの文は終わらせない
- **終わると札になる:** 履歴に「⏹ 終了したキャンバス・<題>」の札が残る。最後の様子の小さな絵を灰色で薄く出し、何をしたかを 1 行で書く。
  その 1 行は、spirit が `action: "result"` で書いたもの → スクリプトや `on` が状態の `result` に入れたもの → 出来事（部品ごとに最後の 1 つ）の順で選ぶ。
  spirit には次の発言と一緒に `<chat_canvas ended=... reason=... result=.../>` が届く
- **キャンバスは 1 つのまま:** 生きているのは常に 1 つなので、今の `CanvasController` と道具をそのまま使える。チャットのモードでキャンバスが出ているあいだは、
  同じ部品（`GlobalKey` で状態ごと）を全画面の位置からチャットの一番下へ移す。終わると中身を消す（キャンバスのモードの画面と共用）
- **スクロールで消えない:** 履歴は遅延の `SliverList`、生きたキャンバスはその後ろの `SliverToBoxAdapter` に置く。後者は画面外でも作り直されないので、
  上へスクロールして戻っても VRM を読み直さない（読み直し 0 回、要素 4 つのまま）
- 終わらせるときは一番下へスクロールしてから撮る（画面外のキャンバスは描かれず、絵が撮れない）。出した直後の大きさの変化では spirit を起こさない

![生きているキャンバス（選択肢と体）](results/chat-live.jpg)

![終わった 3 つの札と、生きている 4 つ目](results/chat-history.jpg)

`chat_check.py`（モデルなし。`NO_SPIRIT=1` で spirit を起こさない）: 前の会話 12 行 → 選択肢と体のキャンバス → 選ぶ → 上までスクロールして戻る → ユーザーが書いて終了 →
spirit が結果の 1 行を書いて自分で終了 → 次のキャンバスで置き換え（[results/chat-check.json](results/chat-check.json)）。

### gpt-6.2-sol に流した結果

- 「今日の夕飯、何がいいか一緒に決めたいな」には、文章で 3 つの候補を挙げただけで、キャンバスは出さなかった（約 8 秒）
- 続けて「その3つから選べるようにして」で、`chat_canvas` を出し、背景・見出し・3 つのボタンを置いて、押したら印が付くスクリプトを書いた。
  `canvas_view` で 2 回見て直した（道具 7 回、42 秒）

![spirit が出したキャンバス](results/chat-sol-live.jpg)

![押して、書いて、終わった札](results/chat-sol-ended.jpg)

押したのはスクリプトが受けたので spirit は起きず、札は `dinner-salmon (press)` と機械的だった。これを見て、スクリプトが状態の `result` に入れた文を札に使うようにした
（この絵の利用者の吹き出しに出ている `<ui ...>` の札も、この後に隠した）。
最初の確認では、選択の出来事が本物の spirit を起こしてしまい、spirit は自分から `action: "end"` で「プリンを選んだ」と書いて終わらせた。

まだ見ていないこと: 頼まれなくても spirit がキャンバスを出すように指示文を直すこと、3D の世界・WebView を流すこと、スマートフォンの縦の画面、
キャンバスの中のドラッグと履歴のスクロールのぶつかり（3D のカメラを触れるときだけ起きる）、札から開き直すこと（作らない前提）。

## Part 18: キャンバスから家族の PC（Host）を読み書きする

オーナーの着想: Spirits Garden ではスマートフォンと家の PC（Host）が WebRTC でつながっている。PC に立てた Web サーバーへそのトンネルで届けば、
スマートフォンのキャンバスの JS がデータを送ったり取ったりできる。lab では WebRTC の代わりに、同じ機の HTTP（`HOST_URL`）で口の形を確かめた。

- **パスだけを渡す:** キャンバスのスクリプトは `sg.http(path, {method, body}, fn?)`、web のページは `host://<path>`（`fetch`・XHR・`<img src>`）、
  spirit は道具 `host_http` で、同じ Host に届く。3 つとも `HostLink`（`lib/canvas/host_link.dart`）を通り、宛先はパスしか選べない。
  `https://...`・`//other/...` は Host に届く前に断る。製品では、この `HostLink` の中身を Host とのデータチャネル（`ch: http` のようなもの）に替える想定
- **スクリプトの答え:** `{status, ok, json か text, ms}` を `fn` と Promise（`await` も使える）の両方で返す。Host が落ちていれば `status: 0` と `error`。
  QuickJS の Promise は、答えを渡したあとに `executePendingJob` を回して進める
- **ページの `host://`:** ページを配っている手元のサーバーの `/host/...` へ書き換えて中継する。ページと同じ出どころなので CORS は要らない
- 家族の PC の代わりは `host_server.py`（メモ・どの端末からも同じ値・PC の様子・写真。`GET /` で何があるかを返す）

### モデルなしの確認

`host_check.py`: スクリプトが Host のメモを 2 秒ごとに読み、ボタンで書き足す。ページは共有の数を `host://kv/counter` で読み書きし、写真を `host://photos/...` で出す。

| 確かめたこと | 結果 |
| --- | --- |
| スクリプトが Host のメモを読む・書き足す | 読めた。書き足しは 201、Host にも入った |
| ページの `host://` で数を読む・書き足す・写真を出す | 読めた（3）。押すと Host の値が 4 になった。写真も出た |
| 別の端末（この確認の Python）が Host に書いたもの | スクリプトの画面は 0.6 秒で、ページは次の読み込みで追従した |
| `sg.http` の 1 往復（同じ機） | 1〜8 ms（10 回） |
| `https://example.com/`・`//example.com/x` を `sg.http` で | Host に届く前に断った（`status: 0`） |
| Host を止める | 画面に「Host: the Host is not reachable（…）」と出た |

![スクリプトのメモとページの数・写真。別の端末の書き込みに追従した](results/host-check.jpg)

結果は [results/host-check.json](results/host-check.json)。

### gpt-6.2-sol に流した結果

Host に 3 件のメモを入れておき、「家族の買い物や用事のメモが家の PC にあるよ。それをスマホからも PC からも見て、書き足したりチェックしたりできる画面を作って。」（macOS、キャンバスのモード）

- 7.7 分、道具 51 回、出力 13,750 トークン（入力 1,315,111、うち 1,240,448 はキャッシュ）
- `host_http` で `GET /` と `/notes` を見てから、web の要素 1 つ（HTML 17,657 字）で「家族のメモ」を組んだ。追加・チェック・すべて／未完了／完了の切り替え・接続の表示がある
- スマートフォンの幅の試し置きを横に出して崩れないか確かめ、Host に試しのメモを足して消してから、`family-notes` として保存した（[scenes/family-notes.json](scenes/family-notes.json)）
- 保存したあと、別の端末として Host に書いたメモは 7 秒以内に画面に出た。画面でチェックを押すと、Host のメモが `done: true` になった

![Sol が作った家族のメモ](results/host-sol-scene.jpg)

Sol は、ページから直接 `host://` で書かずに、ページ → `sg.emit` → スクリプトの `sg.http` → `sg.web` でページへ返す、という中継を組んだ（1,175 字）。
試しに `host://` で無いメモを `PUT` すると 502 が返ったためで、これは lab の Host（`host_server.py`）が本文を読まずに 404 を返し、つながりが切れていたのが原因だった。
Host を直し、中継の失敗の文も「届かない」と決めつけないようにした。直したあとの Sol は流していないので、`host://` を直接使うかは見ていない（[results/host-sol.json](results/host-sol.json)）。

### 分かった制約

- **web のページは、Host 以外にも出られる。** `https://example.com/` は CORS で失敗したが、どこからでも許す `https://api.github.com/zen` には 200 で届いた。
  Host だけに絞れているのはスクリプトと `host://` の口で、ページそのものには通信先の制限がない。オーナーの判断で、ページが外へ届くのは許す（絞らない）
- 確かめたのは同じ機の HTTP だけ。WebRTC のデータチャネル越しの遅さ（TURN を通ると 1 往復が数十〜数百 ms）、つながっていないあいだの扱い、Host の上の受け口を誰が書くか（spirit に書かせるなら許す範囲）は見ていない
- 本文は 1 MB まで、1 回 15 秒で打ち切る。この Part では Host からキャンバスへ知らせる口がなく、画面は読みに行く（Sol の画面は 5 秒ごと。Part 20 で押し出しを足した）

## Part 19: 家族の PC への口を WebRTC のトンネルにする

Part 18 の `HostLink` の中身を、Spirits Garden と同じく、端末から Host への WebRTC のデータチャネルにした。`sg.http`・`host://`・`host_http` の書き方は変わらない。

- **Host 側:** `host_peer.py`（aiortc）が、データチャネル `http` で届いた要求を Host の Web サーバー（`host_server.py`）へ渡し、答えを 64 KB ずつ返す。
  要求は JSON の文字列（本文は base64）、答えは JSON の頭（`status`・`ctype`・`size`）と、要求の番号 4 バイトを前に付けた断片。Spirits Garden の素材のチャネルと同じ形
- **最初のつなぎ:** lab では Host 側の小さな HTTP が代わりをする（`GET /ice` で ICE のサーバー、`POST /offer` で答え、`POST /candidate` で後から出た候補）。
  ICE のサーバーは Cloudflare の TURN の資格（10 分）。Spirits Garden の鍵で発行した
- **アプリ側:** `HOST_RTC=<最初のつなぎの URL>` で、最初の要求のときにトンネルを開く。`HOST_RTC_RELAY=1` で TURN の中継だけを使う（家の外からつなぐときと同じ道）。
  答えが 8 秒来なければトンネルを捨て、次の要求で開き直す。`/state` の `host` に、使っている候補の組（`relay>relay` など）と往復の時間、つなぐまでの内訳が出る

### つなぐまでが 13.6 秒かかっていた

最初の形では、最初の要求が 13.6 秒かかった。内訳は、アプリが候補を集め終わるのを 8 秒の上限まで待ったこと（この Mac は 7 つのインターフェースそれぞれで TURN に尋ね、93 個の候補が出る）と、
aiortc が答えを作るのに 5 秒かかったこと（集め終わるまで答えを返さず、応答の無いインターフェースの STUN を 5 秒待つ）。

- アプリは、最初の候補が出てから 0.3 秒（遅くとも 1.5 秒）で申し出を送り、残りの候補は後から送る（trickle）
- Host 側は TURN のサーバー（UDP）だけを渡す。aiortc はそれだけで、手元と中継の候補を約 30 ms で集めた（STUN だけだと 5,014 ms、何も無いと 3 ms）

これで、つなぐまでが 0.76 秒（直接）・0.84 秒（中継）になった。

### モデルなしの確認

`tunnel_check.py`: 最初の要求、小さな要求 30 回、ページの `host://` で約 300 KB の写真を 5 回、スクリプトから書き込み 10 回、別の端末の書き込みへの追従（スクリプトが 1 秒ごとに読む）、Host 側（`host_peer.py`）の再起動。
Pixel 6 は Mac と同じ Wi‑Fi。Host は Mac の上。

| | Mac・直接 | Mac・TURN の中継 | Pixel 6・直接 | Pixel 6・TURN の中継 |
| --- | --- | --- | --- | --- |
| 使った候補の組 | host>host | relay>relay | srflx>host | relay>relay |
| 最初の要求（トンネルを開くところから） | 0.8 秒 | 1.3 秒 | 1.1 秒 | 1.2 秒 |
| 小さな要求 30 回（中央値・90%・最大） | 2・2・3 ms | 14・16・103 ms | 16・26・109 ms | 22・26・106 ms |
| 写真 294 KB × 5 | 12〜20 ms | 96〜200 ms | 63〜214 ms | 123〜215 ms |
| 書き込み 10 回 | 1〜5 ms | 14〜26 ms | 9〜118 ms | 16〜34 ms |
| 別の端末の書き込みが画面に出るまで | 0.2 秒 | 0.9 秒 | 1.0 秒 | 0.5 秒 |
| Host 側の再起動のあと | 4.7 秒で失敗を知り、5.5 秒で戻った | 4.7 秒・5.6 秒 | 4.1 秒・5.2 秒 | 4.1 秒・5.7 秒 |

- 30 回・5 回ずつ、各 1 回の通し。どの経路でも、すべての要求が通った（再起動の直後の 1 回を除く）
- 再起動のあとの最初の要求は、データチャネルが閉じたのを知って失敗し（「the tunnel dropped」）、次の要求で開き直して通った
- 「TURN の中継」は、Mac と Pixel 6 が同じ家の Wi‑Fi にいるまま、中継だけを使わせたもの。携帯の回線で家の外からつないではいない

結果は [results/tunnel-check.json](results/tunnel-check.json)。

### gpt-6.2-sol に流した結果

TURN の中継だけのトンネルで（macOS）、「家の PC にある写真を、スマホで見られるアルバムにして。気に入った写真には印を付けられて、その印は家族みんなで共有したい。」

- 4.3 分、道具 23 回、出力 9,334 トークン（入力 535,446、うち 484,864 はキャッシュ）
- `host_http` で `GET /` を見てから、web の要素 1 つ（HTML 17,167 字）で「家族のアルバム」を組んだ。スクリプトは使わず、写真は `<img src="host://photos/...">`、
  お気に入りは `host://kv/family-album-favorite-v1-<写真>` に `PUT` し、数秒ごとに読み直す。Part 18 のような中継は組まなかった
- 9 枚の写真の取得（52 回）とお気に入りの書き込みは、すべて TURN の中継を通った。保存したあと、別の端末として Host にお気に入りを書くと、3 秒で画面の数が 1 になった（[scenes/family-album.json](scenes/family-album.json)、[results/tunnel-sol.json](results/tunnel-sol.json)）

![Sol が作った家族のアルバム（TURN の中継越し）](results/tunnel-sol-album.jpg)

### 分かった制約

- 要求の本文は 1 回 192 KB まで（データチャネルの 1 つの通信に収める。base64 で 4/3 倍になる）。答えは断片に分けるので、大きくてもよい
- 最初のつなぎは lab の HTTP。Spirits Garden のシグナリング・中継チケット・つなぎ直しには載せていない。iOS・Windows（build もしていない）、携帯の回線は見ていない
- Host から画面へ知らせる口は、この時点では無く、画面のほうから読みに行っていた（Part 20 で足した）

## Part 20: Host から変化を押し出す（複数の端末で同じ画面）

Part 18・19 では、端末が Host を読みに行っていた（1〜5 秒ごと）。Host の値が変わったら、その場で聞いている全端末へ押し出す口を足した。

```js
// スクリプト: Host の "board" の変化を受ける（今の値が最初に initial として来る）
sg.on('host', 'board', ev => sg.set({ a: ev.value.a, b: ev.value.b }));
// 自分の操作は Host へ送るだけ。結果は上の知らせで全員に届く
sg.on('press', 'vote-a', () => sg.http('/kv/board/add', { body: { a: 1 } }));
```

- **Host 側:** `host_server.py` が `/kv/<key>` と `/notes` の変化を `GET /events`（server-sent events）で流す。`host_peer.py` がそれを読み、その話題を聞いている端末のデータチャネルへ `{"push": 話題, "value", "seq"}` を送る。
  端末が `{"sub": 話題}` を送ると、まず今の値（`initial`）を返す。同時に押されても数がずれないよう、`POST /kv/<key>/add`（値の数を Host でまとめて足す）を足した
- **端末側:** スクリプトの `sg.on('host', 話題, fn)` とページの `sg.onHost(話題, fn)` が、`HostLink` の知らせを受ける。聞いている話題はつなぎ直しても送り直し、聞いている間はトンネルが切れたら自分で開き直す。
  聞いている間は 2 秒ごとに ping を送り、6 秒返事が無ければ切れたとみなす（ICE だけでは約 18 秒かかった）
- **spirit への説明:** 家族で画面を共有するときは「したことを Host へ送り、Host が唯一の状態を持ち、押し出された値から描く。自分の端末でしたことからは描かない」

### モデルなしの確認

`multi_check.py`: 3 台に同じ投票の画面（スクリプトの棒と、ページの数）を置き、どの画面も Host から押し出された値だけで描く。押すたびに各端末のスクリプトが Host へ受け取りの印を返し、Host の時計で、変化から印が届くまでを測る。
3 台とも TURN の中継だけ（`HOST_RTC_RELAY=1`）。Pixel 6 は、このときワイヤレスデバッグが切れていて使えなかったので、Mac のアプリを 2 つと iOS Simulator（iPhone 18 Pro Max）を使った。どれも Host と同じ Mac の上。

| 確かめたこと | 結果 |
| --- | --- |
| 3 台が順に 10 回押す | 変化 → 各端末 → Host の印まで、中央値 13・15・13 ms（最大 94 ms） |
| 3 台で同時に 10 回ずつ押す（30 回が 0.02 秒の間に） | 30 回すべて数えられた（A は 6 → 36）。全員の画面とページが 0.26 秒で同じ数になった。押し合いの間は印まで中央値 104〜114 ms |
| spirit の道具（`host_http`）で Host に書く | 全員の画面が 0.02 秒以内に変わった（確認の読み取りの間隔より短い） |
| 最初に画面を置いてから全員がそろうまで | 1.3 秒（トンネルを開くところから） |
| Host 側（`host_peer.py`）を再起動し、その間に値を変える | 全員が新しい値になるまで 16 秒。ping のある 2 台は「no pong」で切れたと知り、Host 側が戻って約 7 秒でつなぎ直した。残る 1 台は ping を足す前の build のまま動いていて、ICE が失敗を知らせるまで待ち、約 15 秒かかった |

結果は [results/multi-check.json](results/multi-check.json)。

### gpt-6.2-sol に流した結果

TURN の中継だけのトンネルで（macOS）、「家族みんなが自分のスマホから同時に参加できる、早押しクイズを作って。誰が一番早く押したかが、全員の画面にすぐ出るようにして。」

- 7.4 分、道具 28 回、出力 17,613 トークン（入力 801,992、うち 760,704 はキャッシュ）
- web の要素 1 つ（HTML 24,573 字）で、参加コードで入る部屋・司会・10 問の早押しクイズを作った。部屋は `/kv/<部屋>`、全員の画面は `sg.onHost` で部屋と問題の変化を受ける
- **早押しの判定を Host に任せた:** 押すと `POST /kv/<問題>/add {total: 1, <その人>: 1}` を送り、返ってきた `total` が 1 になった端末が一番。Host がまとめて足すので、同時に押しても一番は 1 人に決まる
- 自分で 2 つの画面から同時に押して、両方に同じ勝者が出ることを確かめてから、問題を `params` にして `family-buzzer` として保存した（[scenes/family-buzzer.json](scenes/family-buzzer.json)）

`play_check.py` で 3 台から遊んだ。1 台目が部屋を作り、残りがコードで入り、各問で 3 台が同時に押した。3 問とも、3 台の画面に同じ勝者が出た（パパ・パパ・こども）。iPhone の縦の画面では、Sol のページが 1 列に組み替わった。

![3 台の画面に同じ勝者（左 2 つは Mac、右は iOS Simulator）](results/multi-sol-buzzer.jpg)

### 分かった制約

- 押し出しはトンネル（`HOST_RTC`）だけ。`HOST_URL` の HTTP 直結には無い
- 取りこぼしは、つなぎ直したときに今の値（`initial`）を受け直して埋める。その間の途中の変化は届かない（最後の値だけ）
- ping は 2 秒ごとに約 60 バイト、聞いている話題がある間だけ。Spirits Garden に載せるなら、今あるつながりの見張りと 1 つにする
- 携帯の回線・実機（Pixel 6 も含む）・4 台以上は見ていない。Host と端末が同じ Mac の上なので、中継の往復は Cloudflare までの近い道

## Part 21: ページとスクリプトをファイルにする

オーナーの判断: HTML は CSS と JS を中に含んで 1 ファイルで完結させる。保存した画面の JSON には HTML とスクリプトを入れず、URI で指す。
キャンバスを作る前にそれを取りに行って文字列へ戻し、今までと同じ形で作る。ねらいは、JSON の中にあると部分編集しづらいのを変えること。

- **保存:** `canvas_save` は画面をフォルダ（`<名前>/scene.json`）にし、web の要素の HTML を `<要素の id>.html`、スクリプトを `<id>.js` に書き出す。JSON には `"html": "./family-quiz.html"`、`"scripts": {"game": "./game.js"}` と入る。
  `host://` から取ったページは、変わっていなければ URI のまま残す
- **読み込み:** `canvas_load` は、値の全体が `./…` か `host://…` の URI のときだけ参照として扱い、先にすべて取りに行って文字列に置き換えてから作る。それ以外は中身として扱うので、JSON 1 つの古い作り置きもそのまま開ける。
  `canvas_put`・`canvas_update`・`canvas_script` にも URI を渡せる（今開いている画面のフォルダが `./` の起点）
- **spirit の道具 `canvas_file`:** `list`・`read`（行番号つき、行の範囲も）・`edit`（そのまま写した一部を新しい文に置き換える。見つからない・何か所もあるときは断る）・`write`。直したファイルから来たページやスクリプトは、その場で読み直される。
  `canvas_view` は長い HTML を「省略」の代わりに「`<画面>/<ファイル>` から、何文字。`canvas_file` で読む・直す」と返す
- 指示文に「保存した画面はフォルダ。ページやスクリプトの一部を変えるときは、全体を送り直さず `canvas_file` で一部を置き換える」を足した（`SCENE_FILES=0` で前の形に戻す）

### モデルなしの確認

`files_check.py`: 早押しクイズ（JSON に HTML が入った 29,003 バイトの作り置き）を開き、フォルダとして保存し直し、フォルダから開き、ページとスクリプトの一部を直した。

| 確かめたこと | 結果 |
| --- | --- |
| 保存し直したフォルダ | `scene.json` 1,526 バイト・`family-quiz.html` 26,229・`quiz-question-config.js` 279。JSON は `./family-quiz.html` と `./quiz-question-config.js` を指す |
| フォルダから開く | 11 ms（ファイルを読むところから） |
| ページの見出しを `canvas_file` の `edit` で直す | ページだけが読み直され、見出しが変わった。開き直しても変わったまま |
| スクリプトの一部を直す | スクリプトだけが最初から動き直した |
| 見つからない文・13 か所にある文・フォルダの外・作り置きへの書き込み | どれも断った（直し方の案内つき） |

### Sol に同じアプリを 5 往復で育てさせる（ファイルの形と、JSON に入れたままの形）

同じ 5 つの頼みを、新しい会話で 1 回ずつ流した（macOS、Host は無し）。「家族の買い物リストを作って保存して」→「品物ごとに数量を入れられるように」→「買った品物は下にまとめて薄く」→「全体を青系に」→「さっきの数量の入力はいらない」。

| 往復 | ファイルの形: 秒・道具・出力（うち推論）・入力 | JSON の形: 秒・道具・出力（うち推論）・入力 |
| --- | --- | --- |
| 1 作る | 262 秒・31 回・8,988（3,072）・758,511 | 240 秒・34 回・8,721（1,749）・812,082 |
| 2 数量 | 227 秒・15 回・8,836（3,918）・662,815 | 154 秒・13 回・6,329（2,092）・488,614 |
| 3 下にまとめる | 178 秒・27 回・4,816（2,519）・1,448,900 | 102 秒・8 回・4,271（1,765）・373,096 |
| 4 青系 | 137 秒・10 回・5,386（1,332）・673,157 | 63 秒・8 回・2,328（956）・409,681 |
| 5 数量をなくす | 136 秒・15 回・4,480（1,101）・1,143,523 | 75 秒・8 回・3,031（734）・447,188 |
| 直す 4 往復の合計 | 678 秒・出力 23,518・入力 3,928,395 | 393 秒・出力 15,959・入力 1,718,579 |

- **どちらもページを丸ごと送り直さなかった。** ファイルの形では、直す往復ごとに `canvas_file` の `edit` を 2〜8 回使った
- **JSON の形でも、Sol は自分で部分編集をした。** 使い捨てのスクリプトで `sg.element('shopping-list').html` を読み、文字列を置き換えて `sg.update` で戻し、保存した（色は「古い色 → 新しい色」の対応表で一括）。
  HTML を自分の文脈に読み込まず、web のページの中を `canvas_web_eval` で調べてから置き換えていた
- **ファイルの形が遅く重かったのは、読むほうだった。** 直す前に `canvas_file` の `read` で範囲を読んで確かめ、そのたびに HTML の一部（1 行に詰めた CSS など）が文脈に入り、入力が 2.3 倍になった。`scene.json` の背景色も `canvas_file` で直していた
- 仕上がりはどちらも頼みどおり（青系・数量の欄なし・買ったものは下に薄く）。各 1 回なので、ばらつきは見ていない

結果は [results/files-check.json](results/files-check.json)。

### grep の形を足して比べ直す

`canvas_file` に `find` を足した。探す文（`regex: true` で正規表現）を含む場所を、その行の前後 80 文字（`around`）と一緒に、ファイルのとおりに返す。`read` は 300 文字を超える行を切る（`full: true` で全部）。
指示文も「`find` で場所を見つけてから `edit` で置き換える」にした。モデルなしでは、早押しクイズの 1〜6 行目の `read` が約 5,000 文字から 943 文字になり、`find` は見出しの 2 か所を前後つきで返した。

同じ 5 往復を、新しい会話でもう 1 回流した（grep の形）。

| 往復 | grep の形: 秒・道具・出力（うち推論）・入力 | find・read・edit の回数 |
| --- | --- | --- |
| 1 作る | 227 秒・22 回・9,178（1,901）・520,119 | 2・1・1 |
| 2 数量 | 324 秒・34 回・12,530（5,054）・1,555,997 | 2・2・25 |
| 3 下にまとめる | 144 秒・15 回・5,637（2,336）・884,642 | 1・2・7 |
| 4 青系 | 133 秒・8 回・5,877（700）・590,780 | 1・1・3 |
| 5 数量をなくす | 177 秒・20 回・7,008（1,236）・1,610,166 | 1・2・11 |

| 直す 4 往復の合計 | 時間 | 出力 | 入力 | 道具の回数 | 1 回あたりの入力 |
| --- | --- | --- | --- | --- | --- |
| ファイルの形 | 678 秒 | 23,518 | 3,928,395 | 67 | 58,633 |
| grep の形 | 778 秒 | 31,052 | 4,641,585 | 77 | 60,280 |
| JSON の形 | 393 秒 | 15,959 | 1,718,579 | 37 | 46,448 |

- **grep の形でも速くならなかった。** `find` は使ったが、2 往復目で 1〜190 行目を `full: true` で読むなど、広く読むのは続いた。`edit` を 1 往復で最大 25 回に分け、そのたびにページが読み直された
- **時間と入力を決めていたのは、道具を呼ぶ回数だった。** 道具を 1 回呼ぶたびに、それまでの会話がまるごと入力になる（1 回あたり 46,000〜60,000）。JSON の形の Sol は、1 つの使い捨てのスクリプトで何か所もまとめて置き換え、道具の回数が半分だった
- 仕上がりは 3 回とも頼みどおり

### まとめて置き換える口と、長い行を作らない書き方

- `edit` に `edits: [{old, new, all?}, …]` を足した。順に当て、1 つでも見つからなければ何も書かない。ページの読み直しは 1 回
- CSS を 1 行に詰めていたのは `canvas_save` ではなく Sol が書いた HTML そのものだった（保存は文字列をそのまま書く。JSON の形の作り置きでも、一番長い行は 4,536〜6,295 文字）。
  指示文に「CSS は 1 ルール 1 行、字下げした HTML と JS、200 文字を超える行を作らない」を足し、長い行のある HTML を置く・直すと道具の返事で「200 文字を超える行が何本、分けて」と知らせるようにした
- モデルなしでは、2 か所をまとめた置き換えで見出しと題が 1 回の読み直しで変わり、2 つ目が見つからない置き換えは何も書かなかった

同じ 5 往復をもう 1 回流した（まとめの形）。

| 往復 | まとめの形: 秒・道具・出力・入力 | find・read・edit（うち edits でまとめたもの） |
| --- | --- | --- |
| 1 作る | 348 秒・37 回・13,181・1,004,477 | 2・2・1（1） |
| 2 数量 | 235 秒・13 回・10,252・701,690 | 0・3・4（4） |
| 3 下にまとめる | 46 秒・5 回・1,741・353,558 | 1・0・1（1） |
| 4 青系 | 42 秒・6 回・1,468・448,267 | 0・1・2（2） |
| 5 数量をなくす | 130 秒・7 回・5,655・597,844 | 0・1・2（2） |

| 直す 4 往復の合計 | 時間 | 道具の回数 | 出力 | 入力 | 1 回あたりの入力 |
| --- | --- | --- | --- | --- | --- |
| ファイルの形 | 678 秒 | 67 | 23,518 | 3,928,395 | 58,633 |
| grep の形 | 778 秒 | 77 | 31,052 | 4,641,585 | 60,280 |
| まとめの形 | 453 秒 | 31 | 19,116 | 2,101,359 | 67,786 |
| JSON の形 | 393 秒 | 37 | 15,959 | 1,718,579 | 46,448 |

- **道具の回数は 4 つの中で一番少なくなった（31 回）。** `edit` はすべて `edits` でまとめて渡した。3・4 往復目は 5〜6 回・40 秒台で、JSON の形（102 秒・63 秒）より速かった
- 合計では JSON の形にまだ届かない。2 往復目（数量を足す）で全文に近い範囲を 3 回読み、1 回あたりの入力が重い（67,786）。HTML を読んだぶん、その往復の残りの呼び出しすべてが重くなる
- **CSS は 1 ルール 1 行になった。** 保存した `shopping.html` は 338 行・13.8 KB で、200 文字を超える行は 1 本（216 文字）。Sol はこの回、家の PC とのやり取りをキャンバスのスクリプト（`shopping-host.js`）に分けた
- 仕上がりは頼みどおり

### 全文を 1 回読み、まとめて 1 回で直す

オーナーの案: 2 往復目からは、最初にページを全文読み、直す箇所を一気に置き換えるのが一番速いのでは。指示文の直し方を次の 3 段にした。
「直すファイルを 1 回、全文読む（`read` の `full: true`。40 KB を超えるときだけ `find`）→ そのファイルの直しをすべて 1 回の `edit`（`edits`）で → `canvas_view` で 1 回見る。読み直し・何度もの試験・`canvas_save` は要らない」

| 往復 | 全文の形: 秒・道具・出力・入力 | 道具の並び |
| --- | --- | --- |
| 1 作る | 211 秒・21 回・8,340・518,986 | （作る） |
| 2 数量 | 157 秒・5 回・7,324・251,652 | read → edit → view → web_eval ×2 |
| 3 下にまとめる | 56 秒・5 回・2,288・313,147 | read → edit → web_eval ×2 → view |
| 4 青系 | 59 秒・7 回・2,289・490,228 | read ×2（HTML と scene.json）→ edit ×2 → load → view → web_eval |
| 5 数量をなくす | 75 秒・5 回・3,249・424,818 | read → edit → web_eval ×2 → view |

| 直す 4 往復の合計 | 時間 | 道具の回数 | 出力 | 入力 | 1 回あたりの入力 |
| --- | --- | --- | --- | --- | --- |
| ファイルの形 | 678 秒 | 67 | 23,518 | 3,928,395 | 58,633 |
| grep の形 | 778 秒 | 77 | 31,052 | 4,641,585 | 60,280 |
| まとめの形 | 453 秒 | 31 | 19,116 | 2,101,359 | 67,786 |
| **全文の形** | **346 秒** | **22** | **15,150** | **1,479,845** | 67,266 |
| JSON の形 | 393 秒 | 37 | 15,959 | 1,718,579 | 46,448 |

- **JSON の形を抜いた。** 時間 12% 短く、道具の回数は 4 割少なく、入力も 14% 少ない。1 回あたりの入力は全文を読んだぶん重いが、回数の少なさが上回った
- 2〜5 往復目はどれも、全文を 1 回読み、`edits` 1 回で直した（4 往復目だけ、背景色のために `scene.json` も読んで直した）。確かめは `canvas_web_eval` 1〜2 回と `canvas_view` 1 回で、指示どおり 1 回には絞り切らなかった
- 保存したページは 340 行・14.4 KB で、200 文字を超える行は 0 本。仕上がりは頼みどおり

![5 往復目の画面（左: 全文の形、右: JSON の形）](results/grow-final.jpg)

### 分かったこと

- 部分編集の手段は、JSON の形でもスクリプトから作れてしまう。ファイルの形の値は、中身が普通のファイルとして見える・ほかの道具（人・git・差分）で扱えることと、読みやすく書かせられること
- 時間と入力を決めるのは、道具を呼ぶ回数と、読んで文脈に入れた量。十数 KB のページなら「全文を 1 回読む → まとめて 1 回で直す → 1 回見る」が一番速かった。大きなページ（数十 KB 以上）でどこから `find` に切り替えるのがよいかは見ていない
- 各 1 回なので、ばらつきは見ていない
- 保存したファイルを Host に置き、Part 20 の押し出しで全端末を読み直させる形は、まだ作っていない

## Part 22: チャット履歴を重ねたままキャンバスを編集・撮影する

同じ会話でチャット履歴を全面に重ね、背後のゲームを生かしたまま、その Flutter 要素と WebView を道具で直す。macOS・Windows 実機、iOS Simulator・Android Emulator で、利用者には履歴だけが見え、キャンバスの撮影には最新の変更が写った。履歴を閉じても得点とページのタイマーは続いた。[条件・実測・追試手順](reports/2026-12-04-chat-overlay.md)

履歴を開いた直後のキー入力は、背後のゲームに届くことがある。前面に出す・フォーカスを渡す・Tab の移動先からゲームを外す、を別々に扱う。[タップ・キー入力の追試](reports/2026-12-04-chat-overlay-input.md)

## Part 23: 部屋・ゲームと同じ会話カードを同時に動かす

最新の Spirit の発言に付いた Chat Canvas を、半透明の履歴の末尾でもそのまま操作できる。カードに書きかけたメモ、チャットの下書き、ゲームの動き、過去を読んでいた位置がどうなるかを試した。[試作・観測・追試手順](reports/2026-12-04-coexisting-canvases.md)

## Part 24: チャットのカードを履歴だけに置き、閉じたまま編集・撮影する

利用者には最新の発言だけを見せて、履歴末尾に残したカードを作り手から編集する。閉じた履歴のカードを撮った画像と、同じときに OS から撮った利用者画面を比べた。[検証と追試方法](reports/2026-12-04-history-only-card.md)

## Part 25: 利用者端末が0台のとき、Spirit ごとの仮想端末でキャンバスを作る

Mac の未表示ビューで2D・Web・3Dをゼロから生成、編集、撮影し、後で別の端末に保存版を表示した。2体の同時制作と会話移動、ロック中の Mac、Windows の専用デスクトップ、GUI のない Linux、無窓の Android Emulator で成立する範囲を比較した。[結果・失敗条件と追試手順](reports/2026-12-04-virtual-canvas-devices.md)

## Part 26: 仮想端末の初回起動と WebRTC 接続後の応答時間

システムノード役・Spirit 役・仮想端末役を分け、未起動の端末を用意する要求から編集後の PNG が届くまでと、接続を使い回したときを同じ操作で比較する。[測定条件・結果・再現手順](reports/2026-12-04-virtual-device-latency.md)

## 結論が成り立つ範囲と、まだ見ていないこと

- spirit（モデル）込みで動かしたのは macOS と Windows。iOS（Simulator・iPad Air 4 の実機）と Android（Pixel 6）は、画面の側をモデルなしで確かめた（Part 7）。iPhone の実機は動かしていない。3D の世界（Part 11）は iPad の実機でも見ていない
- Claude（Opus）では流していない。各シナリオ 1 回で、ばらつきは見ていない
- 選択肢・ボタンは画面で実際にクリックした（s2、s4）。入力欄の `submit`、`tap`、動画・音声の `ended` は、モデルにつないだ状態では確かめていない（見本で描けることだけ）
- 動画・音声は、手元の素材（labs の `tests/assets`）か https の URL だけ。3D のモデル・VRM・VRMA は、起動時に渡したフォルダの中だけ。spirit が新しく画像・音声・モデル・モーションを作る道具は無い
- 撮影は 960x600（`pixelRatio` 0.75）で spirit に渡している。小さい文字が読めるかは見ていない
- Part 2 は Sol だけ、各 1 回。`on`・タイムライン・状態を spirit が使う場面は観測できていない（道具としてはモデルなしで動く）。指示文を変えた比べもしていない
- スクリプトの安全は lab の範囲（無限ループで固まる）。複数のスクリプトが同じ要素を書き換えるときの順序も決めていない
- 3D の世界（Part 11〜16）は、Part 11 の部屋だけが 4 つの OS で、Part 12〜16（物理の空・粒子・モデル・5 体・モーション）は macOS のデバッグビルドだけ。spirit に作らせたのは灯台と岬の各 1 回
- Part 3 は c1・c2 の各 1 回。保存するのは、保存した時点の画面と状態そのもの（遊んだ途中の値も入る）。作り置きの版の管理、spirit ごと・家族ごとの置き場所は決めていない

## 次の一手（この lab の結果から）

Part 1 で挙げた「押したときの結果を宣言する」「時間の並び」「spirit が書くスクリプト」「通知の区別」は Part 2、「作り置きの保存・呼び出し・差し替え」と音は Part 3、WebView は Part 4、画面の大きさに合わせるのは Part 5、WebView の撮影は Part 6、声と体の重ね合わせは Part 9、3D の世界は Part 11・12、Blender のモデルは Part 13・14、物を見る体と 5 体は Part 15、体ごとのモーションは Part 16、チャットの中のキャンバスは Part 17、家族の PC（Host）への読み書きは Part 18、その WebRTC のトンネルは Part 19、Host からの押し出しは Part 20、ページとスクリプトのファイル化は Part 21 で作った。残り:

1. **スマートフォンで spirit を動かす**（別のマシンの spirit から端末のキャンバスを動かす形。この lab の範囲外）
2. **安全領域（ノッチ・ホームバー）を渡す。** 大きさと向きは Part 5 で渡すようにした。スマートフォンでは、隠れる部分を避けるための余白も要る
3. **チャットの中のキャンバスを、頼まれなくても使わせる。** 置く形は Part 17 で作った。選ぶ・入力する・見せる場面で spirit が自分から出すように指示文を比べる。全画面のキャンバスへ切り替える道具（提案を出して押されたら切り替える形など）は、その後で要るかを決める
4. **スクリプトを製品の形で動かす。** 別の isolate かプロセス、実行時間の上限、スクリプトどうしの順序
5. **作り置きの置き場所と共有。** spirit ごと・家族ごと、版、アセット（画像・音）を含めた受け渡し。製品ではアセットノードの `asset://` で参照する形が合いそう（未検討）
6. **音の素材。** 合成の素材は仮。作り置きの BGM・効果音を揃えるか、音楽の生成を道具にする。spirit の声（TTS）と重なったときに BGM を下げる
7. **`notify: "none"` の扱い。** spirit が自分で聞かないことにした操作も、画面を読めば分かった。ただ、聞かれるまで知らない。会話の記憶に残すかどうかを決める
8. 大きな SVG を書く遅さ（出力 8,000〜11,000 トークン）は、作り置きで避けられる場面が多い。ゼロから描く場面のために、画像の生成の道具を足して比べる
9. **3D をスマートフォンで。** 物理の空・粒子・モデルの重さと、VRM 5 体（約 1.4 GB）のメモリを、iPhone・Android の実機で確かめる。Part 12 の「5 fps へ落ちて戻らない」は、窓の位置（Part 15）で起きるかを確かめて閉じる（追記（2026-12-04）: 窓の位置ではなく macOS の App Nap と分かり、閉じた。Part 12 の「踏んだこと」）
10. **体とモーションを spirit に使わせる。** 5 体の配役・見る先・モーションの選び方を spirit に任せた場面を作らせる。配布の VRMA（表情・視線のトラック付き）を足して比べる
11. **骨で動くモデル・手の形・母音の口。** 骨入りの glTF の当たり判定、指のポーズ、`ih`・`ou`・`ee`・`oh` の口（Part 16 の前にまとめた「VRM でできる表現」の残り）
12. **Host への口を Spirits Garden に載せる。** Part 19 のトンネルを、Spirits Garden の Host とのつながり（シグナリング・中継チケット・つなぎ直し）の上の 1 本のチャネルにする。Part 20 の押し出しと ping を、Spirits Garden の今のつながりの見張りとまとめる。Host の上の受け口を spirit に書かせるかを決める

## Run

```sh
# 共有の素材、Seed-san（VRM、VirtualCast, Inc.、VRM Public License 1.0）、.vrma を取り、音を合成する
mise -C 2026/11/26/spirit-canvas run assets
# ビルド（clean から）と起動。codex にログインしている必要がある
mise -C 2026/11/26/spirit-canvas run build
CONTROL_PORT=8813 mise -C 2026/11/26/spirit-canvas run run
# 別の端末から: 送る・押す・状態
python3 2026/11/26/spirit-canvas/drive.py s1-intro send "キャンバスで自己紹介して"
python3 2026/11/26/spirit-canvas/drive.py s2 event press <button id>
# 道具を直に呼ぶ（モデルなし）
curl -s -XPOST "localhost:8813/tool?name=canvas_state" --data-binary '{"set":{"n":1}}'
```

Windows: `HOST=<ssh の宛先> tools/windows/send.sh` で送り、Windows の機で `build.cmd` と `run.cmd` を対話のスケジュールタスク（`schtasks /create ... /it`）として走らせる（ssh のセッションからはプラグインのリンクをたどれず、GUI も出ないため）。
制御のポートは `ssh -N -L 8816:127.0.0.1:8816 <host>` で手元へ。

iOS・Android: `DEVICE=<udid> mise -C 2026/11/26/spirit-canvas run run-ios`・`DEVICE=<adb serial> mise -C 2026/11/26/spirit-canvas run run-android`（spirit はつながらない。
`python3 2026/11/26/spirit-canvas/check_device.py ios 8814` などで確かめる。Android は初回の `flutter run` で入ったあと、もう一度実行すると素材が写る）。

環境変数: `MODEL`（既定 `gpt-6.2-sol`）、`EFFORT`、`CONTROL_PORT`（既定 0 = 切る）、`START_MODE`（`canvas` / `chat`）、`NO_SPIRIT`（`1` で spirit を起こさない）、`HOST_URL`（家族の PC の代わり。空なら `sg.http` などは `no Host connected`）、`HOST_RTC`・`HOST_RTC_RELAY`（Part 19。`HOST_URL` より先に使う）、`SCENE_FILES`（既定 `1`。`0` で保存を JSON 1 つにし、`canvas_file` を渡さない）、
`VRM_PATH`・`VRMA_PATH`（既定は `work/assets`）、`ABBREVIATE_VIEW`（既定 `1`。`0` で SVG を全文返す、s1〜s7 の条件）。
画面の右上の「見本」は、モデルを使わずに `demo_scene.dart` を置きます。
作り置きは `scenes/`、spirit が保存した画面は `work/scenes/` に入ります。

3D の世界（Part 11）のモデルなしの確認: `python3 2026/11/26/spirit-canvas/world_check.py <名前> <ポート>`。触れる部屋と HUD の作り置きは `make_world_scene.py` が書く（`canvas_load` で `world-room`）。

窓が前に無い状態で fps を測る・動きを撮る（`isle_check.py`・`world_check.py`・`crowd_check.py`・`motion_check.py`）なら、macOS の App Nap で約 30 秒後から 5 fps 前後に落ちる。`mise run run` には引数を渡す口が無いので、アプリ（`app/build/macos/Build/Products/Debug/spirit_canvas.app/Contents/MacOS/spirit_canvas`）を `run` と同じ環境変数で直接起こすときに `-NSAppSleepDisabled YES` を付ける（2026-12-04 に追記）。

チャットの中のキャンバス（Part 17）: `NO_SPIRIT=1 CONTROL_PORT=8813 START_MODE=chat mise run run > 2026/11/26/spirit-canvas/work/logs/chat-run.log` で起動し、`python3 2026/11/26/spirit-canvas/chat_check.py <名前> <ポート>`（窓だけを撮るので、ほかの窓の下でもよい）。

家族の PC（Part 18）: `python3 2026/11/26/spirit-canvas/host_server.py 8820 &` で Host の代わりを立て、`HOST_URL=http://127.0.0.1:8820 NO_SPIRIT=1 CONTROL_PORT=8813 mise run run` で起動して、`python3 2026/11/26/spirit-canvas/host_check.py <名前> <ポート> 8820`（`HOST_PID=<host_server の番号>` を付けると、最後に Host を止めて確かめる）。

WebRTC のトンネル（Part 19）: `host_server.py` に加えて、`set -a; . ~/src/github.com/kiarina/dotfiles-private/cloudflare/spirits-garden-turn.env; set +a; uv run 2026/11/26/spirit-canvas/host_peer.py 8821 http://127.0.0.1:8820 &`（TURN の鍵が無ければ STUN だけ）。
`HOST_RTC=http://127.0.0.1:8821 [HOST_RTC_RELAY=1] NO_SPIRIT=1 CONTROL_PORT=8813 mise run run` で起動し、`python3 2026/11/26/spirit-canvas/tunnel_check.py <名前> <ポート> 8820 [host_peer を起こし直すコマンド]`。
Android は `mise run run-android -- --dart-define=HOST_RTC=http://<この Mac の LAN のアドレス>:8821 [--dart-define=HOST_RTC_RELAY=1]`。

Host からの押し出し（Part 20）: Part 19 と同じく `host_server.py` と `host_peer.py` を立て、端末ごとに `CONTROL_PORT` を変えて起動し、
`python3 2026/11/26/spirit-canvas/multi_check.py <名前> 8820 mac:8813 ios:8814 ... [--restart "<host_peer を起こし直すコマンド>"]`。
Sol の早押しクイズは `python3 2026/11/26/spirit-canvas/play_check.py <名前> family-buzzer mac:8813 ios:8814 ...`。

ページとスクリプトのファイル（Part 21）: `NO_SPIRIT=1 CONTROL_PORT=8813 mise run run` で起動し、`python3 2026/11/26/spirit-canvas/files_check.py <名前> <ポート>`。
Sol で 5 往復育てる比べは `2026/11/26/spirit-canvas/grow_check.sh files|inside`（`SCENE_FILES=1|0`）、まとめは `python3 grow_summary.py files|inside`。

モーション（Part 16）: `python3 2026/11/26/spirit-canvas/make_vrma_motions.py` が `work/assets/vrma/` に書く（`run` の既定の `VRMA_DIR`）。`motion_check.py <名前> <ポート> default <ファイル名> ...`。

5 体と見る先（Part 15）: `VRM_DIR=<.vrm のフォルダ> CONTROL_PORT=8813 mise run run` で起動し、`python3 2026/11/26/spirit-canvas/crowd_check.py <名前> <ポート> default <ファイル名> ...`。

画像を貼ったモデル（Part 14）: `blender --background --python 2026/11/26/spirit-canvas/make_textured_models.py`（イーゼルと地球儀）。

Blender のモデル（Part 13）: `blender --background --python 2026/11/26/spirit-canvas/make_windmill_model.py` が `work/assets/media/models/windmill.glb` を書き、`model_check.py <名前> <ポート>` が島に置いて撮る。

浮島の庭（Part 12）: `python3 2026/11/26/spirit-canvas/make_isle_scene.py` が作り置きを書き（`canvas_load` で `spirit-isle`）、`isle_check.py <名前> <ポート>` が絵とフレームの時間を、`isle_check.py <名前> <ポート> film` が動きの撮影を `work/logs/<名前>/` に残す。
部屋で spirit がうろちょろする作り置き（Part 10）は `python3 2026/11/26/spirit-canvas/make_room_scene.py` で書き直せる。
スライドの解説（Part 9）のモデルなしの確認: `python3 2026/11/26/spirit-canvas/present_check.py <名前> <ポート>`（画像は `work/logs/<名前>/`）。
Windows のデスクトップを撮るには `tools/windows/screen.vbs` を対話のタスクで走らせる（コンソールの窓を出さずに `logs\screen.png` へ）。

`mise -C 2026/11/26/spirit-canvas run`（既定）は解析とキャンバスのモデルのテストだけを行います。

## Dependencies

`app/pubspec.lock` が解決した版。flutter_vrm は commit `6cdf97d`、flutter_scene はその lab と同じ upstream の commit `0e263be`（`dependency_overrides`）。
flutter_svg 2.5、video_player 2.14、audioplayers 6.8、flutter_js 0.8.7（Part 2）、webview_flutter 4.14.1・webview_flutter_wkwebview 3.27.2（Part 4）、webview_flutter_android（Part 7）、webview_all_windows 1.5.2・webview_platform_interface 1.5.2・video_player_win 3.3.2（Part 8）、tts_pcm 0.2.0（Part 9）、flutter_webrtc 1.7.0（Part 19）。`host_peer.py` は aiortc・aiohttp（uv のスクリプトの依存）。
