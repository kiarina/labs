# 同じ Chat Canvas をメッセージボックスと履歴に出す

2026-12-04。ゲームまたは3Dの部屋を表示したまま、最新の Spirit の発言と操作できる Chat Canvas を小さなメッセージボックスに出した。半透明の会話履歴を開くと、同じカードが履歴の末尾で動く。表示を往復しても、カードの回数、入力途中のメモ、送信前のチャットの下書きは続いた。履歴を閉じている間に作者が発言した後も、読み返していた場所に戻れた。

![iOS Simulatorで、ゲームと会話カード、履歴と同じカード、履歴を閉じたゲームとカードの順](../results/coexisting-ios.jpg)

## 何を作り、どう確かめたか

[試作](../app/lib/coexisting_canvases.dart)は Flutter の背景用とカード用に1組ずつ `CanvasController` と `CanvasView` を持ち、表示切替時もカードとその入力欄のインスタンスを使い続ける。通常表示では最新の Spirit の発言1件とカードを右下に置く。履歴を開くと過去の発言とカードを半透明の面に表示し、背景へのポインター入力とフォーカスを外す。過去を読んでいたときは先頭からのスクロール位置、末尾を見ていたときは末尾を復元する。試験画面の「背景」は正の対照をとるための操作。

1. ゲームに得点を入れ、最新のメッセージに付いたカードを押し、カードにメモを入力。別にチャット欄にも下書きを作る。
2. 履歴に切り替えて同じカードを押す。履歴を開いたまま、検証口から背景とカードを指定して編集する。別々のキャンバスの撮影結果と画面全体を保存する。
3. 過去の発言までスクロールして履歴を閉じる。表示されたカードをもう一度操作し、作者の新しい発言を加え、再度履歴を開いた際の読書位置を比較する。
4. 背景のゲームを3D部屋に替える場合、発言でカードが終了する場合、明示終了する場合も調べる。表示の切替だけでカードが終了するか、別の参加者が発言した場合に結果が会話に残るかを区別する。

## 観測

- **macOS 27.2.1、M1 Max、debug。** OS のクリックとキーで、カードに `123`、別のチャット欄に `45` を入力した。表示を往復してカードに `6` を追記でき、送信後は「結果　3 回　1236」が残った。履歴は作者の新着を挟んでも132 ptに復帰した。ゲームの得点は1のまま、経過表示は7→16秒。ゲームの面を履歴の下で赤から緑に直すと、背景だけの撮影でも赤445,472画素→0、緑0→445,431画素になった。カード終了後は別のカードを部屋で開始し、明示終了した。[macOS の観測](../results/coexisting-macos.json)・[色の比較](../results/coexisting-macos-pixels.json)
- **iPhone 18 Pro Max Simulator、iOS 27.2、debug。** XCTest による実際の座標タップ・文字入力・ドラッグ。メッセージ1件→履歴31件→メッセージ1件と表示が変わっても、背景とカード双方の View と Controller の識別値は同じだった。カードは2→3→4回、メモは `iosnote`、下書きは `draftline`。読書位置は先頭から50.39 pt。履歴を閉じた後に作者の発言が1件増え、スクロール範囲が163→188 ptに広がっても、50.39 ptに戻った。[iOS の観測](../results/coexisting-ios.json)
- **背景の更新。** iOS では全面の履歴を押してもゲームの得点が増えず、その間の背景撮影では、動く球の中心が263.4→252.9→202.2 pxに移った。部屋でも履歴を開いたまま色を変え、球の3,504画素が緑から青に変わった。背景をゲームから部屋に替えてもカードは同じメモと回数で使えた。[iOS の画像比較](../results/coexisting-ios-pixels.json)
- **カードを終える条件。** 作者自身の追加発言ではカードが続いた。利用者がチャット欄から送信したときは「結果　4 回　iosnote」の札が残った。別の Spirit の発言でもカードは終わり、その Spirit の言葉が最新としてメッセージボックスに出た。新しいカードは0回・空のメモで始まった。

