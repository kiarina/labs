# Spirit-written JavaScript off the UI isolate with a time limit: flutter_js 0.8.7 (JavaScriptCore) and qjs 0.2.3 (QuickJS-ng) in a worker isolate

AI のエージェントが書いた JavaScript を、Flutter のアプリの中で動かすときの話です。
[キャンバスの lab](../../11/26/spirit-canvas/README.md)（Part 2）では、`flutter_js` 0.8.7 の 1 つの JavaScript の文脈を UI と同じ isolate で同期に動かしていて、
`while (true) {}` を書かれるとアプリ全体が固まる穴が残っていました。この lab は、**スクリプトを別の isolate で動かし、実行時間の上限で止める**形が成り立つかを確かめます（2026-12-03）。

## Purpose

1. `flutter_js` 0.8.7 の実行環境を、UI とは別の isolate の中で作って動かせるか
2. 別の isolate で `while (true) {}` が回っている間、UI の isolate は固まらないか
3. 走っているスクリプトを実行時間の上限（250 ms・1 秒）で止められるか。止め方は 3 つ試す: (a) エンジンの中断の口、(b) `Isolate.kill`、(c) 別プロセス。止めた後すぐ続けられるか
4. 別の isolate にすると、スクリプトからアプリへは同期で返せない。スクリプト側が状態の写しを持ち、アプリへは変更を片道で送る形にしたとき、押されてからアプリの状態が変わるまでの遅れと、流せる量
5. `flutter_js` でだめな点があれば、代わりを 1 つ実際に試す

評価の方法: macOS のリリースビルドのアプリが実験を自分で流し、JSON に書きます（`results/macos/`）。UI が動いているかは、UI の isolate のフレームの数と 10 ms のタイマーの回数・最大の間隔で見ます。
時間は `Stopwatch`、メモリは RSS と macOS の physical footprint、CPU は `getrusage` です。

## Answer

- **1. 動かせる。** `flutter_js`（macOS は JavaScriptCore）も `qjs`（QuickJS-ng）も、`Isolate.spawn` した isolate の中で作れ、同期のホスト関数・Promise・async・50 ms の tick のタイマーが動いた。
  isolate を起こして最初の結果が返るまで、中央値 0.71 ms（flutter_js）・0.21 ms（qjs）
- **2. 固まらない。** 別の isolate で `while (true) {}` が 2.5 秒回っている間、UI は 3 秒で 360〜361 フレーム（何もしないときと同じ）、フレームの最大の間隔 8.6〜9.0 ms。
  同じ isolate で 1 秒回すと、フレームもタイマーも 1.0 秒止まった
- **3a. エンジンの上限で止められるが、flutter_js は口を出していない。**
  - JavaScriptCore は `JSContextGroupSetExecutionTimeLimit` を FFI で直に呼ぶと止まった。ただし非公開ヘッダの関数で、止まるのは上限より遅れ（250 ms → 253〜267 ms、別の回では 335〜453 ms）、
    止まったことが `flutter_js` の結果からは分からず（`null` が返るだけ）、**正規表現の中は止まらなかった**（250 ms の上限で 1.9 秒）
  - `flutter_js` の QuickJS（Android）は、作るときの `timeout` が**効かなかった**（emulator で `while (true) {}` が 10 秒たっても止まらない）
  - `qjs` は `setDeadline` で 250.1 ms・1000.1 ms ちょうどに止まり、エラー（`interrupted`）として返り、正規表現の中も止まった
- **3b. `Isolate.kill` だけでは止まらない。** スクリプトが回っている isolate を kill しても終わらず（3 秒待って終了の知らせなし）、1 コアを使い続けた。
  `qjs` は UI の isolate から `interruptHandle.requestInterrupt()` を呼ぶと 0.4 ms で終わった。JavaScriptCore には後から止める手がなかった（アプリを終えるまで回り続ける）。
  kill で落とした isolate のエンジンのメモリは、どちらも丸ごと残った（16 MB を持つ 30 個で +468 MB / +449 MB）
