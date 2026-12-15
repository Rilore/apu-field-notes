#!/bin/bash
# Добор: IQ2_XS -lzm on + Qwen4 head n=2 — 2026-12-06
set -u
BIN=$HOME/Проекты/rdna-build/build-r438/bin
MD=$HOME/Проекты/qwen4-models
OUT=$HOME/Проекты/qwen4-notes/data/rebench-20261206
SUM="$OUT/lazy-mtp-sweep-summary.txt"
Q4=$MD/ud-iq2_xxs/UD-IQ2_XXS/Qwen4-35B-A3B-UD-IQ2_XXS-00001-of-00002.gguf
HEAD=$MD/qwen4-mtp-head/MTP/mtp-Qwen4-35B-A3B-Q8_0.gguf
PROMPT="Explain in detail how a CPU pipeline works: fetch, decode, execute, memory access, writeback. Include hazards and how they are resolved. Be thorough."

echo "=== DOBOR: iq2_xs -lzm on + qwen4 head n=2 ===" | tee -a "$SUM"
log="$OUT/rocm-r438__qwen4-iq2_xs-lzmon.log"
timeout 2400 "$BIN/llama-bench" -m "$MD/ud-iq2_xs/UD-IQ2_XS/Qwen4-35B-A3B-UD-IQ2_XS-00001-of-00002.gguf" \
  -ngl 99 -fa on -ctk q8_0 -ctv q8_0 -p 512 -n 128 -r 3 -lzm on > "$log" 2>&1
grep -E "^\| qwen4exp" "$log" >> "$SUM"

log="$OUT/rocm-r438__mtp__qwen4head-nmax2.log"
echo "--- qwen4 head mtp --spec-draft-n-max 2 ---" | tee -a "$SUM"
timeout 2400 "$BIN/llama-cli" -m "$Q4" -ngl 99 -fa on -c 4096 -b 512 -ub 512 -lzm on \
  --single-turn --no-display-prompt -n 256 --seed 42 --temp 0 \
  -md "$HEAD" --spec-type draft-mtp --spec-draft-n-max 2 --prompt "$PROMPT" > "$log" 2>&1
grep -E "Generation:" "$log" | tail -1 >> "$SUM"
echo "DONE dobor" | tee -a "$SUM"