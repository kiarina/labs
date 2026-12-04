# 利用者端末0台で、Spirit ごとの仮想端末にキャンバスを作る

2026-12-04。**ログイン済みの Mac は、画面ロック中でも、利用者向けの窓を一度も表示せずに、Flutter のウィジェット・WebView・3D の部屋を新規作成・編集・撮影できた。** 実験用の Host から2体に固定の `self` を割り当て、同時に別の画面を編集し、一方だけ会話を移動して戻っても、双方の画像と保存データは分離できた。後から起動した別の Mac の通常の lab アプリと iPhone Simulator で、保存した同じ版が表示された。Windows でも、利用者が見ているデスクトップを切り替えず、専用デスクトップ上で3種類の生成・編集・撮影に成功した。

![仮想端末の直接撮影。Flutter ウィジェット・WKWebView・3D の各行で、新規生成、編集、別プロセスで保存版を再表示した結果を比較。](../results/virtual-devices/macos-frames.jpg)

## 問いと判定

[前回の実験](2026-12-04-history-only-card.md)から一歩進め、最初から利用者端末の接続も表示済みのカードもない状態で、対象を開けるかを試した。ネットワークは隔離したローカルの検証口を使い、有料モデルは起こしていない。主試験で描画するのは既存 lab の `CanvasController`・`CanvasView`、ネイティブ WebView とその合成撮影、`flutter_scene`。2体のルーティングと保存は Python と SQLite の小さな Host・ストアで検証した。保存が完了するまで通常の表示端末はこの試験に参加しない。

- 空の描画プロセスを起こして版1の目印を赤で作り、版2で緑に編集する。両方の画像で期待色が500画素を超え、旧色が100画素未満であることを確認する。JSON の値だけでは合格にしない。
- 作成・編集・保存の前後に利用者の窓の状態も観測する。OS のウィンドウを表示しないこと、ログインした画面がロック中であること、GUI セッション自体がないことを別々の条件として扱った。
- 保存版を別のプロセスで読み直し、さらに後から起動する利用者側にも渡す。3種類とも復元するのは保存済みの設計図で、操作中のタイマーやゲームの一時状態の引き継ぎは対象外。

## Mac で利用者向けの窓を出さずに起こす

Flutter 3.47.2 の debug ビルド、macOS 27.2.1。通常の app とは別のバンドルを使い、AppDelegate 側で FlutterEngine を明示的に起動して、内容を描く 800×600 のビューを用意した。試験用 NSWindow の `order` は表示を抑止する。PNG は OS の画面撮影に頼らず、Flutter の描画と WKWebView 自身の撮影を対象ごとに取得した。3D は陰影のある立方体の色を判定した。

| 本体の条件 | ウィジェット（赤→緑） | Web ページ（赤→緑） | 3D（赤→緑） | OS 側の観測 |
|---|---:|---:|---:|---|
| MacBook Pro M1 Max、ログイン中・未ロック | 183,323→183,247 | 184,014→183,907 | 44,672→44,455 | 各描画プロセスは非アクティブ、表示済みの通常ウィンドウ0、表示要求0 |
| Mac Studio M4 Max、既にロック中 | 版2の緑183,247 | 版2の緑183,795 | 版2の緑44,433 | 3試行とも開始・終了時に `CGSSessionScreenIsLocked=true`。表示要求0、表示済みの通常ウィンドウ0 |

どちらでも全3種の新規作成・編集・プロセス終了後の復元が通った。未ロックでの新規・編集は追加のフレーム生成タイマーなし、別プロセスでの復元にはタイマーを有効にした。ロック中の詳細も各段階のログに記録した。macOS はログインセッションと WindowServer がある条件。ディスプレイ未接続やログアウト後は未検証。[未ロックの実測](../results/virtual-devices/macos-unlocked.json)・[ロック中の実測](../results/virtual-devices/macos-locked.json)

**操作の確認。** 未ロック Mac の非表示ビューへ、Flutter のポインター押下／解放を座標で送った。ボタンの外ではカウント0で赤のまま、内側ではカウント1、撮影画像は赤0・緑28,190画素、再度押すと2になった。初回タップの要求から新色の PNG までは141 ms（75 msの押下保持を含む単発値）。色だけを見た初回試験では、2回目の直後に文字が1フレーム古い場合があった。撮影前に描画フレームの完了を待つと1→2の数字の領域にも201画素の差が現れた。物理マウスは動かしていない。[操作前後の画像](../results/virtual-devices/macos-input.jpg)・[入力と撮影](../results/virtual-devices/macos-input.json)

