#!/bin/bash
# MTP speculative decoding benchmarks — 2026-12-06
# Merяет tg через llama-cli (llama-bench не поддерживает spec-type).
# Usage: bench-mtp-20261206.sh <build-bin-dir> <tag>
set -u
BIN_DIR="${1:-$HOME/Проекты/rdna-build/build-r438/bin}"
TAG="${2:-rocm-r438}"
MD=$HOME/Проекты/qwen4-models
OUT=$HOME/Проекты/qwen4-notes/data/rebench-20261206
mkdir -p "$OUT"
PROMPT="Explain in detail how a CPU pipeline works: fetch, decode, execute, memory access, writeback. Include hazards and how they are resolved. Be thorough."

run_mtp() { # run_mtp <name> <model> [extra args...]
  local name="$1" model="$2"; shift 2
  local log="$OUT/${TAG}__mtp__${name}.log"
  echo "=== MTP $name : $model $* ===" | tee -a "$OUT/mtp-summary.txt"
  timeout 2400 "$BIN_DIR/llama-cli" \
    -m "$model" -ngl 99 -fa on -c 4096 -b 512 -ub 512 \
    --single-turn --no-display-prompt -n 256 --seed 42 --temp 0 \
    "$@" --prompt "$PROMPT" 2>&1 | tail -30 | tee "$log"
  grep -E "eval time|prompt eval time|tokens per second|acceptance|draft" "$log" | tail -8 >> "$OUT/mtp-summary.txt"
}

# Tiel MTP IQ3_XXS (embedded head) — baseline vs draft-mtp vs draft-mtp-adaptive
run_mtp tiel-iq3xxs-plain   "$MD/tiel-mtp-iq3xxs/Tiel-Coder-35B-A3B-MTP-UD-IQ3_XXS.gguf" --spec-type none
run_mtp tiel-iq3xxs-mtp     "$MD/tiel-mtp-iq3xxs/Tiel-Coder-35B-A3B-MTP-UD-IQ3_XXS.gguf" --spec-type draft-mtp
run_mtp tiel-iq3xxs-adapt   "$MD/tiel-mtp-iq3xxs/Tiel-Coder-35B-A3B-MTP-UD-IQ3_XXS.gguf" --spec-type draft-mtp-adaptive

# Qwen4 IQ2_XXS + отдельный MTP head (PLE: --lazy-mode on — AUTO деградирует до OFF на iGPU!)
QWEN4_IQ2XXS="$MD/ud-iq2_xxs/UD-IQ2_XXS/Qwen4-35B-A3B-UD-IQ2_XXS-00001-of-00002.gguf"
run_mtp qwen4-iq2xxs-plain  "$QWEN4_IQ2XXS" --lazy-mode on --spec-type none
run_mtp qwen4-iq2xxs-mtp    "$QWEN4_IQ2XXS" --lazy-mode on -md "$MD/qwen4-mtp-head/MTP/mtp-Qwen4-35B-A3B-Q8_0.gguf" --spec-type draft-mtp

echo "DONE mtp $TAG" | tee -a "$OUT/mtp-summary.txt"