#!/bin/bash
# Запуск Qwen4-35B-A3B на ROCm rdna-boosts r438 (build-r438, commit e091df00c)
# Машина: Ryzen AI 7 350 + Radeon 860M (gfx1152), 30 GiB RAM, memlock unlimited
#
# 🔑 ГЛАВНОЕ: для qwen4exp ВСЕГДА `-lzm on` (явный lazy PLE)!
#    AUTO на iGPU деградирует до OFF (llama-model.cpp:1972, #28160/#31943)
#    → PLE 10.7 GiB ложится в RAM и ломает fit для IQ3_XXS.
set -u
MD=$HOME/Проекты/qwen4-models
BIN=$HOME/Проекты/rdna-build/build-r438/bin/llama-bench
CLI=$HOME/Проекты/rdna-build/build-r438/bin/llama-cli
SRV=$HOME/Проекты/rdna-build/build-r438/bin/llama-server

# ===== Qwen4-35B-A3B UD-IQ2_XXS (адекватный квант, 21.8 GiB) =====
M=$MD/ud-iq2_xxs/UD-IQ2_XXS/Qwen4-35B-A3B-UD-IQ2_XXS-00001-of-00002.gguf

# --- 1) Benchmark: pp512 + tg128, lazy PLE, 3 прогона (цитировать ПОСЛЕДНИЙ rep) ---
$BIN -m "$M" -ngl 99 -fa on -ctk q8_0 -ctv q8_0 -p 512 -n 128 -r 3 -lzm on

# --- 2) Интерактивный chat (PLE lazy из page cache) ---
$CLI -m "$M" -ngl 99 -fa on -ctk q8_0 -ctv q8_0 -c 8192 -lzm on \
     --temp 0 --seed 42 --single-turn -p "Привет! Расскажи о себе." -n 256

# --- 3) llama-server (OpenAI-совместимый API) ---
# $SRV -m "$M" -ngl 99 -fa on -ctk q8_0 -ctv q8_0 -c 32768 -lzm on --host 127.0.0.1 --port 8080

# ===== Qwen4-35B-A3B UD-IQ3_XXS (26.75 GiB, грузится ТОЛЬКО с -lzm on) =====
M3=$MD/ud-iq3_xxs/UD-IQ3_XXS/Qwen4-35B-A3B-UD-IQ3_XXS-00001-of-00002.gguf
# --- 4) Benchmark IQ3_XXS: pp512 438.87, tg128 24.81 (замер 2026-12-06) ---
$BIN -m "$M3" -ngl 99 -fa on -ctk q8_0 -ctv q8_0 -p 512 -n 128 -r 3 -lzm on

# Замечания (r438, 2026-12-06):
# - r434 fix (GTT fit считает RESIDENT) + -lzm on разблокировали IQ2_XS/IQ2_S/IQ3_XXS.
# - IQ1_S 28.23 / IQ2_XXS 26.12 / IQ2_XS 24.92 / IQ2_S 26.36 tg (PMR-замеры, PLE резидент —
#   перепроверить с -lzm on; lazy может дать +/- несколько tok/s).
# - MOE_EXPERT_GTT=0 — kill-switch GTT-store (нужен для Inkling IQ2_XXS: sizing bug 0.16 MiB).
# - -ncmoe на APU НЕ работает (shared pool, experts always resident) — см. wiki.
