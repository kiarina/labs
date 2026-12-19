# Starting a child process from a large Dart process on macOS without stopping the UI: dart:io `Process.run` (fork) vs `posix_spawn` through dart:ffi

大きくなった Flutter のデスクトップアプリ（常駐メモリ約 12 GB）で、設定のページを開くたびに画面がワンテンポ遅れて切り替わっていました。
ページを開くと、外のコマンド（Python の診断）を `Process.run` で起こしていたためです。調べると、UI の isolate が止まっていた場所は次の 2 つでした（2026-12-19）。

- `Process.run` を UI の isolate で呼ぶと、`_ProcessImpl._startNative` が 1 回あたり約 70 ms 止まる。dart:io は macOS で `fork()` を使い、呼んだスレッドが fork の終わりを待つ
- **別の isolate から呼んでも止まる。** UI のスレッドのネイティブのスタックは `malloc` → `_xzm_fork_lock_wait` で、別のスレッドの `__fork` が終わるのを待っていた。
  macOS の libmalloc は fork の間、プロセス全体の malloc を止める。Flutter のエンジンと Dart の VM は malloc を絶えず呼ぶので、UI も止まる

この lab は、`fork` の代わりに `posix_spawn(2)` を dart:ffi から呼べば止まらないかを確かめます。

> **Dart 3.14.0 から、dart:io 自身が macOS で `posix_spawn` を使います**（dart-lang/sdk 0171629a54「[vm, io] Use posix_spawn on Mac.」、理由の筆頭は fork のオーバーヘッド。CHANGELOG の 3.14.0 の dart:io）。
> この lab は Dart 3.13.2 で測っていて、上の 2 つは 3.13 までの話です。3.14 以降は SDK を上げれば `Process.run` のままで済むはずです（この lab では 3.14 を測っていません）。
> 同じ変更で、dart:io は自分が起こしていない子を回収しなくなりました。下の 3. の手当て（sh を挟む）は 3.13 までのためのものです。
> また、実行ファイルの検索に子ではなく親の `PATH` を使うようになったので、実行ファイルは絶対パスで渡すのが安全です。

## Purpose

1. dart:ffi から `posix_spawn` で子プロセスを起こし、標準出力と終了コードを受け取れるか
2. プロセスが大きく fork が遅いとき、`Process.run` を main の isolate で呼ぶ・別の isolate で呼ぶ・`posix_spawn` を main で呼ぶ、の 3 つで、main の isolate はどれだけ止まるか
3. dart:io が自分の子を回収する仕組みと、`posix_spawn` で起こした子がぶつからないか

評価の方法: Dart の CLI（`bin/lab.dart`）が、`mmap` で多数の領域を作ってプロセスを大きくしてから、`/bin/sh -c 'printf "%s" "$LAB"; exit 3'` を各方法で 20 回ずつ起こします。
main の isolate では 1 ms ごとのタイマーが毎回 `malloc` と `free` を呼び（エンジンと VM の代わり）、子を起こし始めてから終わるまでの**タイマーの最大の間隔**を、main が止まった長さとして記録します。
タイマーの刻みは 1 ms なので、1 ms 前後は止まっていないのと同じです。

## Answer

- **1. 受け取れる。** `posix_spawn_file_actions_addopen` で 0 を `/dev/null`、1・2 を一時ファイルへ向け、`POSIX_SPAWN_CLOEXEC_DEFAULT` でほかの記述子を渡さずに起こした。
  標準出力も終了コード（3）も、全 60 回で正しく返った。`posix_spawn` の呼び出しは中央値 0.8〜1.0 ms（main の isolate で同期に呼んでよい長さ）。
  終わりは `waitpid(WNOHANG)` を 5 ms ごとに見る
- **2. `posix_spawn` だけが止まらない。** 領域を 12 万（4.1 GB）にすると、fork 1 回が約 60 ms になり、アプリで見た長さに近づいた。

  | 条件 | `Process.run` を main で | `Process.run` を別の isolate で | `posix_spawn` を main で |
  |---|---|---|---|
  | 0.18 GB（何もしない） | 4.6 ms（最大 12.8） | 4.8 ms（5.3） | 1.3 ms（7.8） |
  | 1 MB × 1 万 = 10.7 GB | 10.1 ms（46.6） | 6.2 ms（7.0） | 1.3 ms（7.3） |
  | 32 KB × 12 万 = 4.1 GB | **61.6 ms（150.2）** | **30.4 ms（31.4）** | **1.2 ms（5.5）** |

  main の isolate が止まった長さの中央値（括弧は 20 回の最大）。別の isolate で fork しても、main は fork の時間の約半分止まった（malloc の fork の錠を待つ）。
  fork の長さは常駐メモリの量ではなく領域の数で伸びた（10.7 GB でも 1 万の領域なら 10 ms）
- **3. ぶつかる。そのままでは終了コードが取れない。** dart:io は自分の `Process` が 1 つでも動いている間、子を誰のものか区別せずに回収する。
  `/bin/sleep 2` を `Process.start` で動かしている間に `posix_spawn` で起こすと、`waitpid` が `ECHILD` を返し、終了コードが分からなかった。
  **間に `/bin/sh` を挟み、終了コードを記述子 3 のファイルへ書かせる**（`"$@" 3>&-; echo $? >&3`）と、dart:io が回収しても 3 が返った。子が終わったかは、`ECHILD` の後 `kill(pid, 0)` が `ESRCH` になるまで待って知る

使うときの形は `bin/spawn.dart` の `spawnRun` です（macOS だけ。定数は macOS の値）。

## 確かめていないこと

- Flutter のアプリの中では流していない。この lab は Dart の CLI で、領域の数を増やして fork を遅くした。アプリで fork が遅い理由（領域は約 1 万で、この lab の 12 万より少ない）は分けていない
- Linux。`posix_spawn` は glibc では `vfork` 相当で同じく速いはずだが、定数と `__error` が違う。Windows には fork が無く、この問題が無い
- 子へ標準入力を流し込む形（パイプ）。この lab は入力を `/dev/null` にし、出力をファイルで受けた

## 構成

- `bin/spawn.dart` — `posix_spawn` で起こして待つ `spawnRun`
- `bin/lab.dart` — プロセスを大きくし、3 つの方法を比べる
- `results/*.json` — 各回の値と集計

## Run

```bash
mise run measure   # 最大で約 10 GB のメモリを使う
mise run check
```

計測: MacBook Pro（M1 Max、64 GB）、macOS 27.2.1、Dart 3.13.2（`dart run`、JIT）、`package:ffi` 2.2.0。