- **3c. 別プロセスは desktop でしか使えない。** macOS の `jsc` で、起こして最初の結果まで 13.5 ms、SIGKILL から終了まで 0.8 ms。iOS では子プロセスを起こせないので採れない
- **止めた後:** 同じ文脈で次の呼び出しが 0.05 ms で返り、グローバルの値も残る。ただし `qjs` は、止めた Promise の連鎖がキューに残って次の呼び出しも上限まで回ることがあった（3 回中 1 回）。止めたら実行環境を作り直すのが安全で、作り直しは 0.2〜0.7 ms
- **4. 片道のメッセージの遅れは 0.03〜0.05 ms。** 押してからアプリの状態が変わるまで、同じ isolate の同期は中央値 0.004〜0.005 ms、別の isolate は 0.031〜0.041 ms（最大 3.8 ms）。1 フレーム（8.3 ms）に比べて無視できる。
  スクリプトから 1 件ずつ送って毎秒 11.6〜13.5 万件、1 回のハンドラぶんをまとめると毎秒 49〜59 万件の変更。どちらも UI は 120 fps のまま
- **5. `qjs` 0.2.3 が代わりになる。** Dart だけのパッケージ（build hook が QuickJS-ng を入れる）で、上限・別の isolate からの中断・メモリの上限を持つ。macOS と Android の emulator で動いた。
  Android では、スタックの上限を自分で小さく指定しないと、無限の再帰でアプリが落ちた（既定と 256 KB で SIGSEGV、64 KB でエラーとして返った）

## 構成

```text
app/lib/
  main.dart         最小の画面（回る輪と記録）。LAB_RUN の実験を順に流して JSON を書く
  engine.dart       2 つのエンジンを同じ形で包む。スクリプトが見る sg（状態の写し・on・every）。JavaScriptCore の上限の FFI
  worker.dart       スクリプトの isolate と、アプリ側の窓口（メッセージは素のリスト）
  experiments.dart  実験
  meter.dart        フレームとタイマーの記録、CPU 時間、physical footprint
results/macos/            mise run measure の出力
results/android-emulator/ Android の emulator の記録
```

スクリプトとアプリの間:

```text
アプリ（UI の isolate）                     スクリプトの isolate
  ['eval', id, code, limitMs]  ─────────▶  上限を掛けて実行（sg.set は JS の中の状態の写しを変える）
  状態の写しに反映             ◀─────────  ['changes', id, [[key, value], ...]]   まとめる形（1 回の呼び出しで 1 通）
                               ◀─────────  ['set', key, value]                    1 件ずつの形
                               ◀─────────  ['done', id, ok, text, micros]
```

スクリプトからアプリへ値を聞く口は無く、`sg.get` は isolate の中の写しを読みます。50 ms ごとのタイマーは、スクリプトの isolate の中の `Timer` が `__sg.tick` を呼びます。

## 条件

- MacBook Pro（Apple M1 Max、64 GB）、macOS 27.2.1、内蔵ディスプレイ 120 Hz。Xcode 27.2
- Flutter 3.47.2（Dart 3.13.2）、`flutter build macos --release`。サンドボックスは切った（結果のファイルと `jsc` の起動のため）
- `flutter_js` 0.8.7、`qjs` 0.2.3（QuickJS-ng。build hook は、パッケージに書かれた SHA-256 と合う配布済みの dylib を GitHub の release から取る。無ければ C のソースから作る。この計測は取ってきた dylib）、`ffi` 2.2.0
- Android: emulator（Android 13、arm64、`-no-window`）、`flutter build apk --release`
- 各実験は別のプロセスで流す（回り続けるスレッドを残す実験があるため）。回数は表に書く。1 回の `mise run measure` の結果で、同じ計測を 3 回流してほぼ同じ値だった（違ったところは本文に書く）

