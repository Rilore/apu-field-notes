#!/bin/bash
# Чемпионы gfx1152 как OpenAI-серверы для OpenCode.
# Конфиг: ~/.config/opencode/opencode.json — providers: tiel (8081), kat (8082), qwen4 (8083).
# usage: ./serve-champions.sh tiel|kat|qwen4|stop-all|status
#
# Замеры (2026-12-06, rebench-20261206):
#   tiel  = Tiel-Coder-35B-A3B MTP UD-IQ3_XXS + r438-fork Vulkan, draft-mtp n=1 → 40.2 tok/s (34.2 @128k)
#   kat   = KAT-Coder-V2.5-Dev MTPq8 ROCmFP4 + Super Roc d=4 → 39.2 tok/s (33.6 @128k)
#   qwen4 = Qwen4-35B-A3B UD-IQ2_XXS + MTP-head Q8, r438-ROCm, -lzm on → 27.8 tok/s
# 2026-12-06 (вечер): контекст 131072 (128k) у всех трёх; llama-server --parallel 1
#   (иначе KV × 4 слота); у Super Roc -c — контекст на сессию.
# ВАЖНО: одновременно держать в памяти можно только ОДИН (30 GB RAM / GTT 24 GB) —
# скрипт убивает предыдущий сервер своего порта перед стартом.
set -u
MD=$HOME/Проекты/qwen4-models
VK=$HOME/Проекты/rdna-build/build-r438-vk/bin/llama-server
ROC=$HOME/Проекты/rdna-build/build-r438/bin/llama-server
SR=$HOME/Проекты/superroc/build-gfx1152/superroc
KAT=$MD/kat-coder-superroc/KAT-Coder-V2.5-Dev-Abliterated-MTPq8-Q4_0_ROCMFP4_STRIX_LEAN.gguf

kill_port() {
  local pid
  pid=$(ss -tlnp 2>/dev/null | awk -v p=":$1\$" '$4 ~ p' | grep -oP 'pid=\K[0-9]+' | head -1)
  if [ -n "${pid:-}" ]; then kill "$pid" 2>/dev/null; sleep 3; echo "stopped pid $pid (port $1)"; fi
}

# guard: вытеснить page cache и проверить MemAvailable до старта (OOM 2026-12-06: KAT упал при 13.9 GB available)
prep_mem() {
  local need_gb=$1
  python3 $HOME/Проекты/qwen4-notes/scripts/tools/evict-model-cache.py >/dev/null 2>&1
  local avail_kb
  avail_kb=$(awk '/MemAvailable/ {print $2}' /proc/meminfo)
  if [ "$avail_kb" -lt $((need_gb * 1024 * 1024)) ]; then
    echo "ОШИБКА: доступно только $((avail_kb / 1024 / 1024)) GB RAM, нужно ~${need_gb} GB." >&2
    echo "Закрой другие тяжёлые процессы (или serve-champions.sh stop-all) и повтори." >&2
    return 1
  fi
  echo "RAM OK: $((avail_kb / 1024 / 1024)) GB доступно (нужно ~${need_gb} GB)"
}

case "${1:-help}" in
  tiel)
    kill_port 8081
    prep_mem 14 || exit 1
    nohup "$VK" -m "$MD/tiel-mtp-iq3xxs/Tiel-Coder-35B-A3B-MTP-UD-IQ3_XXS.gguf" \
      -a tiel-mtp-iq3xxs --host 127.0.0.1 --port 8081 \
      -ngl 99 -fa on -c 131072 --parallel 1 -ctk q8_0 -ctv q8_0 \
      --spec-type draft-mtp --spec-draft-n-max 1 \
      > /tmp/opencode/serve-tiel.log 2>&1 &
    echo "Tiel PID $! → http://127.0.0.1:8081/v1 | лог: /tmp/opencode/serve-tiel.log"
    ;;
  kat)
    kill_port 8082
    prep_mem 22 || exit 1
    nohup "$SR" serve -p 8082 llm -m "$KAT" \
      --served-model-name kat-coder-mtpq8 -c 131072 \
      --speculative mtp --mtp-model "$KAT" \
      -d 4 --min-draft-tokens 1 \
      > /tmp/opencode/serve-kat.log 2>&1 &
    echo "KAT PID $! → http://127.0.0.1:8082/v1 | лог: /tmp/opencode/serve-kat.log"
    ;;
  qwen4)
    kill_port 8083
    prep_mem 24 || exit 1
    nohup "$ROC" -m "$MD/ud-iq2_xxs/UD-IQ2_XXS/Qwen4-35B-A3B-UD-IQ2_XXS-00001-of-00002.gguf" \
      -a qwen4-iq2xxs-mtp --host 127.0.0.1 --port 8083 \
      -md "$MD/qwen4-mtp-head/MTP/mtp-Qwen4-35B-A3B-Q8_0.gguf" --spec-type draft-mtp \
      -ngl 99 -fa on -ctk q8_0 -ctv q8_0 -c 131072 --parallel 1 -lzm on \
      > /tmp/opencode/serve-qwen4.log 2>&1 &
    echo "Qwen4 PID $! → http://127.0.0.1:8083/v1 | лог: /tmp/opencode/serve-qwen4.log"
    ;;
  stop-all)
    kill_port 8081; kill_port 8082; kill_port 8083
    ;;
  status)
    ss -tln | grep -E ":808[123] " || echo "чемпионы не запущены"
    ;;
  *)
    grep '^#' "$0" | head -3; echo "usage: $0 tiel|kat|qwen4|stop-all|status"
    ;;
esac
