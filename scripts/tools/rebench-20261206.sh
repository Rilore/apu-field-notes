#!/bin/bash
# Перепроверка всех моделей на новых сборках — 2026-12-06
# Usage: rebench-20261206.sh <rocm|vulkan> [extra llama-bench args]
set -u
MD=$HOME/Проекты/qwen4-models
OUT=$HOME/Проекты/qwen4-notes/data/rebench-20261206
mkdir -p "$OUT"

case "${1:-rocm}" in
  rocm)   BIN=$HOME/Проекты/rdna-build/build-r438/bin/llama-bench; TAG=rocm-r438 ;;
  vulkan) BIN=$HOME/Проекты/llama.cpp/build-vulkan/bin/llama-bench; TAG=vulkan-new ;;
  *) echo "unknown backend"; exit 1 ;;
esac
shift || true
EXTRA="$*"
BENCH_ARGS="-ngl 99 -fa on -ctk q8_0 -ctv q8_0 -p 512 -n 128 -r 3 $EXTRA"

run() { # run <name> <gguf> [extra args]
  local name="$1" gguf="$2"; shift 2
  local log="$OUT/${TAG}__${name}.log"
  echo "=== $name : $(basename "$gguf") $* ==="
  if timeout 2400 "$BIN" -m "$gguf" $BENCH_ARGS "$@" > "$log" 2>&1; then
    grep -E "pp512|tg128" "$log" | tail -2
    { echo "$TAG|$name"; grep -E "pp512|tg128" "$log" | tail -2; } >> "$OUT/summary.txt"
  else
    echo "FAILED: $name"
    { echo "$TAG|$name|FAILED"; tail -3 "$log"; } >> "$OUT/summary.txt"
  fi
}

# --- Qwen4-35B-A3B (qwen4exp: PLE lazy — AUTO деградирует до OFF на iGPU, нужен явный -lzm on) ---
run qwen4-iq1_s    "$MD/ud-iq1_s/UD-IQ1_S/Qwen4-35B-A3B-UD-IQ1_S-00001-of-00002.gguf" -lzm on
run qwen4-iq2_xxs  "$MD/ud-iq2_xxs/UD-IQ2_XXS/Qwen4-35B-A3B-UD-IQ2_XXS-00001-of-00002.gguf" -lzm on
run qwen4-iq2_xs   "$MD/ud-iq2_xs/UD-IQ2_XS/Qwen4-35B-A3B-UD-IQ2_XS-00001-of-00002.gguf" -lzm on
run qwen4-iq2_s    "$MD/ud-iq2_s/UD-IQ2_S/Qwen4-35B-A3B-UD-IQ2_S-00001-of-00002.gguf" -lzm on
run qwen4-iq3_xxs  "$MD/ud-iq3_xxs/UD-IQ3_XXS/Qwen4-35B-A3B-UD-IQ3_XXS-00001-of-00002.gguf" -lzm on
# --- Tiel-Coder ---
run tiel-iq3xxs     "$MD/tiiel-iq3xxs/Tiel-Coder-35B-A3B-UD-IQ3_XXS.gguf"
run tiel-mtp-iq3xxs "$MD/tiel-mtp-iq3xxs/Tiel-Coder-35B-A3B-MTP-UD-IQ3_XXS.gguf"
# --- Inkling-2-Mini ---
run inkling-iq2xxs   "$MD/inkling-iq2_xxs/Inkling-2-Mini-UD-IQ2_XXS.gguf"
run inkling-gsq-iq3s "$MD/inkling-iq3_s/Inkling-2-Mini-GSQ-RCO-IQ3_S.gguf"
# --- Qwen3.8-27B ---
run qwen38-ud-iq2s  "$MD/qwen38-iq2_s/Qwen3.8-27B-UD-IQ2_S.gguf"
run qwen38-gsq-iq2s "$MD/ista-qwen38-iq2_s/Qwen3.8-27B-GSQ-RCO-IQ2_S.gguf"
run qwen38-gsq-iq3s "$MD/ista-qwen38-iq3_s/Qwen3.8-27B-GSQ-RCO-IQ3_S.gguf"
# --- Ternary-Bonsai ---
run bonsai-q2_0     "$MD/ternary-bonsai-q2_0/Ternary-Bonsai-2.5-27B-Q2_0.gguf"

echo "DONE $TAG"