#!/bin/bash
# radiance 2.6.0 на gfx1152 — запуск модели под бенч.
# Usage: serve-radiance.sh <ornith|w4w5|minicpm5|inkling|minicpm5-iq8r> [port] [spec:auto|0] [kernels]
# kernels — порядок загрузки kernel-библиотек (по умолчанию libhalo:libr3d:libavx:libref).
# Конфиг — рабочий для APU 24 GiB GTT (единый ledger с RAM): max-num-seqs 1 (протокол
# последовательный), kv i8, host-pool 12 GiB, disk-tier для холодных экспертов (нужен патч
# mover.cpp — см. RUN-Radiance-gfx1152.sh §1b).
set -eu
RAD=$HOME/Проекты/radiance
BIN=$RAD/build/bin/radiance
MD=$HOME/Проекты/radiance-models
declare -A PATHS=(
  [ornith]="$MD/keptn/ornith-1.5-35b-a3b-w4a8/ornith-1.5-35b-a3b-w4a8.rad"
  [w4w5]="$MD/jsaigou/Qwen3.6-35B-A3B-W4W5-RTN-radiance/qwen3.6-35b-a3b-w4w5-rtn.rad"
  [minicpm5]="$MD/StillDeadcode/minicpm5-2b-iq8r/minicpm5-2b-iq8r.rad"
  [inkling]="$MD/StillDeadcode/inkling-2-mini-iq4r-v4/inkling-2-mini-iq4r-v4.rad"
)
M=${1:?usage: serve-radiance.sh ornith|w4w5|minicpm5|inkling [port] [spec] [kernels]}
PORT=${2:-8081}
SPEC=${3:-auto}
KERNELS=${4:-libhalo:libr3d:libavx:libref}
[ -f "${PATHS[$M]}" ] || { echo "нет контейнера: ${PATHS[$M]}"; exit 1; }
python3 $HOME/Проекты/qwen4-notes/scripts/tools/evict-model-cache.py
cat > /tmp/opencode/rad-$M.yaml <<EOF
server:
  host: 127.0.0.1
  port: $PORT
  log: info
  kernels: $KERNELS
memory:
  gpu-headroom-mib: 96
  host-headroom-mib: 2048
  disk-tier: $MD/.disk-tier
models:
  $M:
    model: ${PATHS[$M]}
    max-model-len: 131072
    max-num-seqs: 1
    max-num-batched-tokens: 8192
    kv-cache-dtype: i8
    num-speculative-tokens: $SPEC
    placement: expert_tiered
    host-pool-mib: 12288
    weights-disk-tier: true
EOF
export RADIANCE_HOME=$RAD/build/radiance_home
exec "$BIN" --config /tmp/opencode/rad-$M.yaml
