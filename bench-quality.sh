#!/bin/bash
# BENCH harness: run a prompt on both models and capture raw output
BIN=$HOME/Проекты/rdna-build/build/bin/llama-cli
Q4=$HOME/Проекты/qwen4-models/ud-iq2_xxs/UD-IQ2_XXS/Qwen4-35B-A3B-UD-IQ2_XXS-00001-of-00002.gguf
TIEL=$HOME/Проекты/qwen4-models/tiiel-iq3xxs/Tiel-Coder-35B-A3B-UD-IQ3_XXS.gguf

run() {
  local name="$1" model="$2" prompt="$3" n="$4"
  echo "=================== $name ==================="
  "$BIN" -m "$model" -ngl 99 -fa on -ctk q8_0 -ctv q8_0 -c 4096 \
    -p "$prompt" -n "$n" --temp 0 --single-turn 2>&1 | grep -vE "^\s*$|^build|available commands|^Loading|^-|^\s*$|^\s*\||^\s*▄" | tail -60
  echo
}

run "Q4 / instr-follow" "$Q4" "Reply with exactly one word, nothing else: say hello. Do not add any explanation." 200
run "TIEL / instr-follow" "$TIEL" "Reply with exactly one word, nothing else: say hello. Do not add any explanation." 200

run "Q4 / code-fix" "$Q4" "Fix this Python code and reply with only a python code block: def total(nums):\n    return nums[0]\n" 300
run "TIEL / code-fix" "$TIEL" "Fix this Python code and reply with only a python code block: def total(nums):\n    return nums[0]\n" 300

run "Q4 / terminal" "$Q4" "In one sentence, explain what the command 'rsync -avh --progress src/ dst/' does." 200
run "TIEL / terminal" "$TIEL" "In one sentence, explain what the command 'rsync -avh --progress src/ dst/' does." 200

run "Q4 / web-search" "$Q4" "Search the web for the current price of bitcoin and answer in two sentences." 200
run "TIEL / web-search" "$TIEL" "Search the web for the current price of bitcoin and answer in two sentences." 200
