#!/bin/bash
# serve-qwen4-rad-rkcth.sh — rkcth/Qwen4-35B-A3B-Radiance-IQ3R-v4 (36.66 GiB) через Radiance 2.9.0.
# ТЕСТОВЫЙ кандидат чемпиону (2026-12-15). Отличия от чемпиона (serve-qwen4-rad.sh):
#   - ДРАФТЕР: нативная MTP-голова (u2) вместо DFlash2: num-speculative-tokens 2
#     + draft-suffix on + draft-suffix-max 6 (рекомендация автора репо; suffix-drafting =
#     prompt-lookup-цепочки по повторам префикса, lossless-верификация рядов).
#   - КАЧЕСТВО: hc_down/hc_up миксеры и ple_key/value в BF16 (у чемпиона — fp8_e4m3!),
#     PLE-скаляр 5.127e-3 (чемпион 8.728e-3); KLD автора против BF16-референса (с BF16 PLE):
#     mean KL 0.0492, top-1 92.4%, PPL +1.03% на 64761 позициях.
#   - РИСК: GPU-веса ~17.5 GiB (чемпион 16.94) → возможен малый disk-тир (~0.5-1 GiB);
#     болезнь IQ4R (§7): любой disk-тир пинит decode. Смотреть «weights by tier» на старте!
#   - Конфиг как у чемпиона: ctx 262144, pool 12288, batch 2048, kv i8, slots 0 (warm-hit
#     corruption §5b), ngram disk (PLE 19.07 GiB mmap), max-tokens-cap 32768, expert_tiered.
#   - draft-window НЕ задаём (adaptive — механика DFlash2-блоков; для MTP+suffix дефолт).
# Сравнение с чемпионом (2.9.0, spec7): empty 38.1-39.0 (x̄38.6), depth@112k 32.75-34.72 (x̄33.7).
# Протокол: evict → старт → weights-by-tier → empty r1/r2 → depth → coherence. RUN §7c.
# Usage: serve-qwen4-rad-rkcth.sh [port] [spec] [container] [ctx]   (пул: POOL=<mib> env)
set -eu
RAD=$HOME/Проекты/radiance
BIN=$RAD/build/bin/radiance
MD=$HOME/Проекты/radiance-models
PORT=${1:-8081}
CTX=${4:-262144}
SPEC=${2:-2}   # MTP depth 2 (рекомендация автора; suffix-drafting дополняет)
CONT=${3:-$MD/rkcth/Qwen4-35B-A3B-Radiance-IQ3R-v4/qwen4-35b-a3b-iq3r-v4.rad}
POOL=${POOL:-12288}
[ -f "$CONT" ] || { echo "нет контейнера: $CONT"; exit 1; }
python3 $HOME/Проекты/qwen4-notes/scripts/tools/evict-model-cache.py
cat > /tmp/opencode/rad-qwen4-rkcth.yaml <<EOF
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
    draft-suffix: on
    draft-suffix-max: 6
    placement: expert_tiered
    host-pool-mib: $POOL
    weights-disk-tier: true
    checkpoint-slots: 0
    max-tokens-cap: 32768
EOF
export RADIANCE_HOME=$RAD/build/radiance_home
export RADIANCE_HC_WRITE_READ=0
exec "$BIN" --config /tmp/opencode/rad-qwen4-rkcth.yaml