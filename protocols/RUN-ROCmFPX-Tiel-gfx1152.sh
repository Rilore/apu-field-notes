#!/bin/bash
# ROCmFPX (charlie12345, d3ca537, worktree rocmfp4-src) — форк llama.cpp с ROCmFP4 STRIX_LEAN
# Сборка: build-gfx1152 (Makefile, GPU_TARGETS=gfx1152) — см. /tmp/opencode/rocmfpx-build.log
# Модель: Tiel-Coder-35B-A3B-Q4_0-ROCmFP4-STRIX_LEAN.gguf (17.9 GB)
# Эталон: 58.75 tok/s на gfx1151 (Strix Halo, 215 GB/s); на 860M (~120 GB/s) ожидание ~30-45.
set -u
BIN=$HOME/Проекты/rocmfp4-src/build-gfx1152/bin
MD=$HOME/Проекты/qwen4-models
M=$MD/tiel-rocmfp4-strix-lean/Tiel-Coder-35B-A3B-Q4_0-ROCmFP4-STRIX_LEAN.gguf
IDS_PROMPT="Explain in detail how a CPU pipeline works: fetch, decode, execute, memory access, writeback. Include hazards and how they are resolved. Be thorough."

# --- 1) Bench-протокол (как везде: last-rep, -t 8) ---
$BIN/llama-bench -m "$M" -ngl 99 -fa on -ctk q8_0 -ctv q8_0 -p 512 -n 128 -r 3 -t 8

# --- 2) Интерактивный прогон (честный tg через llama-cli) ---
$BIN/llama-cli -m "$M" -dev ROCm0 -ngl 999 -fa on --jinja \
  --single-turn --no-display-prompt -n 256 --seed 42 --temp 0 \
  -p "$IDS_PROMPT" 2>&1 | grep -E "Generation|prompt"

# --- 3) MTP (если в файле есть голова; профиль STRIX: n4/p0.55 для 35B-A3B) ---
# Если --spec-type draft-mtp ругается «no draft» — у STRIX_LEAN-файла нет MTP-головы, пропускать.
$BIN/llama-cli -m "$M" -dev ROCm0 -ngl 999 -fa on --jinja \
  --single-turn --no-display-prompt -n 256 --seed 42 --temp 0 \
  --spec-type draft-mtp --spec-draft-n-max 1 \
  -p "$IDS_PROMPT" 2>&1 | grep -E "Generation|prompt"

# Замечания:
# - На gfx1152 нативная цель — HSA_OVERRIDE НЕ нужен (в README он для gfx1151-сборок).
# - ROCmFP4 STRIX_LEAN = 4.25 bpw speed-first layout; attn K/V recipe tuned на gfx1151.
# - Fork не трогал rdna-boosts флаги (-lzm); если модель qwen4exp-совместима — проверить отдельно.