## 結果（macOS）

値は「中央値 [最小–最大]」、単位は ms。

### 1. 別の isolate で動くか（`basic.json`）

| | flutter_js（JavaScriptCore） | qjs（QuickJS-ng） |
| --- | ---: | ---: |
| `Isolate.spawn` から、エンジンと前置きのスクリプトの用意まで（n=20） | 0.66 [0.59–1.12] | 0.18 [0.16–0.28] |
| うち isolate の中でのエンジンの用意 | 0.59 [0.53–1.00] | 0.12 [0.11–0.18] |
| `Isolate.spawn` から最初の結果（`1+2`）まで | 0.71 [0.63–1.18] | 0.21 [0.19–0.32] |
| UI の isolate で作って最初の結果まで | 0.28 [0.25–0.69] | 0.10 [0.10–0.11] |
| `fib(27)`（n=5、isolate の中の時間） | 17.6 [15.9–28.9] | 18.2 [16.3–31.1] |

- どちらも、同期で値を返すホスト関数、ハンドラ、`Promise.then`、`async`/`await`、50 ms の tick で進むタイマー、構文エラー・例外の文が、別の isolate で期待どおりに動いた
- `new Date().getTimezoneOffset()` は、どちらも Dart と同じ -540（JST）
- **`flutter_js` は、1 つの isolate に実行環境を 2 つ作ると、どちらのスクリプトのホスト呼び出しも後から作ったほうに届いた**（`a_asks: B`）。JavaScriptCore の側の `sendMessage` の受け口が static 1 つのため（ソースで確認）。`qjs` は分かれた
- `fib(27)` はほぼ同じ速さだった。このビルドは JIT の entitlement を付けていない。JavaScriptCore の JIT が動いていたかは確かめていない

### 2. UI が固まらないか（`block-*.json`）

3 秒の窓を 3 回ずつ。フレームの数 / フレームの最大の間隔 / 10 ms のタイマーの最大の間隔。

| | flutter_js | qjs |
| --- | --- | --- |
| 何もしない | 360〜361 / 9.1〜12.6 / 12.8〜19.7 | 360〜361 / 9.1〜9.4 / 12.6〜13.6 |
| UI の isolate で 1 秒回るスクリプト | 238〜242 / 1002〜1030 / 1000〜1029 | 238〜242 / 1001〜1029 / 1002〜1032 |
| 別の isolate で `while (true) {}`（上限 2.5 秒） | 360〜361 / 8.7〜9.0 / 12.1〜13.8 | 360〜361 / 8.6〜9.0 / 12.1〜12.2 |

### 3a. エンジンの上限（`limit.json`、`variants-*.json`）

`while (true) {}` を上限つきで 10 回ずつ。アプリが送ってから返事を受けるまで。

| | flutter_js（JavaScriptCore + FFI） | qjs（`setDeadline`） |
| --- | ---: | ---: |
| 上限 250 ms | 265.9 [253.0–266.6] | 250.1 [250.1–250.8] |
| 上限 1000 ms | 1036.0 [1002.4–1047.7] | 1000.1 [1000.1–1000.2] |
| 止まったスクリプトの返事 | `null`（エラーにならない） | `InternalError: interrupted`（例外） |
| 同じ文脈での次の呼び出し（`keep + 1` → 42） | 0.045 [0.040–0.115] | 0.046 [0.044–0.076] |
| 普通の呼び出し、上限あり / なし（n=100、isolate の中） | 0.004 / 0.004 | 0.003 / 0.003 |
| 上限 250 ms で、100 ms かかる呼び出しを 20 回 | 20 回とも完走 | 20 回とも完走 |

- 上限は呼び出しごとに効く（積み上がらない）。上限を掛ける手間は測れないほど小さい
- **JavaScriptCore の遅れは回によって違った。** 上の計測の前に、同じプロセスで別の実験（UI の isolate にも実行環境を作る）を流した後の回では、250 ms → 449 [335–453] ms、1000 ms → 1601 [1527–1900] ms だった
  （`earlier-run-block-limit.json`）。原因は調べていない

