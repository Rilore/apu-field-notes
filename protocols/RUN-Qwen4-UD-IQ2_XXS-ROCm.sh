#!/bin/bash
# Запуск Qwen4-35B-A3B UD-IQ2_XXS на ROCm (rdna-boosts, build 5cd9881e3 / 12886)
# Машина: Ryzen AI 7 350 + Radeon 860M (gfx1152), 30 GiB RAM, memlock unlimited
# Файлы модели: qwen4-models/ud-iq2_xxs/UD-IQ2_XXS/

MODEL_DIR=$HOME/Проекты/qwen4-models/ud-iq2_xxs/UD-IQ2_XXS
MODEL=$MODEL_DIR/Qwen4-35B-A3B-UD-IQ2_XXS-00001-of-00002.gguf
BIN=$HOME/Проекты/rdna-build/build/bin/llama-bench
CLI=$HOME/Проекты/rdna-build/build/bin/llama-cli

# --- 1) Benchmark: prefill (512) + decode (128), fa on, q8_0 K/V, 99 layers ---
$BIN -m "$MODEL" -ngl 99 -fa on -ctk q8_0 -ctv q8_0 -p 512 -n 128 -r 1

# --- 2) Benchmark с 3 прогонами (r3) ---
$BIN -m "$MODEL" -ngl 99 -fa on -ctk q8_0 -ctv q8_0 -p 512 -n 128 -r 3

# --- 3) Benchmark на 128k контексте ---
$BIN -m "$MODEL" -ngl 99 -fa on -ctk q8_0 -ctv q8_0 -p 131072 -n 128 -r 1

# --- 4) Интерактивный CLI-запуск (chat) ---
$CLI -m "$MODEL" -ngl 99 -fa on -ctk q8_0 -ctv q8_0 -c 2048 -p "The capital of France is" -n 60 --temp 0 --single-turn

# Замечания:
# - ROCm rdna-boosts НЕ поддерживает -lme / GTT-arena для больших квантов
#   (IQ3_XXS: "GTT expert store" error). IQ2_XXS грузится без -lme.
# - fa on — flash-attn обязательно (Vulkan-build тоже с fa on).
# - Для IQ2_XS/IQ2_S на ROCm загрузка отклоняется — только Vulkan.
