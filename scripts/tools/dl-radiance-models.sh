#!/bin/bash
# Скачивание контейнеров .rad для тестов radiance на gfx1152 (2026-12-07).
# Правила: hf download --local-dir, без HF_XET_HIGH_PERFORMANCE.
set -u
MD=$HOME/Проекты/radiance-models
mkdir -p "$MD"
LOG=/tmp/opencode/dl-radiance.log

dl() {
  echo "[$(date +%H:%M:%S)] START $1" >> "$LOG"
  hf download "$1" "$2" --local-dir "$MD/$1" >> "$LOG" 2>&1
  echo "[$(date +%H:%M:%S)] DONE $1 rc=$?" >> "$LOG"
}

dl StillDeadcode/minicpm5-2b-fp8 minicpm5-2b-fp8.rad
dl keptn/ornith-1.5-35b-a3b-w4a8 ornith-1.5-35b-a3b-w4a8.rad
dl jsaigou/Qwen3.6-35B-A3B-W4W5-RTN-radiance qwen3.6-35b-a3b-w4w5-rtn.rad
dl StillDeadcode/inkling-2-mini-iq4r-v4 inkling-2-mini-iq4r-v4.rad
echo "ALL_RAD_DL_DONE" >> "$LOG"