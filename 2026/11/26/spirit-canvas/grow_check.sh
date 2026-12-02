#!/usr/bin/env bash
# Grows one small app with the spirit over five turns (Part 21), with pages
# and scripts as files (SCENE_FILES=1) or inside the JSON (SCENE_FILES=0).
# Each turn is recorded by drive.py under work/logs/grow-<form>-<n>.*
# usage: grow_check.sh files|grep|batch|whole|inside [port]  (all but inside use files; the name keeps the runs apart)
set -euo pipefail
cd "$(dirname "$0")"
form="$1"; port="${2:-8813}"
files=$([ "$form" = inside ] && echo 0 || echo 1)
SCENE_FILES=$files CONTROL_PORT=$port START_MODE=canvas nohup mise run run > "work/logs/grow-$form-run.log" 2>&1 &
for i in $(seq 60); do curl -s -m1 "127.0.0.1:$port/state" | grep -q '"running":true' && break; sleep 1; done
prompts=(
  "家族の買い物リストのアプリを作って、shopping-list という名前で保存して。品物を足せて、買ったらチェックできるように。"
  "品物ごとに数量を入れられるようにして。"
  "買った品物は下にまとめて、薄く表示して。"
  "全体の色合いを青系にして。"
  "さっき足した数量の入力、やっぱりいらない。なくして。"
)
n=1
for p in "${prompts[@]}"; do
  CONTROL_PORT=$port python3 drive.py "grow-$form-$n" send "$p" | tail -2
  n=$((n+1))
done