## WebView を両側に置いた場合と短時間の負荷

別の macOS release 試験では、背景を動かし続け、テキストカードの場合と、カードにも WKWebView を置く場合を別のプロセスで比較した。メッセージボックス（カード幅360 pt）→履歴末尾（512 pt）→メッセージボックス（360 pt）で、どちらの Web ページも見える状態を保つ。別々の Web 要素 ID を付けた。背景・カードの双方で、同じ CanvasView の状態、WebView の native ID、ページの初回に生成した UUID が続いた。JS の値は背景10→11→16、カード4→6→7。各段階の OS のウィンドウ撮影にも両方の色面が写った。カードを外した後も背景にアクセスできた。[数値と条件](../results/coexisting-macos-web.json)・[実ウィンドウの比較](../results/coexisting-macos-web.jpg)

| メッセージ表示 → 履歴表示 | Flutter build の p95 | Flutter raster の p95 |
|---|---:|---:|
| 背景 Web ＋テキストカード | 1.435 → 1.345 ms | 1.137 → 1.163 ms |
| 背景 Web ＋Web カード | 1.746 → 1.709 ms | 1.879 → 1.709 ms |

各表示3秒・各条件1回。いずれも約360回の ticker 更新を観測した。この短い場面で動作を維持できたことを示す。WebKit 内の描画時間や別プロセスのメモリ、重いゲーム・長時間の費用には外挿できない。lab の WebView の登録は要素 ID を全体で共有する。この補助試験は、別キャンバスで同じ Web 要素 ID を使う場合や、実行中ページの HTML を丸ごと交換する場合の状態継続を検証していない。[Web 比較のコード](../app/lib/coexisting_web_probe.dart)

## 追試

この lab の `app` ディレクトリで、既存の依存と `pubspec.lock` を使う。Flutter 3.47.2。画面の「ゲーム／部屋」で背景、「メッセージ／重ねる」で会話の表示を選ぶ。スクリプトから操作する場合だけ専用のループバックポートを用意する。

```sh
cd app
flutter pub get
flutter build macos --debug -t lib/coexisting_canvases.dart
CONTROL_PORT=18767 build/macos/Build/Products/Debug/spirit_canvas.app/Contents/MacOS/spirit_canvas
# もう一つのターミナルで、lab ディレクトリから。専用ウィンドウを前面に置く
uv run --with pillow==13.0.0 python tools/coexistence/mac_check.py --port 18767 --out work/coexistence
```

macOS の既存ビルドに上書きする際に Xcode が Flutter Assemble の循環を報告する場合は、専用の作業コピーで `flutter clean` と `flutter pub get` の後に build する。iOS は Simulator 向けに同じ entrypoint を build し、`SIMCTL_CHILD_CONTROL_PORT` を指定して起動した。[macOS の手順を自動で通すスクリプト](../tools/coexistence/mac_check.py)

Web 比較は同じ app の `lib/coexisting_web_probe.dart` を macOS release で build し、lab ディレクトリから `uv run --with pillow python tools/coexistence/mac_web.py --app app/build/macos/Build/Products/Release/spirit_canvas.app --out work/web-comparison` を実行する（出力先は未作成のディレクトリ）。[測定スクリプト](../tools/coexistence/mac_web.py)

## 適用範囲

同じ会話・同じ端末上で二つの描画面を同時に生かす実験。編集は指定したキャンバスの Controller に届く検証用の操作で、モデル、製品の Python Host・WebRTC・永続保存は使っていない。試作の履歴は短いテキスト31件から始めた。長大な履歴、実機スマートフォンのメモリ・電池、複数会話への移動、VRM入りの部屋は計測していない。最新発言を何秒で自動的に隠すかと、日本語 IME の未確定文字列の引き継ぎは試していない。入力フォーカスのプラットフォーム差は[先の4環境での試験](2026-12-04-chat-overlay-input.md)を参照。