上限 250 ms をすり抜けようとする書き方（各 3 回、毎回新しい isolate）。止まるまでの時間:

| 書き方 | flutter_js（JavaScriptCore） | qjs |
| --- | --- | --- |
| `try { while(true){} } catch (e) { while(true){} }` | 251〜263 | 250〜251 |
| `try { while(true){} } finally { sg.set(...) }` | 251〜262（finally は走らない） | 250（finally は走らない） |
| イベントのハンドラの中の無限ループ | 254〜257 | 250 |
| ホスト関数を呼び続けるループ | 253〜264 | 250〜255 |
| 無限の再帰 | 0.5〜0.6（スタックあふれのエラー） | 0.1〜0.2（同） |
| Promise の無限の連鎖 | 254〜259 | 250〜251 |
| `async` の中の `while (true) { await null }` | 251〜253 | 250 |
| 後戻りが爆発する正規表現（`/(a+)+$/` と `a` 26 個 + `!`） | **1911〜1914（止まらない）** | 250 |
| 配列を足し続ける（メモリの上限 64 MB） | 流していない（上限の口が無い） | 34〜36 で `out of memory` |

- どの場合も、次の呼び出しは同じ文脈で通った（0.04〜0.19 ms。`qjs` のホスト関数のループの後だけ 2.3〜2.6 ms）
- **`qjs` の Promise の連鎖は、3 回中 1 回、次の呼び出しも 250 ms かかった**（残ったジョブが次の回で回り、また上限で止まった）。次の呼び出しの時間を記録した 2 回の計測の両方で、3 回中 1 回出た
- JavaScriptCore の正規表現は、終わるまで待たされてから `null` が返った。`a` を増やせば待つ時間は倍々に伸びる（解釈）

### 3b. `Isolate.kill`（`kill.json`、`kill_busy-*.json`）

| | flutter_js | qjs |
| --- | ---: | ---: |
| 何もしていない isolate を kill して終了の知らせまで（n=10） | 0.08 [0.05–0.17] | 0.08 [0.07–0.16] |
| 上限 250 ms の無限ループに入って 20 ms 後に kill（n=10） | 232 [230–235] | 229 [228–230] |
| 上限なしの無限ループ中に kill（1 回） | 3 秒待って終わらず | 3 秒待って終わらず |
| その後の 1 秒のプロセスの CPU 時間 | 1.05 秒 | 1.05 秒 |
| その間の UI | 120 fps、最大の間隔 8.5 ms | 120 fps、8.5 ms |
| 後から止める | 別の isolate から上限を掛ける呼び出しが 3 秒返らず、止まらない | `requestInterrupt()` の 0.4 ms 後に isolate が終了、CPU は 0.25 秒へ |

- kill は、エンジンが Dart に戻ったときにしか効かない。上限と組むと、上限で戻った時点で isolate が終わる
- JavaScriptCore で後から上限を掛ける呼び出しは、UI の isolate からは試していない（返らないので UI が固まる）

メモリ（MB、RSS / physical footprint）。isolate 1 つが 16 MB の `Float64Array` を持つ。30 個ずつ、同じプロセスで続けて:

| | flutter_js | qjs（続けて同じプロセス） |
| --- | ---: | ---: |
| はじめ | 130 / 97 | 636 / 570 |
| エンジンを片付けてから終わらせた 30 個の後 | 148 / 99 | 653 / 587 |
| 片付けずに kill した 30 個の後 | 616 / 567 | 1102 / 1036 |
| もう一度、片付けて終わらせた 30 個の後 | 633 / 567 | 1117 / 1051 |

kill だけで落とすと、エンジンが持っていたメモリは 30 個ぶん（480 MB）がほぼそのまま残り、後から戻らなかった。

