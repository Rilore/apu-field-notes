#!/bin/bash
# serve-qwen4-rad.sh — Qwen4-35B-A3B через Radiance 2.6.0 на gfx1152.
# КЛЮЧЕВОЕ ОТЛИЧИЕ ОТ ПРЕДШЕСТВЕННИКОВ: PLE/engram-таблица (~19 GiB) — на диске:
#   ngram-placement: disk → host-gather (libavx embed_lookup_q) читает строки таблицы
#   прямо из mmap .rad-контейнера; пул памятью НЕ charged (planner.cpp pin_mapped).
#   auto мог быresolve'нуть в ram (19 GiB locked RAM) — поэтому disk задан явно.
# TUNING 2026-12-09 (sweep в RUN-Radiance §5): контекст 131072 → 262144 БЕЗ потери скорости.
# Механика: единый ledger 24 GiB (GTT) делят statics + expert-slab + KV + activation-arena +
# host-pool (pinned, charged 1:1). KV i8 на 262144 = 2.81 GiB; чтобы влезло без disk-спилла
# (спилл ЛЮБОГО размера убивает decode: file stager paced'ит шаги с NVMe — 784 MiB → tg 11.3):
#   - host-pool-mib 8192 → 12288: все 16.94 GiB весов резидентны (VRAM statics 3.44 + pool 12.26,
#     disk 0 B); на APU чтение пула zero-copy из той же DRAM — tg не suffers;
#   - max-num-batched-tokens 8192 → 2048: activation-arena 3.33 → 1.11 GiB (чанки и так
#     ограничены checkpoint-interval 2048 — pp не suffers: 707 vs 726).
# WARM-HIT CORRUPTION (вечерний sweep, матрица в RUN §5b): prefix-hit на qwen4exp НЕНАДЁЖЕН —
#   1 чистый случай на 5 (хит 110592 + extend 1334); хит 110592+14759, 81920+43431, 124928+423
#   (даже от чистого источника и под tip-only) → деген-вывод «FERemes» петлёй + draft 0%.
#   ЕДИНСТВЕННЫЙ РЕЖИМ С ГАРАНТИЕЙ: checkpoint-slots 0 — движок сам: «every prefix hit
#   prefills from the start» → всегда полный prefill, всегда связно. ЦЕНА: нет warm-ускорения
#   (каждый повтор длинного промпта платит полный TTFT). Качество прежде скорости.
# Итог: tg 31.2/33.4 (шум baseline 32.7), pp 707, KV 262216 токенов, disk 0 B, slots 0.
# 2026-12-10 (radiance 2.8.0): тот же конфиг + max-tokens-cap 32768 — защита единственного слота
#   от runaway-запросов (OpenCode title-путь слал max_tokens=261670 → деген-петля без EOS).
#   Замеры 2.8.0: tg empty 37.29/33.70, tg@112k 33.14, связность 3/3 — RUN §6.
# НЕ работать: pool 8 + 192k/262k (spill 1.2-2.5 GiB → hang); pool 10 (784 MiB → tg 11.3);
# pool 12 без batch 2048 (KV режется до 52-102k токенов); kv-resident стриминг (tg −12%);
# checkpoint-slots 32/tip-only (warm-hit corruption; см. выше).
# Usage: serve-qwen4-rad.sh [port] [spec] [container] [ctx]
set -eu
RAD=$HOME/Проекты/radiance
BIN=$RAD/build/bin/radiance
MD=$HOME/Проекты/radiance-models
PORT=${1:-8081}
CTX=${4:-262144}
SPEC=${2:-7}   # DFlash2: query-блок = spec+1 степень двойки; чекпоинт обучен на block 8 → 7 draft
               # (docs' "num-speculative-tokens: 2" — для MTP-головы, не для DFlash2-контейнеров)
CONT=${3:-$MD/davetha/Qwen4-35B-A3B-Radiance-IQ3R-V4-DFlash2/qwen4-35b-a3b-iq3r-v4-df2.rad}
[ -f "$CONT" ] || { echo "нет контейнера: $CONT"; exit 1; }
python3 $HOME/Проекты/qwen4-notes/scripts/tools/evict-model-cache.py
cat > /tmp/opencode/rad-qwen4.yaml <<EOF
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
# hc_write_read (fused hyper-connection op) есть только в libr4d; libhalo покрывает
# расщеплённые hc_enter/hc_write/hc_read/hc_project — GUIDE.md, раздел env:
export RADIANCE_HC_WRITE_READ=0
exec "$BIN" --config /tmp/opencode/rad-qwen4.yaml