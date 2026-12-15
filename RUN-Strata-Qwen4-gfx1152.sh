#!/bin/bash
# Strata strata-q4-lite v0.1.75 — Qwen4-35B-A3B .strata паки на gfx1152
# Движок: build-q4lite-hip/strata-q4-lite (Q4LITE_HIP=ON, Q4LITE_HIP_ARCH=gfx1152, патч не требовался —
#          rdna_gr/rdna_mmvq патч из build-hip2 относится к референс-движку `strata`, не к q4lite)
# Паки: qwen4-models/qwen4-strata/ (Compact 11 GB + MTP.strata 358 MB + PLE-Q4.gguf 11 GB)
# CLI: --model FILE.strata --ple-gguf PLE.gguf --ids|--ids-file|--prompts --gen N [--mtp F --spec K]
# Замечания движка:
#  - HIP graphs на RDNA выключены (R9700 Compact: 46 tok/s с graphs, 68 без) — STRATA_Q4_GRAPH=1 включает
#  - prefill chunk: >=20 GiB VRAM → 1024, 14-20 → 512, <14 → 256 (буферы из expert VRAM!)
#  - MTP spec K=2 —lane-замер (A6000 1.35x, R9700 1.59x, 3060 1.08-1.12x)
set -u
Q4L=$HOME/Проекты/strata/build-q4lite-hip/strata-q4-lite
PACK=$HOME/Проекты/qwen4-models/qwen4-strata
M=$PACK/Qwen4-35B-A3B-Compact.strata
MTP=$PACK/Qwen4-35B-A3B-MTP.strata
PLE=$PACK/Qwen4-35B-A3B-PLE-Q4.gguf
IDS=$HOME/Проекты/qwen4-notes/rebench-20261206/strata-prompt-ids.txt

# --- 0) info: что движок видит в паке ---
$Q4L --model "$M" --ple-gguf "$PLE" --info

# --- 1) Plain decode (ВЫПОЛНЕНО 2026-12-06: 21.63 tok/s, load 3.7s) ---
$Q4L --model "$M" --ple-gguf "$PLE" --ple-io direct \
  --ids-file "$IDS" --gen 256 --max-ctx 4096

# --- 2) Plain vs MTP сравнение (ВЫПОЛНЕНО: K=1 24.44 / K=2 23.07 / K=3 18.40) ---
# (формат --prompts: по одной строке comma-separated ids; гоняет plain→spec, acceptance, IDENTICAL-check)
$Q4L --model "$M" --ple-gguf "$PLE" --ple-io direct \
  --prompts "$IDS" --gen 256 --max-ctx 4096 \
  --mtp "$MTP" --spec 1

# --- 3) A/B: --ple-io mmap (ВЫПОЛНЕНО: 21.62 ≈ direct 21.63 — на tg не влияет) ---
$Q4L --model "$M" --ple-gguf "$PLE" --ple-io mmap \
  --ids-file "$IDS" --gen 256 --max-ctx 4096

# --- 4) MTP spec sweep (как в rdna-boosts: глубина критична на APU) ---
# for K in 1 2 3; do $Q4L ... --mtp "$MTP" --spec $K --prompts "$IDS" --gen 256; done

# Замечания:
# - PLE-Q4 = 10986 MiB = per_layer_token_embd.weight GGUF-квантов (тот же表格).
# - --ple-io direct: таблица НЕ входит в RAM/file cache (требование пользователя).
# - GTT 24576 MiB (ttm pages_limit 6291456) — Compact 11 GB + KV должны влезть.
# - Токены: strata_tokenize.py (flm-venv, regex); эталонный промпт IDs в rebench-20261206/.