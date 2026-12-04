# 履歴だけに置いたカードを、閉じたまま編集・撮影する

2026-12-04。[前回の比較](2026-12-04-coexisting-canvases.md)は、同じ操作カードをメッセージボックスと展開した履歴の両方に出した。今回の問いは、通常画面には最新の発言と入力欄だけを残し、利用者には見えない履歴末尾のカードを作り手が直して画像を確認できるか。

## 方法と判定

- 背景と履歴の描画面を独立して持つ。履歴を閉じたら読書位置を控え、履歴の末尾を実寸で背景の裏に描き、前面には最新の発言とチャット入力欄を置く。背面の履歴をタップ、フォーカス移動とアクセシビリティの対象から外す。再び開いたら保存した読書位置を復元する。カードが終了する条件は前回と同じ。
- 実験ではモデルを起こさず、カードを指定する検証口から編集する。裏のボタンの色を変更し、同じ時点の **OS が撮影した利用者画面** と **カードを指定して撮影した画像** で画素を比べる。カードの状態を読み出せるだけでは合格にしない。
- 履歴を開いて入力した既存のカードと、履歴を閉じたまま新しく作ったカードを調べる。閉じた画面に目印の色が見えず、作り手の画像には編集後の色が写り、履歴を開くと利用者にもその色が見えることを確認する。既存のカードでは、開閉前後の入力途中の値・操作回数・インスタンスの識別値も照合する。

## 既存カードの編集と、閉じたままの新規作成

| 端末・内容 | 履歴を閉じた利用者画面 | 閉じている間のカード撮影 | 履歴を開いた利用者画面 |
|---|---:|---:|---:|
| Mac、既存カードのボタンを赤紫に編集 | 0 | 4,095 | 16,277 |
| Mac、閉じたまま新規作成しミントに編集 | 0 | 4,077 | 16,064 |
| iOS Simulator、既存カードを赤紫に編集 | 0 | 4,350 | 40,189 |
| iOS Simulator、閉じたまま新規作成しシアンに編集 | 0 | 4,311 | 39,860 |

単位は編集色に合う画素数。OS 撮影とカード単体の撮影は解像度が異なる。Mac の既存カードを閉じて編集した時点と、履歴を開いて末尾に戻った時点のカード画像は PNG のバイト列も一致した。

- **Mac 実機（M1 Max、debug）。** 背後のボタンがある座標を実際にクリックしてもカードの回数は1回のまま。履歴を閉じたまま作者の発言を追加し、開き直すと読書位置132 pt、カード入力 `123`、下書き `45`、ゲームの得点1が保たれていた。末尾で再操作すると2回・`1236` になった。[比較画像](../results/history-only-macos.jpg)・[数値](../results/history-only-macos.json)
- **iPhone 18 Pro Max Simulator、iOS 27.2。** 実ドラッグで履歴を遡り、隠した状態でカードを編集して作者の発言を追加した。履歴のスクロール範囲が163→188 ptに広がっても、先頭から62.36 ptの読書位置に戻った。カードの2回と `ios-card` は維持された。3D部屋を背景にした場合も、編集色は閉じた利用者画面では0、カード撮影では4,059画素、開いた利用者画面では37,842画素。新規カードも開いて実タップすると0→1回になった。[比較画像](../results/history-only-ios.jpg)・[数値](../results/history-only-ios.json)

## Web ページを含むカード

macOS 27.2.1 の release ビルドで、Web カードを完全に覆ってからページの色を紫から緑に編集した。動く Flutter 画面で覆った場合は、カード指定の合成画像には緑が14,492画素、利用者のウィンドウには0画素、再び開くと利用者画面に57,399画素。別の WKWebView で覆った場合も順に14,530・0・57,497画素だった。各条件内でカードの DOM、ネイティブの WebView と Flutter の状態は同一だった。カードの画像は WebView 専用の撮影を Flutter の描画と合成したもの。各条件1回で、ほかの OS の WebView、任意の動画・3D素材には外挿できない。[画素・識別子](../results/history-only-web.json)・[Web カードの試験](../app/lib/coexisting_web_probe.dart)

## 追試

lab の `app` で、既存の依存と `pubspec.lock` を使う。前回の表示を追試する場合は `--dart-define` を省く。

```sh
flutter build macos --debug --dart-define=HISTORY_ONLY_CARD=true -t lib/coexisting_canvases.dart
CONTROL_PORT=18767 build/macos/Build/Products/Debug/spirit_canvas.app/Contents/MacOS/spirit_canvas
```

専用ウィンドウを前面に置いて、lab ディレクトリから `uv run --with pillow python tools/coexistence/mac_hidden_card.py --port 18767 --out work/hidden-card` を実行する。[Flutter の試作](../app/lib/coexisting_canvases.dart)・[macOS の入力・撮影手順](../tools/coexistence/mac_hidden_card.py)

Web カードは `flutter build macos --release -t lib/coexisting_web_probe.dart` で build し、lab ディレクトリから `uv run --with pillow python tools/coexistence/mac_hidden_web.py --app app/build/macos/Build/Products/Release/spirit_canvas.app --out work/hidden-web` を実行する。出力先は未作成のディレクトリを使う。[Web の画像を比べる手順](../tools/coexistence/mac_hidden_web.py)

この結果は、同じ会話を端末で開き、アプリが前面で描画できる場合のもの。別の会話へ移ったときやアプリがバックグラウンド・休止状態のとき、閉じた状態での長時間の消費電力は測っていない。実験の「Spirit の撮影」はカードを指定する検証用の撮影経路で、製品の Host からモデルに画像が届くまでの検査は含まない。
