# 仮想端末を初めて呼ぶときと、WebRTC 接続後の応答時間

2026-12-04。[仮想端末の成立確認](2026-12-04-virtual-canvas-devices.md)で記録した141 ms は、起動済みの端末へのタップ要求から画像までを HTTP で1回測った値で、75 msの押下保持を含む。今回は遅延起動でどれだけ待つかを知るため、同じ内容の画面編集と撮影を、端末が停止中の状態と WebRTC 接続済みの状態で比較する。

**3役構成の結果。** Mac Studio（M4 Max）は起動要求から端末の WebRTC 接続完了まで中央値370 ms。編集後の新しい画像が届くまでは初回404〜558 ms、接続後30〜65 ms（各シーンの中央値）。同一マシンの3プロセスで測った。

## 計測条件

- Spirit 役は起動済みの Python（aiortc）、システムノード役は別の常駐 Python プロセス、仮想端末は macOS の Flutter release プロセス（flutter_webrtc）。800×600 の専用ビュー。利用者端末0台、ウィンドウ表示0。モデル呼び出しなし。
- 主試験では Spirit とシステムノードの管理用 WebRTC リンクを先に張り、端末停止中の状態照会で端末が起きないことを確認する。Spirit が管理リンクで用意を依頼した瞬間から計時し、システムノードが端末を起動する。ループバック HTTP で準備完了を観測してから SDP を交換し、ICE・DTLS・SCTP を経て ordered DataChannel が開くまでを測る。準備完了を管理リンクで返したら、Spirit と仮想端末が直接接続する。編集・撮影・画像転送は管理役を経由しない。同じ起動要求を再送すると同じ PID が返り、最後に管理役がプロセスを停止する。SDP は両側が候補を集め終わってから交換する。STUN/TURN サーバーを指定しない。編集命令、応答、PNG 本体はこの DataChannel を往復する。
- 2D の Flutter ウィジェット、WebView のページ、3D の立方体の3種。各プロセスの初回に編集→撮影し、そのまま同じチャネルで4回繰り返す。各画面を新規プロセス6個で測る。試行順は種類を巡回し、開始色を半数ずつ変え、毎回目印の色を反転する。
- ホスト側で一つの単調時計を使う。編集の応答と「新色のPNG全体がホストに届いた時刻」を別に記録する。古い画面・不足した撮影は成功に数えず、正しい画像を待った時間を含める。画素検証と証拠画像の書き出しは最終到着の時刻より後。停止中からの値にコンパイル、パッケージのインストール、ホスト OS の起動は含まない。OS のファイルキャッシュを消す操作も行っていない。

## シーン別の結果

M4 Max（画面ロック中）と M1 Max（MacBook Pro）それぞれで、3役すべてをその1台の中の別プロセスに置いた。管理と道具の両リンクとも直接接続（host→host）、macOS 27.2.1、Flutter 3.47.2 release。各機種で初回18件＋接続後72件が完了。単位は ms。差は初回値からその起動内の4回の中央値を引き、6起動分の差の中央値を取った。

| 機種 | シーン | 初回の編集応答 | 初回の最新画像（中央値・範囲） | 接続後の編集応答 | 接続後の最新画像（中央値・範囲） | 初回の上乗せ |
|---|---|---:|---:|---:|---:|---:|
| M4 Max | 2D | 370.1 | 404（402〜411） | 0.33 | 30（18〜37） | 374 |
| M4 Max | WebView | 371.1 | 558（556〜577） | 0.35 | 65（61〜68） | 493 |
| M4 Max | 3Dの立方体 | 370.5 | 481（455〜490） | 0.30 | 30（27〜33） | 451 |
| M1 Max | 2D | 498.8 | 541（487〜637） | 0.98 | 34（28〜45） | 509 |
| M1 Max | WebView | 454.5 | 755（733〜798） | 0.78 | 87（44〜99） | 666 |
| M1 Max | 3Dの立方体 | 460.5 | 590（543〜692） | 0.89 | 29（28〜38） | 561 |

[3役の全試行（M4 Max）](../results/virtual-latency/m4-three-roles.json)・[同（M1 Max）](../results/virtual-latency/m1-three-roles.json)。全18起動の中央値で、M4 Max の管理要求→端末準備完了の返事は155 ms、そこから接続完了までは215 ms。M1 Max はそれぞれ270 ms、185 ms。接続後の単純な編集の応答は両機種とも各シーン中央値1 ms以内で、その後に描画、WebView 合成、PNG 転送が続く。M4 Max の WebView は反復24件すべてで、正しい色の画像が届く前に撮影をやり直した。最初の PNG 到着で計時を止めると、短く見積もる。

## 対照試験

同じバイナリで、Spirit 役が自分で端末を起こして WebRTC を張る2役の対照も測った。M4 Max の初回の最新画像は2D 403 ms、Web 558 ms、3D 471 ms（中央値）。M1 Max は499・776・574 ms。各シーン6回であり、2役と3役の値の差をそのまま管理役の追加コストとみなさない。[M4 の実測](../results/virtual-latency/m4-direct-rtc.json)・[M1 の実測](../results/virtual-latency/m1-direct-rtc.json)

M1 Max のローカル HTTP だけの対照では、同じ順で初回307・583・385 ms、接続後33・79・29 msだった。[HTTP 対照実測](../results/virtual-latency/m1-direct-http.json)

## 適用範囲と再現

管理リンクとシステムノードが利用可能な時点から計時した。マシンをまたぐ LAN・WAN、TURN 中継、製品のシグナリング・認証・名簿反映、システムノードのアセットを経由した画像取得、複雑な HTML や VRM は含まない。PNG は小さな試験シーンをチャネル上の JSON に含めて送る。初回はプロセスがない状態で、OS 起動直後・多数同時起動・高負荷時の保証値ではない。

[macOS の準備手順](2026-12-04-virtual-canvas-devices.md)で用意した作業コピーにこの版の Dart entrypoint を入れ、flutter build macos --release -t lib/virtual_device_probe.dart でビルドする。lab ディレクトリから生成したバンドルの絶対パスと新規出力ディレクトリを指定する。

```sh
uv run tools/virtual_device/latency_three_roles.py --app "$VD_APP" --out work/latency-three
uv run tools/virtual_device/latency_rtc.py --app "$VD_APP" --out work/latency-two
uv run --with pillow python tools/virtual_device/latency_direct.py --app "$VD_APP" --out work/latency-http
```

[3役の計測](../tools/virtual_device/latency_three_roles.py)・[管理役](../tools/virtual_device/latency_manager.py)・[RTC 側の計測](../tools/virtual_device/latency_rtc.py)・[Flutter 側](../app/lib/virtual_device_probe.dart)
