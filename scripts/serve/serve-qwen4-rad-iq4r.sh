#!/bin/bash
# serve-qwen4-rad-iq4r.sh — Qwen4-35B-A3B IQ4R-V4 + DFlash2 через Radiance 2.9.0 на gfx1152.
# КОНТЕЙНЕР: davetha/Qwen4-35B-A3B-Radiance-IQ4R-V4-DFlash2 (39.88 GiB):
#   GPTQ-калиброванные 4-bit trellis-эксперты + 5-bit trellis trunk, rotated int8 остальное,
#   vision tower и MTP-голова сохранены; DFlash2-драфтер (RadixArk) смержен через rad-convert --reuse.
#   Формат RAD1 v2 — читается 2.8.0/2.9.0 без конвертации.
# ОТЛИЧИЕ ОТ IQ3R-ЧЕМПИОНА (serve-qwen4-rad.sh): дефолт пула 16384 (на самом деле не работает —
#   OOM ledger'а; рабочий максимум ~12288-14336 в зависимости от ctx; см. ВЕРДИКТ ниже).
#   Остаток весов живёт в disk-tier: MoE-роутинг читает холодных экспертов с NVMe → tg проседает
#   кратно (замеры — RUN §7).
#   - Остальное как у чемпиона: ngram-placement disk (PLE ~19 GiB только mmap с диска),
#     checkpoint-slots 0 (warm-hit corruption — см. RUN §5b), max-tokens-cap 32768,
#     max-num-batched-tokens 2048, kv i8, spec 7 (DFlash2 block 8), draft-window adaptive.
#
# ★ ВЕРДИКТ 2026-12-15 (radiance 2.9.0, RUN §7): НА ЭТОМ APU НЕПРИГОДЕН — скоростной приговор.
#   Арифметика ledger'а: веса IQ4R 19.45 GiB (VRAM 3.37 statics + pool + disk) + statics 3.37 =
#   22.8 GiB > claimable-потолок 18.8 GiB (24 − fixed 1.36 − left-to-host 3.83). НЕ ВЛЕЗАЕТ
#   ВООБЩЕ, даже при KV=0. Disk-тир необязателен и убивает decode (file stager paced с NVMe):
#   - pool 16384 @ 262k: STARTUP OOM — claimable 2.82 < statics 3.37 (KV = 0);
#   - pool 12288 @ 262k: disk 3.05 GiB → tg 2.01/6.64, ssd_reads 21-25k/запрос (чемпион: 33-37, 0);
#   - pool 14336 @ 131k: disk 1.34 GiB → tg 4.87/14.03, ssd_reads 8-10k (в 2.4x медленнее чемпиона);
#   - качество контейнера ЦЕЛОЕ (coherence: релеевское рассеяние связно 89 слов finish=stop;
#     факториал связный) — приговор только скорости и контекста.
#   Чемпион остаётся IQ3R-V4-DFlash2 (16.94 GiB весов, disk 0 B, tg 33 @ ctx 262144).
#   Скрипт оставлен как артефакт: для карты ≥32 GiB VRAM (R9700) этот контейнер — официальный
#   таргет автора (README: DFlash2 adaptive 272 tok/s), на 24-GiB-GTT APU — тупик.
# Usage: serve-qwen4-rad-iq4r.sh [port] [spec] [container] [ctx]   (пул: POOL=<mib> env)
set -eu
RAD=$HOME/Проекты/radiance
BIN=$RAD/build/bin/radiance
MD=$HOME/Проекты/radiance-models
PORT=${1:-8081}
CTX=${4:-262144}
SPEC=${2:-7}
CONT=${3:-$MD/davetha/Qwen4-35B-A3B-Radiance-IQ4R-V4-DFlash2/qwen4-35b-a3b-iq4r-v4-df2.rad}
POOL=${POOL:-12288}   # host-pool-mib; 16384 → OOM ledger'а (verdict ниже). Переопределяется env.
[ -f "$CONT" ] || { echo "нет контейнера: $CONT"; exit 1; }
python3 $HOME/Проекты/qwen4-notes/scripts/tools/evict-model-cache.py
cat > /tmp/opencode/rad-qwen4-iq4r.yaml <<EOF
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
    host-pool-mib: $POOL
    weights-disk-tier: true
    checkpoint-slots: 0
    max-tokens-cap: 32768
EOF
export RADIANCE_HOME=$RAD/build/radiance_home
export RADIANCE_HC_WRITE_READ=0
exec "$BIN" --config /tmp/opencode/rad-qwen4-iq4r.yaml