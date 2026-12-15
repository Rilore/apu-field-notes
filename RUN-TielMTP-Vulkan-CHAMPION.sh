#!/bin/bash
# 🏆 ЧЕМПИОН gfx1152: Tiel-Coder-35B-A3B MTP IQ3_XXS + r438-форк Vulkan + draft-mtp n=1 → 40.2 tok/s
# Сборка: rdna-build/build-r438-vk (GGML_VULKAN=ON, GGML_HIP=OFF, e091df00c r438)
# Замеры: llama-cli n=256, temp 0, seed 42: plain 34.7 / n=1 40.2 / n=2 40.0 / n=3 34.1
set -u
CLI=$HOME/Проекты/rdna-build/build-r438-vk/bin/llama-cli
M=$HOME/Проекты/qwen4-models/tiel-mtp-iq3xxs/Tiel-Coder-35B-A3B-MTP-UD-IQ3_XXS.gguf
PROMPT="Explain in detail how a CPU pipeline works: fetch, decode, execute, memory access, writeback. Include hazards and how they are resolved. Be thorough."

# --- Бенч-протокол (llama-bench: 34.07 tg128 / 324.49 pp512) ---
# $HOME/Проекты/rdna-build/build-r438-vk/bin/llama-bench -m "$M" -ngl 99 -fa on -ctk q8_0 -ctv q8_0 -p 512 -n 128 -r 3

# --- MTP-протокол (llama-cli; llama-bench не поддерживает spec-type) ---
$CLI -m "$M" -ngl 99 -fa on -c 4096 \
  --single-turn --no-display-prompt -n 256 --seed 42 --temp 0 \
  --spec-type draft-mtp --spec-draft-n-max 1 \
  --prompt "$PROMPT"

# --- Интерактивный чат (то же, без single-turn) ---
# $CLI -m "$M" -ngl 99 -fa on -c 4096 --jinja \
#   --spec-type draft-mtp --spec-draft-n-max 1

# Замечания:
# - n_max=1 (или 2) — оптимум APU; n_max=3 разрушает (34.1), как и на ROCm.
# - Qwen4 IQ2_XXS + отдельный MTP-head на Vulkan КРАШИТСЯ (GGML_ASSERT ops.cpp:12941) —
#   для Qwen4+MTP использовать ROCm-сборку build-r438 (27.8 t/s).
# - Vulkan проигрывает ROCm на pp512 (324 vs 438) — для длинных промптов ROCm быстрее.
# - Модель 12.66 GiB — влезает в GTT 24 GiB с запасом на KV.
