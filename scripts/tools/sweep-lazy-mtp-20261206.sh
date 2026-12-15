#!/bin/bash
# Lazy-sweep Qwen4 + MTP depth-sweep/census — 2026-12-06
# 1) Qwen4 IQ1_S/IQ2_XXS/IQ2_S с -lzm on (чистые bench-цифры, PLE lazy)
# 2) Tiel MTP: глубина draft n=1,2,5 (n=3 уже есть: 32.4 t/s)
# 3) Qwen4 MTP-head n=1 + census -lv 4 (поиск acceptance-строк)
set -u
BIN=$HOME/Проекты/rdna-build/build-r438/bin
MD=$HOME/Проекты/qwen4-models
OUT=$HOME/Проекты/qwen4-notes/data/rebench-20261206
SUM="$OUT/lazy-mtp-sweep-summary.txt"
: > "$SUM"
PROMPT="Explain in detail how a CPU pipeline works: fetch, decode, execute, memory access, writeback. Include hazards and how they are resolved. Be thorough."
TIEL=$MD/tiel-mtp-iq3xxs/Tiel-Coder-35B-A3B-MTP-UD-IQ3_XXS.gguf
Q4=$MD/ud-iq2_xxs/UD-IQ2_XXS/Qwen4-35B-A3B-UD-IQ2_XXS-00001-of-00002.gguf
HEAD=$MD/qwen4-mtp-head/MTP/mtp-Qwen4-35B-A3B-Q8_0.gguf

echo "=== PART 1: Qwen4 lazy sweep (-lzm on) ===" | tee -a "$SUM"
for q in iq1_s iq2_xxs iq2_s; do
  case $q in
    iq1_s)   M=$MD/ud-iq1_s/UD-IQ1_S/Qwen4-35B-A3B-UD-IQ1_S-00001-of-00002.gguf ;;
    iq2_xxs) M=$MD/ud-iq2_xxs/UD-IQ2_XXS/Qwen4-35B-A3B-UD-IQ2_XXS-00001-of-00002.gguf ;;
    iq2_s)   M=$MD/ud-iq2_s/UD-IQ2_S/Qwen4-35B-A3B-UD-IQ2_S-00001-of-00002.gguf ;;
  esac
  log="$OUT/rocm-r438__qwen4-${q}-lzmon.log"
  echo "--- qwen4 $q -lzm on ---" | tee -a "$SUM"
  timeout 2400 "$BIN/llama-bench" -m "$M" -ngl 99 -fa on -ctk q8_0 -ctv q8_0 -p 512 -n 128 -r 3 -lzm on > "$log" 2>&1
  grep -E "^\| qwen4exp" "$log" >> "$SUM"
done

echo "=== PART 2: Tiel MTP depth sweep ===" | tee -a "$SUM"
for n in 1 2 5; do
  log="$OUT/rocm-r438__mtp__tiel-nmax${n}.log"
  echo "--- tiel mtp --spec-draft-n-max $n ---" | tee -a "$SUM"
  timeout 2400 "$BIN/llama-cli" -m "$TIEL" -ngl 99 -fa on -c 4096 -b 512 -ub 512 \
    --single-turn --no-display-prompt -n 256 --seed 42 --temp 0 \
    --spec-type draft-mtp --spec-draft-n-max $n --prompt "$PROMPT" > "$log" 2>&1
  grep -E "Generation:" "$log" | tail -1 >> "$SUM"
done

echo "=== PART 3: Qwen4 head n=1 + census ===" | tee -a "$SUM"
log="$OUT/rocm-r438__mtp__qwen4head-nmax1.log"
echo "--- qwen4 head mtp --spec-draft-n-max 1 ---" | tee -a "$SUM"
timeout 2400 "$BIN/llama-cli" -m "$Q4" -ngl 99 -fa on -c 4096 -b 512 -ub 512 -lzm on \
  --single-turn --no-display-prompt -n 256 --seed 42 --temp 0 \
  -md "$HEAD" --spec-type draft-mtp --spec-draft-n-max 1 --prompt "$PROMPT" > "$log" 2>&1
grep -E "Generation:" "$log" | tail -1 >> "$SUM"

# census: ищем строки draft/accept в full-логах (-lv 4)
for arm in "tiel:$TIEL:" "q4head:$Q4:-md $HEAD"; do
  name="${arm%%:*}"; rest="${arm#*:}"; model="${rest%%:*}"; extra="${rest#*:}"
  log="$OUT/rocm-r438__census__${name}.log"
  echo "--- census $name (-lv 4) ---" | tee -a "$SUM"
  timeout 2400 "$BIN/llama-cli" -m "$model" -ngl 99 -fa on -c 4096 -b 512 -ub 512 -lzm on \
    --single-turn --no-display-prompt -n 256 --seed 42 --temp 0 -lv 4 \
    $extra --spec-type draft-mtp --prompt "$PROMPT" > "$log" 2>&1
  grep -iE "draft|accept|spec" "$log" | grep -vE "loading tensor|create_tensor|load_tensors|--|tensor_" | sort -u | head -12 >> "$SUM"
done

echo "DONE lazy-mtp sweep" | tee -a "$SUM"