### 3c. 別プロセス（`process.json`）

macOS に入っている `jsc` を `Process.start` で起こした（n=10）: 起動 2.0 [1.8–9.4]、SIGKILL から終了まで 0.83 [0.78–0.93]、新しいプロセスで `print(1+2)` の結果まで 13.5 [13.3–14.8]。
アプリとのやり取り（パイプ）の遅れは測っていない。

### 4. 片道のメッセージの遅れと量（`latency-*.json`）

ハンドラは `sg.set('n', sg.get('n') + v)`。押してからアプリの側の状態が変わるまで（n=1000、1 件ずつ待つ。上限 250 ms を毎回掛ける）。

| | flutter_js | qjs |
| --- | ---: | ---: |
| 同じ isolate で同期（前の lab の形） | 0.004 [0.004–0.614] | 0.005 [0.005–0.576] |
| 別の isolate、変更をまとめて 1 通 | 0.041 [0.028–0.982] | 0.036 [0.027–0.240] |
| 別の isolate、変更を 1 件ずつ | 0.036 [0.021–0.178] | 0.031 [0.025–3.773] |

| 量（各 1 回） | flutter_js | qjs |
| --- | --- | --- |
| アプリから 1 万件のイベントを一度に送り、全部の返事まで | 130 ms（毎秒 7.7 万件）、UI は最大 96 ms 止まる | 123 ms（毎秒 8.1 万件）、最大 117 ms |
| 同、1 件ずつの形 | 143 ms（毎秒 7.0 万件）、最大 113 ms | 136 ms（毎秒 7.4 万件）、最大 136 ms |
| 1 回のハンドラで `sg.set` を 10 万回、1 件ずつ送る | 865 ms（毎秒 11.6 万件）、UI は 120 fps・最大 8.4 ms | 743 ms（毎秒 13.5 万件）、120 fps・8.5 ms |
| 同、まとめて 1 通 | 203 ms（毎秒 49 万件）、最大 8.8 ms | 169 ms（毎秒 59 万件）、最大 8.6 ms |

- 前の lab の「4〜9 ms」は、検証用の HTTP の口から押して状態を読むまでの時間で、ほとんどが HTTP の往復だった（解釈）。同じ isolate の同期そのものは 0.005 ms、isolate をまたぐと 0.03〜0.05 ms 増える
- この数字は「アプリの状態が変わるまで」で、描画は含まない。どちらの形でも、画面に出るのは次のフレーム（120 Hz で最大 8.3 ms 先）
- 1 万件を一度に送ると UI が約 0.1 秒止まった。送る側の UI の isolate が、1 万通の送信と 2 万通の返事の処理で埋まるため（解釈）。スクリプトの側から 10 万通が来るぶんには止まらなかった

## 結果（Android の emulator）

`results/android-emulator/`。emulator なので時間は参考です。

- **`flutter_js`（QuickJS）も `qjs` も、別の isolate で動いた**（`1+2`、同期のホスト関数、Promise、async、タイマー、時間帯 -540）。`flutter_js` の QuickJS は、1 つの isolate に 2 つ作ってもホスト呼び出しが分かれた
- **`flutter_js` の `QuickJsRuntime2(timeout: 250)` は効かなかった。** `while (true) {}` が 10 秒たっても返らず、kill しても isolate は終わらなかった。
  同じことを別の書き方で 3 回流した後、アプリが SIGSEGV で落ちた（FFI の callback の中）。
  `getJavascriptRuntime()` は `timeout` を渡す引数を持たないので、試すには `QuickJsRuntime2` を直に作る必要がある
- **`qjs` の上限は効いた**（250.4〜263.5 ms で止まり、正規表現も 250.7 ms、メモリの上限も働いた）
- **`qjs` は、無限の再帰でアプリが落ちた**（既定のスタックの上限と、`maxStackSize: 256 KB` で SIGSEGV。backtrace は `libqjs_dart.so` の同じ関数の繰り返し）。**`maxStackSize: 64 KB` にすると、0.6 ms で `Maximum call stack size exceeded` が返った。**
  macOS では既定のままエラーで返っていた。isolate のスレッドのスタックが小さいため、と見ている（確かめていない）

