#!/bin/bash
# Super Roc (f3e9ad9, v0.22.2-dev) — ЗАПУСК НА gfx1152 (860M). СТАТУС: СОБРАН И ПРОТЕСТИРОВАН 2026-12-06.
# Сборка: cmake --build build-gfx1152 --target superroc (после ручной генерации rocwmma-version.hpp)
# Гейт: superroc/CMakeLists.txt пропатчен на ^(gfx1151|gfx1152)$ (unstaged)
# ROCWMMA: ~/Проекты/rocwmma (tarball develop) + library/include/rocwmma/rocwmma-version.hpp (вручную)
set -u
BIN=$HOME/Проекты/superroc/build-gfx1152/superroc
MD=$HOME/Проекты/qwen4-models
KAT=$MD/kat-coder-superroc/KAT-Coder-V2.5-Dev-Abliterated-MTPq8-Q4_0_ROCMFP4_STRIX_LEAN.gguf
TIEL=$MD/tiel-rocmfp4-strix-lean/Tiel-Coder-35B-A3B-Q4_0-ROCmFP4-STRIX_LEAN.gguf

# --- 1) 🏆 РЕКОРД СЕССИИ: KAT-Coder-V2.5-Dev + embedded MTP d=4 → 39.23 ± 0.04 t/s (tg128) ---
# Embedded MTP подаётся через --mtp-model <ТУТ ЖЕ файл> (bench требует явный флаг).
$BIN bench -m "$KAT" -p 512 -n 128 -r 5 --speculative mtp --mtp-model "$KAT" -d 4 --min-draft-tokens 1
# Опровергнуто: d=1 25.98 / d=2 34.82 / d=3 35.70 / d=5 27.29; plain 30.98.
# 6-expert (SUPERROC_ROUTED_EXPERTS=6) ХУЖЕ на APU: 26.10 (d4) / 32.92 (d2).

# --- 2) Tiel-Coder-35B-A3B ROCmFP4 STRIX_LEAN → 30.82 ± 0.11 (MTP-головы нет) ---
$BIN bench -m "$TIEL" -p 512 -n 128 -r 3
# Super Roc vs ROCmFPX на этом же файле: 30.82 vs 25.60 (+20% ядра Super Roc).

# --- 3) НЕ поддерживается: Qwen4-35B-A3B IQ-кванты ---
# «Unsupported GGUF storage type 17» — Super Roc читает только K-кванты/Q8/ROCmFP4.

# --- Serve (интерактив) ---
# $BIN serve --host 127.0.0.1 --port 8080 llm -m "$KAT" --served-model-name kat-coder --context 4096 --speculative mtp -d 4 --min-draft-tokens 1

# Замечания:
# - Эталон KAT на MAX+395: 84.7 gen / 107.3 code → скейл ×0.47 (120/256 GB/s) ≈ 40 — мы на пределе теории.
# - d=4 оптимум НА 860M (в отличие от rdna-boosts llama.cpp, где n=1) — ядра Super Roc дешевле на verify.
# - llama-bench-протокол (-p 512 -n 128 -r N) совпадает по форме с нашим, но числа не кросс-сравнимы
#   (разные промпты/шаблон); для финальной таблицы используем внутренние метрики каждого движка.