**失敗した条件。** 最初は既存 macOS runner の窓の表示だけを止めたところ、制御ポートが25秒以内に開かなかった。窓を透明度0で OS に登録する対照条件では描けた。最終版ではエンジンとビューの起動を明示し、透明な窓を OS に表示する必要もなくなった。開発途中の手動パッケージは3D用のシェーダーを欠いていたため、正式な Flutter ビルドで全3種を測り直した。[初期 runner の失敗と透明ウィンドウ対照](../results/virtual-devices/macos-startup-control.json)

## 固定の self が2体いて、片方が会話を移る場合

ロック中の Mac で、呼び出し元 A・B を別々の実描画プロセスに割り当てた。各端末の見えている窓は0。利用者端末も0。呼び出し元は実験ドライバが与え、道具の宛先は両方とも `self`。A から B の端末を指せないこともルーターで確認する。初回利用時に起動し、各端末内の処理だけを直列化した。

1. A は会話「one」の3D、B は会話「two」のWeb。2者から同時に版2への編集要求を送り、それぞれのPNGで緑を確認した。
2. A だけが「three」に移りウィジェットを編集、元の「one」へ戻った。A の保存版復元後の画像と、B の操作されていない画像は、それぞれ移動前との平均RGB差0。B の設計図も一致。
3. 移動前に発行して届くのを保留した操作を、移動後に配達した。別の会話にいるときと、元の会話に戻った後の両方で拒否できた。**A→B→A の往復では会話IDだけが再び一致する。** このため各端末で「今回その会話を開いた回」を内部的に区別した。Spirit が道具にセッションIDを渡す必要はない。
4. 2体が同じキャンバスの同じ保存版を開く条件では、元の版を条件に保存した。先に保存した側が勝ち、後から古い版をもとに保存した側は拒否され、下書きは残った。これは保存の競合の試験で、共同編集や製品の競合解決 UI は実装していない。

[2体の観測](../results/virtual-devices/two-spirits.json)・[ルーティング／遅延配達／保存の検証コード](../tools/virtual_device/two_spirits.py)

## あとから利用者の端末で開く

ロック中に保存した[版2の3ファイル](../results/virtual-devices/saved)を別の物理 Mac に転送。全ファイルの保存後に、通常の画面を持つ既存の lab アプリを空の状態から起動して `canvas_load` を使用した。3種類とも版2で、モデル用の撮影に加え OS から撮った実ウィンドウでも緑を確認した。保存ファイルは、透明ウィンドウ対照・最終版の表示なしウィンドウ・未ロックの Mac が生成したものの間でバイト一致した。[実端末の結果](../results/virtual-devices/macbook-reopen.json)・[再表示ドライバ](../tools/virtual_device/mac_viewer.py)

iPhone 18 Pro Max Simulator（iOS 27.2）でも、空のアプリを保存後に起動し、転送した同じファイルを読み取り専用の HTTP サーバーから1件ずつ取得した。配信バイトは保存元と SHA-256 が一致し、アプリから取り出した JSON 全体も一致した。3種類とも版2で、Web ページ自身も版2を報告。OS 画面とキャンバス撮影を同じ解像度にそろえた編集色の重なりは、2D 99.48%、Web 99.26%、3D 99.90%。ただし Mac の800×600からスマホの440×956へ移ると、3D立方体が画面の高さに占める割合は約37%から13%になった。**保存版は同じでも、どの画面サイズでプレビューするかには意味がある。** [画面3枚](../results/virtual-devices/reopened-on-phone.jpg)・[iOS の読込・画素](../results/virtual-devices/ios-reopen.json)・[縦横比の比較](../results/virtual-devices/cross-platform.json)

## 他の実行環境と限界