## ソースを読んで分かったこと（動かしていない）

- **`flutter_js` 0.8.7 は、中断の口をどの OS でも出していない。** JavaScriptCore の束ね（`lib/javascriptcore/`）に `JSContextGroupSetExecutionTimeLimit` は無い。
  QuickJS の側は `jsNewRuntime(callback, timeout)` に `timeout` を渡すだけで、後から変える口も、別のスレッドから止める口も無い
- Android の QuickJS の本体は、jitpack の `fastdev-jsruntimes-quickjs` 0.3.6 の配布済みの `.so`（ソースは同梱されていない）。逆アセンブルすると、`jsNewRuntime` は `JS_SetInterruptHandler` を呼び、`js_interrupt_handler` は `clock()` を呼んで 1000 と掛け合わせて比べている。
  口はあるのに上の結果では止まらなかった。理由は分かっていない
- Windows の QuickJS は配布済みの `quickjs_c_bridge.dll`。同じ Dart の束ねを通るので、`timeout` が効くかどうかは**未確認**
- pub.dev のほかの候補（読んだだけ）:

| パッケージ | エンジン | 対応 OS | 上限の口 |
| --- | --- | --- | --- |
| [qjs](https://pub.dev/packages/qjs) 0.2.3 | QuickJS-ng | Dart の build hook（macOS・iOS・Android・Windows・Linux の配布物とソース） | `setDeadline`、別の isolate からの `interruptHandle`、`memoryLimit`、`maxStackSize` |
| [quickjs_engine](https://pub.dev/packages/quickjs_engine) 0.1.7 | QuickJS-NG（`flutter_js` と同じ API） | iOS・Android・macOS・Windows・Linux | Dart は `timeout` を渡すが、同梱の C++ の `jsNewRuntime(channel)` は受け取っていない |
| [flutter_qjs_next](https://pub.dev/packages/flutter_qjs_next) 1.5.2 | QuickJS | 同上 | `timeout`（作るとき） |
| [jsf](https://pub.dev/packages/jsf) 1.2.1 | QuickJS | 同上 + web・OHOS | `timeout`（作るとき） |
| [fjs](https://pub.dev/packages/fjs) 3.3.2 | QuickJS（Rust、flutter_rust_bridge） | iOS・Android・macOS・Windows・Linux | あり（詳しくは読んでいない） |

- `qjs` の QuickJS-ng は、Windows では `timezoneapi.h`、ほかは `localtime_r` で時間帯を引く（ソース）。前の lab で出た「Windows の QuickJS だけ `Date` が UTC になる」が直るかは、Windows で動かしていないので**未確認**
- QuickJS は解釈実行だけなので、iOS で JIT が無くても動く。iOS では動かしていない

## 製品への勧め

- **エンジンは全 OS で `qjs`（QuickJS-ng）にそろえる。** 上限・別の isolate からの中断・メモリの上限が最初からあり、止まったことが例外で分かり、正規表現の中も止まる。
  `flutter_js` は、macOS・iOS では非公開の関数を FFI で呼ぶことになり（App Store の審査で通るかは未確認）、正規表現が止まらず、Android では上限が効かなかった
- **止め方は 2 段。** 呼び出しごとに `setDeadline`（1 段目）。それでも返らないときのために、アプリの側で時計を持ち、`interruptHandle.requestInterrupt()` を呼ぶ（2 段目）。`Isolate.kill` は片付けにだけ使い、止める手段にしない
- **上限で止まったら、その実行環境は捨てて作り直す**（0.2 ms）。残ったジョブが次の回を食うことがあるため。捨てるときは isolate の中で `release()` してから終わらせる（kill だけだとメモリが残る）
- **スクリプトとアプリの間は片道のメッセージ。** 状態の写しをスクリプトの isolate に持ち、変更は 1 回の呼び出しぶんをまとめて 1 通で送る。遅れは 0.04 ms で、同期の形にこだわる理由は無い
- **`JSRuntimeConfig` で `memoryLimit` と `maxStackSize` を必ず指定する**（Android は 64 KB で確かめた。256 KB では落ちた）
- アプリからスクリプトへ一度に大量のイベントを送らない（1 万件で UI が 0.1 秒止まった）

## 未確認・制約

- iOS と Windows では動かしていない（`qjs` の build hook が通るか、上限・スタック・時間帯）。Android は emulator だけで、実機では動かしていない
- Android の `qjs` で安全なスタックの上限の境目（64 KB は通り、256 KB は落ちた。その間は見ていない）と、isolate のスレッドのスタックの大きさ
- JavaScriptCore の上限の遅れが回によって違う理由。`flutter_js` の Android の `timeout` が効かない理由
- `JSContextGroupSetExecutionTimeLimit` を使ったアプリが App Store の審査を通るか
- JavaScriptCore のメモリの食いつぶし（上限の口が無いので流していない）
- `qjs` は 0.2 系で、公開から日が浅い。長く動かしたときの安定は見ていない
- ハンドラの遅れは「アプリの状態が変わるまで」で、画面に出るまでは測っていない
- **フレームの計測は、起動から約 25 秒までしか当てにならなかった。** 1 つのプロセスで実験を続けて流すと、起動の約 29 秒後からフレームが 5 fps に落ち、戻らなかった（何もしていないときも。10 ms のタイマーは止まらない）。2 回とも同じところで起きた。
  原因は分かっていない（窓が前面にない・隠れているときの間引きかもしれない）。そのため、フレームを数える実験はエンジンごとに別の短いプロセスで流している
  追記（2026-12-04）: 同じ機（MacBook Pro（M1 Max）、macOS 27.2.1）で、[spirit-canvas](../../../11/26/spirit-canvas/README.md) のアプリを窓を前面に出さずに起こすと約 30 秒後から 4.7〜4.9 fps に落ちて戻らず、引数 `-NSAppSleepDisabled YES` を付けて起こすと 70 秒まで 119〜121 fps のままだった（各 1 回）。ここの落ち方も macOS の App Nap（前面に無い・見えていないアプリの描画とタイマーを間引く）だと見ている（この lab のアプリでは確かめていない）。窓が前に無い状態でフレームを数えるなら、アプリを `-NSAppSleepDisabled YES` を付けて起こす

## 再現

```sh
mise run            # flutter analyze
mise run build      # flutter build macos --release
mise run measure    # 全部の実験（アプリの窓が 12 回開く。約 4 分）→ results/macos/*.json
```

1 つだけ流すとき:

```sh
LAB_RUN=limit:qjs LAB_OUT=out.json \
  app/build/macos/Build/Products/Release/js_isolate_lab.app/Contents/MacOS/js_isolate_lab
```

実験の名前は `basic`・`block`・`limit`・`variants`・`kill`・`latency`・`process`・`kill_busy`・`quickjs_bridge`、エンジンは `flutter_js`・`qjs`。
`kill_busy:flutter_js` は止められないスレッドを残すので、必ず単独のプロセスで流します。

Android（環境変数が渡せないので、ビルドのときに決める。結果は logcat の `[lab-result]` の行）:

```sh
cd app
flutter build apk --release --target-platform android-arm64 \
  --dart-define=QJS_STACK=65536 --dart-define=LAB_RUN=basic:qjs,variants:qjs
```

`app/android/gradle.properties` の `kotlin.jvm.target.validation.mode=warning` は、`flutter_js` 0.8.7 の Kotlin（JVM 1.8）と Java（11）の食い違いで build が止まるのを通すためです。
