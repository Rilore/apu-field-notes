#!/bin/bash
# serve-swift-rad.sh — Swift-Qwen4-35B-A3B MX3.2+DFlash2 через Radiance на gfx1152.
# КАНДИДАТ vs чемпион IQ3R-V4-DFlash2 (2026-12-15, RUN §8). База: ukisai/Swift-Qwen4-35B-A3B
# (reasoning-efficient файнтюн Qwen4-35B-A3B: −54.2% thinking-токенов на медиане Terminal-Bench).
# Контейнер: davetha/Swift-Qwen4-35B-A3B-Radiance-MX3.2-DFlash2 (36.85 GiB):
# per-layer mixed-precision experts (3/4-bit по замеренному KL) + RadixArk DFlash2-драфтер,
# PLE — та же E4M3-таблица 19.07 GiB (mmap с диска, ngram-placement: disk).
# VERDICT автора (R9700, Radiance 2.6.0, ctx 128K): tool calls + needle@73K pass,
# BetterBench 289.0 tok/s decode. Наш APU — другой класс железа; ждём малый disk-тир:
# веса ≈17.8 GiB (vs 16.94 чемпиона) при том же ledger → возможный spill (урок rkcth:
# 433 MiB disk = −17% tg). ЗАМЕРЫ — в RUN §8; champion-конфиг не тронут (один контейнер
# на прогон: spec 7, pool 12288, ctx 262144, batch 2048, slots 0, cap 32768, kv i8).
# VERDICT (2026-12-15, RUN §8): НЕ ЧЕМПИОН — empty parity с чемпионом (33.1-38.1 vs 32.4-36.0),
# depth −11…−15% (28.3/29.2 vs 30.5/34.3 @112k, распределения не пересекаются), disk 0 B у обоих,
# связность 3/3 у обоих; −54% thinking-токенов автора на toy-промптах не подтвердились.
# Конфиг champion'а сохранён как единая переменная прогона. Замеры — RUN §8, bench-swift-*.
# Usage: serve-swift-rad.sh [port] [spec] [container] [ctx]
set -eu
RAD=$HOME/Проекты/radiance
BIN=$RAD/build/bin/radiance
MD=$HOME/Проекты/radiance-models
PORT=${1:-8082}
CTX=${4:-262144}
SPEC=${2:-7}   # DFlash2: блок 8 → 7 draft (та же схема, что у чемпиона)
CONT=${3:-$MD/davetha/Swift-Qwen4-35B-A3B-Radiance-MX3.2-DFlash2/swift-qwen4-35b-a3b-mx32-df2.rad}
[ -f "$CONT" ] || { echo "нет контейнера: $CONT"; exit 1; }
python3 $HOME/Проекты/qwen4-notes/scripts/tools/evict-model-cache.py
cat > /tmp/opencode/rad-swift.yaml <<EOF
server:
  host: 127.0.0.1
  port: $PORT
  log: info
  kernels: libhalo:libr3d:libavx:libref
memory:
  gpu-headroom-mib: 96
  host-headroom-mib: 2048
  disk-tier: $MD/.disk-tier
models:
  qwen4:
    model: $CONT
    ngram-placement: disk
    max-model-len: $CTX
    max-num-seqs: 1
    max-num-batched-tokens: 2048
    kv-cache-dtype: i8
    num-speculative-tokens: $SPEC
    draft-window: adaptive
    placement: expert_tiered
    host-pool-mib: 12288
    weights-disk-tier: true
    checkpoint-slots: 0
    max-tokens-cap: 32768
EOF
export RADIANCE_HOME=$RAD/build/radiance_home
export RADIANCE_HC_WRITE_READ=0
exec "$BIN" --config /tmp/opencode/rad-swift.yaml