| 条件 | 確認できたこと |
|---|---|
| **Windows 11 実機（RTX 3080 Ti）、ログイン済み** | プロセス専用の Win32 デスクトップを作り、そこを指定して既存 lab アプリを起動。`SwitchDesktop` は使わず、利用者の入力デスクトップは前後とも `Default`。アプリの窓は専用側9件、利用者側0件。2DとWebView2を作成して両方の色を変更、3Dの箱は中心画素が (236,62,115)→(62,236,147) に変わった。2回の測定結果は同一。ロック中・ログアウト後・サービスの Session 0 は未検証。[実測](../results/virtual-devices/windows.json)・[起動・撮影手順](../tools/virtual_device/windows/private_desktop.py) |
| **Linux arm64 コンテナ、GUI セッションも GPU デバイスもなし** | 同じ Flutter エンジンのテスト用 embedder で2Dを描画。別コンテナでの復元も緑960・青5,184画素で PNG はバイト一致。Mesa lavapipe（ソフトウェア Vulkan）を用意すると、X11・Wayland なしで lab の WorldView・シェーダーを使う3Dの箱も描け、再起動後も同一PNG。これは本番配布用ランナーの実証ではない。再走時の Vulkan 3D は27,000画素中138画素で緑または青が1階調だけ異なり、箱の色領域は一致した。GPU 描画の合格判定には編集箇所の色・形を使う。通常の GTK runner は表示先なしで起動に失敗。専用 Xvfb とソフトウェアGLを使うと2D・3Dは通り、新しいXサーバー・プロセスでも同一PNG。いずれも現行の lab の依存には Linux 用 WebView バックエンドがなく、既存ページの完全なプレビューには別の実装が必要。[初回のPNG比較](../results/virtual-devices/linux-create-restore.json)・[再走時の画素比較](../results/virtual-devices/linux-repeat.txt) |
| **Android 13、専用 arm64 Emulator、ホストに窓なし** | `-no-window` の新品 AVD を起動し、ゲストの仮想画面を awake にして既存 Flutter APK を実行。SwiftShader と WebView 101 で2D・Web・3Dを同じキャンバスに描画。別プロセスで保存版を読み直し、2D 2,500・編集後のWeb 8,800・3D 3,844画素を再現した。さらに専用 AVD 2台を同時起動。Aで箱を編集、Bで仮想画面上のボタンを ADB 座標タップし、ページのカウント0→1・青→ピンクを確認した。Aだけを起こし直しても、BのDOM識別子・プロセス・全画像は不変。[単独](../results/virtual-devices/android-cold.json)・[同時実行と入力](../results/virtual-devices/android-dual.json) |

Android の「ホストのウィンドウが0」と「ゲスト画面がスリープ」は違う。同じ構成でゲストを Asleep にすると、DOM の更新は成功しても、撮影を要求したところ raster スレッドが SIGSEGV で終了した。3D入りとWebだけの双方で発生。この構成を採る場合はゲストの表示状態を維持し、画像を返せない状態を検出する必要がある。Android 実機や他の GPU での再現頻度は測っていない。[スリープ時の時系列](../results/virtual-devices/android-sleep.json)・[Linux／Android の詳しい手順](../tools/virtual_device/headless/README.md)

## 次の設計判断

- Mac のシステムノードに、必要なときだけ非表示の Flutter 描画プロセスを起こす方式は、2D・Web・3Dを実際の絵で確認できた。Windows なら専用デスクトップが候補になる。どちらも「ユーザー向けの画面を開く必要がない」条件で、ホスト OS のログインセッションは存在した。
- 1体に固定の1台で、今回の並行制作・会話移動は扱えた。製品では通常端末と同じ会話切替・保存処理を使い、端末を操作する Spirit の認可、遅延要求と出来事の世代確認、元の保存版の照合を組み合わせる。画面を閉じた後の保存に失敗した場合の回復も dev で確かめる。
- 今回はシグナリング、製品の Host の道具スキーマ、アセットの権限・公開通知・mBaaS、実際のユーザー操作の同時保存までを接続した実験ではない。システムノードと同じ物理 PC に置けることと、本番のプロセスや権限に組み込めることを分ける。実測は2体までで、多数同時のメモリ上限、長時間稼働、障害復旧、プロセスの配布・更新、音声・VRM を含むすべての要素は未検証。

## macOS での追試

Flutter 3.47.2／Dart 3.13.2。lab ディレクトリで `app` のソースを専用の作業コピーに用意する。準備スクリプトはそのコピーの runner と nib だけを変更する。

```sh
python3 tools/virtual_device/mac_prepare.py /absolute/path/to/app-copy
cd /absolute/path/to/app-copy
flutter pub get
flutter build macos --debug -t lib/virtual_device_probe.dart
```

lab ディレクトリに戻り、`VD_APP` に生成した `spirit_canvas.app` の絶対パスを設定する。出力ディレクトリには未使用の名前を選ぶ。

```sh
uv run --with pillow python tools/virtual_device/mac_render.py --app "$VD_APP" --out work/vd-author --share work/vd-saved
uv run --with pillow python tools/virtual_device/two_spirits.py --app "$VD_APP/Contents/MacOS/spirit_canvas" --out work/vd-pair
uv run --with pillow python tools/virtual_device/mac_tap.py --app "$VD_APP" --out work/vd-input
```

別の Mac はロック状態を変更せず、同じバンドルと `mac_render.py`・`macos_lock_check.py` を置いて `--app "$VD_APP" --out work/vd-lock --modes ordered-out` で試験できる。保存済みファイルを通常の Mac アプリで読む場合は `mac_viewer.py --app <通常のlabアプリ> --scenes <保存フォルダ> --out <未作成フォルダ>` を使う。iOS は[再読ドライバ](../tools/virtual_device/ios/reopen.py)を使い、専用 Simulator で起動した同じ Dart entrypoint に保存版の URL を渡す。Windows・Linux・Android の条件と手順は上表のリンク先。
