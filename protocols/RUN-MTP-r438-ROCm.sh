#!/bin/bash
# MTP speculative decoding — rdna-boosts r438, gfx1152 (2026-12-06)
# Методика: llama-bench НЕ поддерживает spec-type → меряем через llama-cli
# (protocol rdna-boosts: --single-turn --no-display-prompt, temp 0, seed 42, -n 256+)
set -u
MD=$HOME/Проекты/qwen4-models
CLI=$HOME/Проекты/rdna-build/build-r438/bin/llama-cli
PROMPT="Explain in detail how a CPU pipeline works: fetch, decode, execute, memory access, writeback. Include hazards and how they are resolved. Be thorough."

# ===== 1) Tiel-Coder-35B-A3B MTP UD-IQ3_XXS (embedded head, 12.67 GiB) =====
TIEL=$MD/tiel-mtp-iq3xxs/Tiel-Coder-35B-A3B-MTP-UD-IQ3_XXS.gguf

# baseline (без спекуляции):
$CLI -m "$TIEL" -ngl 99 -fa on -c 4096 -b 512 -ub 512 \
     --single-turn --no-display-prompt -n 256 --seed 42 --temp 0 \
     --spec-type none --prompt "$PROMPT"

# MTP (embedded head):
$CLI -m "$TIEL" -ngl 99 -fa on -c 4096 -b 512 -ub 512 \
     --single-turn --no-display-prompt -n 256 --seed 42 --temp 0 \
     --spec-type draft-mtp --prompt "$PROMPT"

# MTP adaptive (rdna-boosts-эксклюзив):
$CLI -m "$TIEL" -ngl 99 -fa on -c 4096 -b 512 -ub 512 \
     --single-turn --no-display-prompt -n 256 --seed 42 --temp 0 \
     --spec-type draft-mtp-adaptive --prompt "$PROMPT"

# ===== 2) Qwen4-35B-A3B UD-IQ2_XXS + отдельный MTP head (-md) =====
Q4=$MD/ud-iq2_xxs/UD-IQ2_XXS/Qwen4-35B-A3B-UD-IQ2_XXS-00001-of-00002.gguf
HEAD=$MD/qwen4-mtp-head/MTP/mtp-Qwen4-35B-A3B-Q8_0.gguf

# ⚠ -lzm on обязателен (iGPU AUTO→OFF деграция, PLE резидент)!
$CLI -m "$Q4" -ngl 99 -fa on -c 4096 -b 512 -ub 512 -lzm on \
     --single-turn --no-display-prompt -n 256 --seed 42 --temp 0 \
     -md "$HEAD" --spec-type draft-mtp --prompt "$PROMPT"

# Замечания:
# - эталон форка (R9700×3, Qwen3.8-27B Q8_0): draft-mtp даёт 1.89–2.92x tg.
# - наш Tiel IQ3_XXS baseline 31.87 tg → цель 50 tok/s = needing ~1.57x acceptance.
# - acceptance census: отдельный прогон с -lv 4 (grep "draft"/"accept").
# - llama-server тоже поддерживает: --spec-type draft-mtp -md <head> (см. RUN-Qwen4-r438).
