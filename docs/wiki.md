# Qwen4-35B-A3B — исследование и план оптимизации

Дата: 2026-12-04. Цель: максимальная производительность на ноутбуке (≥50 tok/s генерации), контекст 128K+.

## Железо
- CPU: AMD Ryzen AI 7 350 (8 cores / 16 threads, boost ~5.1/5.4 GHz)
- GPU: Radeon 860M (RADV KRACKAN1), общий RAM, ~30 ГБ (24 ГБ свободно)
- RAM: 30 GiB (24 GiB доступно, swap 30 GiB)
- Диск: ~813 ГБ свободно
- ОС: Linux x86_64

## Модель (Qwen/Qwen4-35B-A3B, Apache-2.0)
- MoE: ~35B main params, ~3B active (~3.8B), + 20.5B PLE (n-gram embedding), + 2B MTP → ~56-57B total
- Architecture: `qwen4exp` (hybrid Gated DeltaNet + Qwen Sparse Attention), 40 layers, 256 experts (8 routed + 1 shared)
- Hidden dim 2048, embedding 248320 padded, MTP 1 layer (draft_num_predict: 4)
- Native context: 1,048,576 tokens
- Vision encoder (mmproj), video support
- Day-0 support: llama.cpp, vLLM, SGLang, MLX, Ollama
- Репо весов: `unsloth/Qwen4-35B-A3B-GGUF` (GGUF, unsloth + MTP), `ggml-org/Qwen4-35B-A3B-GGUF` (Q4_K_M/Q6_K/Q8_0), `bartowski/Qwen4-35B-A3B-GGUF`

### Доступные кванты (unsloth, 2-part файлы)
| Квант | Размер | Комментарий |
|---|---|---|
| UD-IQ1_S | ~21.8 GB | очень низкое качество |
| UD-IQ2_S | ~25.9 GB | 2-бит, сильно низкое |
| UD-IQ3_S | ~29.3 GB | 3-бит |
| UD-IQ4_NL | ~32.7 GB | 4-бит (хуже IQ4_XS) |
| UD-IQ4_XS | ~32.2 GB | 4-бит |
| UD-Q3_K_XL | ~34.9 GB | 3-бит |
| UD-Q4_K_M | ~35.2 GB | 4-бит, default выбор |
| UD-Q5_K_M | ~42.4 GB | 5-бит |
| UD-IQ4_NL / Q4_K_S (bartowski) | ~37 GB | |

Оценки: для 30 ГБ ноутбука лучшие кандидаты — UD-IQ3_S (29.3 ГБ, рискованно), UD-IQ2_S (25.9 ГБ, запас).

## Стратегия
- Движок: llama.cpp (Vulkan) — лучший вариант для iGPU; fallback — CPU.
- Тесты: llama-bench + llama-server (TTFT, E2E).
- Квант: начать с UD-IQ3_S, при нехватке памяти — UD-IQ2_S/IQ1_S.
- Контекст: 32K–64K базово, 128K проверить отдельно.
- Ожидание честно: 50 tok/s на Ryzen AI 7 350 + Radeon 860M скорее всего НЕ достижимо (ожидаем 10–25 tok/s).

## Дневник
### 2026-12-04
- Созданы заметки. Железо подтверждено.
- llama.cpp собирается (Vulkan). Скачивается UD-IQ3_S в /home/user/Проекты/qwen4-models/ud-iq3_s

### 2026-12-04 — ресерч движков (Basalt/Strata/vLLM)
- Basalt: C++/CUDA engine (NVIDIA). Benchmark: 180 tok/s decode на RTX 5090 400W, +21% vs Strata, ~1.4-1.7x llama.cpp. Поддержка Qwen3.8-Flash-Next; режимы peer/layer-split для 2 GPU. Не для Radeon 860M (не CUDA).
- Strata: GPU-only engine (NVIDIA), Layer-split для многих запросов. Не для iGPU AMD.
- vLLM: возможно на AMD ROCm, но для 30GB RAM iGPU не оптимален; llama.cpp Vulkan — лучший вариант.
- Вывод: для Radeon 860M + Linux — llama.cpp (Vulkan). Basalt/Strata/vLLM отклонены.

### 2026-12-04 — ресерч Basalt/Strata (обновлено)
**Basalt** (github goodmai/basalt / jesdga95/basalt): C++/CUDA-only (Blackwell/NVIDIA GPU). 180 tok/s на RTX 5090 400W. Не для AMD.
**Strata** (github Niko1221/Strata, docs/AMD_HIP.md): engine с HIP backend для AMD Radeon. Linux: RX 7900 XTX (gfx1100), RX 9070/9070 XT, Radeon AI PRO R9700 (gfx1201, maintained), RX 9060 XT (gfx1200), RX 7800/7700 XT (gfx1101), 780M/760M (gfx1103, opt-in).
- Krackan (860M/840M = gfx1152): named but NOT supported by setup; "Builds with a warning; portable kernels; no report; setup does not install for it" (#1625).
- Strix Point (890M/880M = gfx1150): builds unvalidated; decode 15-19 tok/s on MINISFORUM N5 PRO (gfx1150, gfx1150-hipblaslt-100401.txt для 1.5-1.7x ускорения prompt).
- Our Radeon 860M = gfx1152. Unified memory, 8 GB VRAM pool (GTT), shared with CPU.
- Strata на gfx1152: возможно, сборка 10-20 мин, но без портов, «portable kernels», setup не установит.
- Система имеет /opt/rocm 7.16.0 (hipcc, hipblaslt, amdgpu kernel driver) — это нужно для Strata --backend hip.
Вывод: Strata — перспективный кандидат; llama.cpp Vulkan — безопасный базовый вариант.

### 2026-12-04 — ресерч движков с поддержкой AMD iGPU

**llama.cpp**
- ROCm backend: официально с Ryzen AI 300 (gfx1152) — rocBLAS gfx1152 в ROCm 7.2 НЕ shipped (gotcha), нужен workaround. Vulkan backend: через RADV driver, works everywhere.
- Unified memory: GTT pool shared with OS; реальный GTT 32 GB on Framework-class machines.
- Framework laptop example (Ryzen AI 7 350, gfx1152): ROCm 7.2 + llama.cpp, Q4_K_M 30B-class ~18GB loads in seconds; 32GB GTT pool.
- HSA_OVERRIDE_GFX_VERSION=11.0.0 workaround mentioned for Strix Point iGPU in docker.

**Strata** (HIP backend)
- gfx1152 Radeon 860M: portable kernels, no tuning tables, no report. Built by hand with `-DSTRATA_ENABLE_HIP=ON -DCMAKE_HIP_ARCHITECTURES=gfx1152`. ~10-20 min build.
- gfx1150 numbers: decode 15-19 tok/s, prompt 124-226 tok/s.

**FastFlowLM (FLM)** — AMD ROCm project, built exclusively for Ryzen AI. NPU-first, with HIP EP backend for iGPU (since v1.0.13). 17 MB runtime, supports MoE, up to 256k context. Open question: does it support Qwen4-35B-A3B? Requires Ryzen AI 300/7000/8000 with XDNA2 NPU. NPU support may not cover MoE Qwen4 arch.

**Lemonade** (AMD ROCm stack): server app for GGUF/ONNX models, GPU+NPU hybrid, built on llama.cpp + ONNXGenAI. Popular for Ryzen AI.

**vLLM** — supported on AMD RDNA via ROCm (Docker images), but needs discrete GPUs (gfx1201) for good perf; gfx115x/Strix Halo not standard.

** SGLang** — gfx1151 image exists (rocm/sgl-dev:*-gfx1151*); gfx1152 not covered.

**Ollama** — ROCm support for AMD GPUs; Vulkan fallback (--vulkan=radv).

**Lemonade Server / llama.cpp Vulkan / Strata** — practical candidates for Radeon 860M. Strata = best performance potential (if gfx1152 build works); llama.cpp = safest baseline; FLM/Lemonade = Ryzen-AI-focused, worth testing Qwen4 support.

### 2026-12-04 — Strata сборка gfx1152 + оптимизация (deep research)
**Strata built for gfx1152 successfully** (after patching two kernel files for portable dot4 path: rdna_mmvq.cu, rdna_gr.cu — gfx1152 lacks sudot4/sdot4). Binary: /home/user/Проекты/strata/build-hip/strata (0.1.73). Supports qwen4exp (Qwen4 family) and qwen35moe. ROCm 7.16.0 at /opt/rocm.

**Research findings (subagent ses_dbea0ab87ffepk32pzSlQKIW6J):**
- llama.cpp: Vulkan preferred over ROCm for gfx1152 iGPU. Flags: -ngl 99, --n-cpu-moe 10-14, -fa on, -ctk q8_0 -ctv q8_0, --no-op-offload, --no-mmap, --parallel 1, -b 2048 -ub 1024, --jinja. Qwen4: lazy mode + -ot per_layer_token_embd=CPU (PLE/engram disk-resident).
- MTP speculative: --spec-type draft-mtp --spec-draft-n-max 2 (expect ~1.2-1.4x); n=3 for code.
- GTT tuning: amdgpu.gttsize=24576 ttm.pages_limit=6291456 ttm.page_pool_size=6291456 + radv_enable_unified_heap_on_apu=true. Current: ttm.pages_limit=6291456.
- Realistic numbers: iGPU Vulkan llama.cpp ~15-40 tok/s decode (low ctx); NPU FastFlowLM ~11-17 tok/s; 50 tok/s NOT achievable on this machine. Honest target: ~20-30 tok/s with MTP+3-bit+short ctx.
- Quants: UD-Q4_K_XL / IQ4_XS ~15-22GB best fit for 30GB RAM. IQ1_S is the smallest (21.8GB) that fits alongside OS. IQ3_S (29.3GB) too big.
- 50 tok/s requires much bigger GPU. Document honestly.

**Model choice:** UD-IQ1_S (~21.8GB) downloaded ( IQ3_S cancelled due to RAM).

### 2026-12-04 — ресерч альтернативных моделей (Параллельный сабагент)

**Ternary-Bonsai-2.5-27B** (prism-ml/Ternary-Bonsai-2.5-27B-GGUF): 27B dense, 1.76-bit ternary, 24.35B LM + 0.47B vision + 2.54B embed. 262K ctx. GGUF: PTQ1_0 5.99GB, PQ2_0 7.25GB (mtp 7.49), Q2_0 7.67GB (mtp 7.91). Q2_0 runs stock llama.cpp. ~6-8GB — отлично для 30GB RAM. Speed (NVIDIA): PQ2_0 143 tok/s @RTX 5090; MTP +1.5-1.8x. Agentic coding 90% FP16.
**Inkling-2-Mini** (thinkingmachines): 26.4B params, 3.4B active, 128 experts (8 active), 24 layers, 1M ctx, Apache 2.0. Strata SQ packs: SQ-10 10.47GB / SQ-15 14.35GB / SQ-20 19.35GB (SQ-20 = same-word as base; SQ-15 96.68%). Unsloth: IQ1_S 7.76 / IQ2_XXS 8.49 / Q2_K_XL 9.14 / IQ3_XXS 11.66 / Q4_K_M 16.61 / Q4_K_XL 17.63. GSQ-RCO: IQ2_S 8.98 / Q2_K_XL 9.79 / IQ3_XXS 10.61 / IQ3_S 11.43. Best MoE fit for 30GB.
**Qwen3.8-27B** (unsloth): dense 27B, 16×(3×Gated DeltaNet→FFN → 1×Gated Attn→FFN), 262K native/1M extensible, MTP 1 layer. Q4_0 16GB, IQ1_S 6.19 / IQ2_S 8.42 / Q2_K_XL 9.95 / IQ3_S 12.04 / Q4_K_M 16.56. GSQ-RCO: IQ2_XS 8.42 / IQ2_S 9.26 / IQ3_XXS 10.09 / IQ3_S 11.77.
**Qwen3.8-Flash-Next** (qwen4exp, ISTA-DASLab): MoE 125B total / 6B active + 51B n-gram (20M table) + 4B MTP; 512 experts, 10 routed + 1 shared; 262K native / 1M. GSQ-RCO: Q2_0 66.4GB / IQ2_XS 68.0 / IQ3_XXS 75.8 / IQ3_S 83.6 (resident shard1: 37.6-54.8GB) — НЕ влезает в 30GB. Q2_0 speed: 367.5 prompt tok/s, 93.8 decode (llama.cpp, reference).
**GSQ-RCO quantization** (ISTA-DASLab): GSQ (Gumbel-Softmax scalar quant) + RCO (Riemannian Constrained Optimization over tensor types). Per-tensor type choice: dense IQ4_XS..Q8_0, gate/up IQ1_S..IQ3_S, down Q2_0..IQ4_NL. Output: non-uniform GGUF. Recommended: IQ3_S 3.50bpw ≈ 99.2% task avg (within 1.0pt of base). IQ2_S 2.75bpw ≈ 94.3%.

**Выбор для 30GB RAM + Radeon 860M:**
- Лучшее соотношение qualité/GB: Ternary-Bonsai-2.5-27B (Q2_0 ~7.7GB, stock llama.cpp) — но это dense, не MoE.
- Лучший MoE-fit: Inkling-2-Mini GSQ-RCO IQ2_S (~9GB) / unsloth Q2_K_XL (~9.1GB).
- Qwen4-35B-A3B (UD-IQ1_S ~21.8GB) — тоже подходит, но уже скачал; но Strata не поддерживает qwen4exp? (strata --families = qwen4exp qwen35moe — поддерживает).
- Qwen3.8-Flash-Next — НЕ влезает (shard1 37.6+GB).
- 50 tok/s на этом железе реалistic ~20-30 tok/s даже на малой модели; Ternary-Bonsai на 860M вряд ли даст больше 30-40.

### 2026-12-04 — скорость скачивания моделей (ресерч)
- huggingface_hub 2.5.0 + hf_xet 1.8.0 — уже используется (all transfers via Xet since 0.32.0).
- hf_transfer / HF_HUB_ENABLE_HF_TRANSFER — removed in v1.0, ignored. Do NOT use.
- HF_XET_HIGH_PERFORMANCE=1 — high bandwidth + ≥64GB RAM only; NOT for this machine (30GB RAM) — can slow down.
- Default hf_xet: chunk-based, adaptive concurrency 1→64 streams; saturates line on most machines.
- hf download --dry-run to see what to fetch; --include/--exclude per-file.
- HF_HUB_DOWNLOAD_TIMEOUT=30 (default 10s) if slow link.
- hf-speedtest: hf extensions install julien-c/hf-speedtest && hf speedtest — measure CDN baseline.
- aria2c -x 8 -s 8 -c for direct URLs — only helps single-connection-limited files; not for Xet.
- Resume = rerun same command; .incomplete files are picked up.
- NOTE: нашей загрузке UD-IQ1_S: уже использует Xet; тормозит сеть, не клиент. Наша линия ~3-20 MB/s.

### 2026-12-04 — форки llama.cpp для AMD (ресерч)
Ключевые форки:
1. **HarshaVardhan3002/ROCmFPX** — Vulkan/HIP fork, низкий бит weight types (Q2_0_ROCMFPX 2.5bit, Q1_0_ROCMFPT 1.75bit, ROCMIQ2_XXS 2.06bit, ROCMIQ1_S 1.56bit, Q4_0_ROCMFP4_FAST, ROCMI4); Strix Halo kernels; Vulkan recommended (all fast kernels Vulkan). Stock llama.cpp + ROCmFPX formats.
2. **SelfRef/llama.cpp-rdna** — RDNA3/RDNA3.5 Vulkan fork (7900 XTX, 7800 XT, Strix Halo gfx1151) + ROCmFPx formats + measured RDNA3 patches (coopmat1 FA P-fragment hoist, query-major Psh store, coopmat pad-2 gate, delta-net concat-transpose, UMA readback guard). 7900 XTX 6 patches: 76.2→76.2 / prefill 818.6→843.6 t/s. Strix Halo: decode 26-28→44-45 tok/s with MTP (Qwen3.8-Flash-Next UD-IQ4_XS), 44-45 tok/s MTP / 26-28 without.
3. **stew675/llama-cpp-rdna-boosts** — 18 patches + 1 temp; RDNA3/3.5/4; MTP, GDN block prefill, BF16 KV + WMMA flash attention, fused MoE+k-quant decode, Qwen3.8-Flash-Next support; tested R9700 (gfx1201): decode ~55 tok/s, prefill ~1300 t/s (Qwen3.8-27B Q6_K_L + MTP). Container: ghcr.io/stew675/llama-cpp-rdna-boosts (server-rocm-10.2 / 7.14.1; ROCm 10.1 реcедуй). Caution: AI-written, no upstream merges, gfx1103 report shows prefill +15%/decode +3%.
4. **ftoleedo/biasi (Biasi-ROCm)** — prebuilt llama.cpp with custom HIP kernels for Strix Halo gfx1151 (MoE experts on WMMA, sparse attention, Gated DeltaNet, hyper-connections, fused norms, MTP). 128GB Strix Halo numbers: 44-45 tok/s MTP decode (Qwen3.8-Flash-Next IQ4_XS), prefill ~1010-1055 t/s. NOT gfx1152-built (gfx1151 only).
5. **AMD-Ecosystem/llama.cpp releases** — official ROCm multiarch nightlies: gfx1100/1101/1102/1103/1150/1151/1152/1153, TheRock runtime, 2026-11-01. **gfx1152 supported officially** — прямая альтернатива нам. Releases: gfx11-rocm-nightly-*. Binaries only; no build needed. THIS is the most relevant for Radeon 860M (gfx1152).
6. **daimonionnn/amd-rocmfpx-for-win** — Windows; ignore.
7. Qwen3.8-Flash-Next on Strix Halo (ftoleedo): IQ4_XS 87 GiB @128GB gfx1151: decode 44-45 tok/s MTP, 26-28 without; prefill ~1010-1055 t/s. Upstream llama.cpp: 190-290 pp, 14-21 tok/s decode, no MTP for this arch.
8. **llama.cpp × AMD Benchmark dashboard** (HF blog 2026-11-26) — tracks PP512/TG128 across builds for 8060S (gfx1151) and R9700S (gfx1201).

Вывод: gfx1152 (наш 860M) официально покрыт AMD-Ecosystem nightly ROCm builds. SelfRef/llama.cpp-rdna и SelfRef/exllamav3-rdna и ROCmFPX — альтернативные Vulkan-форки. Biasi/gfx1151 — не для gfx1152.

### 2026-12-04 — Tiel-Coder-35B-A3B (альтернатива)
**Tiel Coder 35B-A3B** (peculiar-ragdoll/Tiel-Coder-35B-A3B-GGUF, MIT, qwen35moe, Ornith-1.5-35B-A3B base, Sharp template):
- Architecture: qwen35moe (35B total, A3B active, 40 blocks, 256 experts, d_model 2048, 262K ctx), MoE.
- MTP variants exist (Tiel-Coder-35B-A3B-GGUF-MTP, 0.4B MTP head, Sharp template).
- Quants (unsloth dynamic + own imatrix):
  - 2-bit: UD-Q2_K_XL 12.3 GB (MTP 12.7 GB)
  - 3-bit: UD-IQ3_XXS 13.2 GB (MTP 13.6), UD-IQ3_S 13.7 GB (MTP 14.1), UD-Q3_K_XL 16.8 GB (MTP 17.2)
  - 4-bit: UD-IQ4_XS 17.7 GB (MTP 18.1), UD-Q4_K_S 20.9 GB (MTP 21.3), UD-Q4_K_XL 22.4 GB (MTP 22.7)
  - 5-bit: UD-Q5_K_S 24.9 GB (MTP 25.3), UD-Q5_K_XL 26.6 GB (MTP 27.0)
  - 6-bit: UD-Q6_K_XL 31.8 GB (MTP 32.2)
  - 8-bit: UD-Q8_K_XL 38.5 GB (MTP 38.8)
- Fit column (combined RAM+VRAM): UD-Q4_K_S 20.9GB fits 24GB (tight); UD-Q4_K_XL 22.4GB fits 24GB (snug) comfortable on 32; UD-IQ4_XS 17.7GB — most headroom; UD-IQ3_XXS 13.2GB (the 16GB pick).
- Benchmarks (SWE-bench-Live): Tiel 12/25, 8.6 min vs Opus 4.6 medium, Dirk 15/25 at 20.1 min, Nail 12, stock Qwen3.6-35B-A3B 8. Multi-turn conversation Claw-Eval 67.2; MMLU-Pro 73.7 (bad at trivia). SWE-bench: 12 of 25 vs Dirk 15.
- No MTP head in non-MTP GGUFs (MTP only in -MTP repos).
- IsValorum/Tiel-Coder-35B-A3B-APEX-I-MiniPlus-V2.1-GGUF: 36B, 3.43bpw, 15.23GB + 0.61GB mmproj, apex-quant (custom imatrix).
- ROCmFP4 variants (kingjones777, ramon-balaguer): Q4_0 18.6GB / 17.32GiB, 4.29bpw, TYPE_101, gfx1151 only; measured on gfx1151 (Strix Halo), not gfx1152.
- Recommendation: UD-IQ4_XS (17.7GB) or UD-IQ3_S (13.7GB) for 30GB RAM. 4-bit Q4_K_XL 22.4GB snug at 24GB.
- Tiel-Coder MTP: 22.7GB (Q4_K_XL-MTP) — snug 24GB.

### 2026-12-04 — План форков llama.cpp (добавлено в план)
- [x] SelfRef/llama.cpp-rdna — клон в /home/user/Проекты/llama.cpp-rdna (RDNA3/3.5 Vulkan + ROCmFPx)
- [ ] HarshaVardhan3002/ROCmFPX — клон в /home/user/Проекты/ROCmFPX (Vulkan/HIP, ROCmFPX types)
- [ ] stew675/llama-cpp-rdna-boosts — клон в /home/user/Проекты/llama-cpp-rdna-boosts (18 patches, HIP)
- [ ] AMD-Ecosystem/llama.cpp releases — официальные multiarch ROCm nightlies gfx1152 (binary only, no build)
- Сборка форков: SelfRef/llama.cpp-rdna (Vulkan, gemma/gpt-oss), ROCmFPX (Vulkan+HIP), rdna-boosts (HIP/amd-rocm-boosts)
- Baseline без форков: llama.cpp build-vulkan (12984)

### 2026-12-04 — План форков (обновлено)
- [x] SelfRef/llama.cpp-rdna — клон в /home/user/Проекты/llama.cpp-rdna
- [ ] HarshaVardhan3002/ROCmFPX — клон (фоново)
- [ ] stew675/llama-cpp-rdna-boosts — клон (фоново)
- [x] AMD-Ecosystem/llama.cpp releases — официальный binary: llama-gfx11-rocm-nightly-20261101-ubuntu-rocm-multiarch-x64.tar.gz (782 MB, ROCm 10.1.0a20260822, llama.cpp 16276, multiarch gfx110x+gfx115x, gfx1152 included). Загрузка начато в фоне: qwen4-notes/rocm-nightly.tar.gz
- Baseline без форков: llama.cpp build-vulkan (12984)

- [x] HarshaVardhan3002/ROCmFPX — клон в /home/user/Проекты/ROCmFPX
- [x] stew675/llama-cpp-rdna-boosts — клон в /home/user/Проекты/llama-cpp-rdna-boosts

### 2026-12-04 — Практика на маленькой модели (запущено)
- Модель: unsloth/Qwen3.8-27B-GGUF, UD-IQ2_S (~8.4 GB) — dense 27B, без MTP/engram, llama.cpp baseline.
- Загрузка в фоне (процесс новая): /home/user/Проекты/qwen4-models/qwen3.8-27b-iq2_s
- План: после скачивания запустить llama-bench (Vulkan baseline + ROCm nightly), записать tok/s:
  - Vulkan: /home/user/Проекты/llama.cpp/build-vulkan/bin/llama-bench -ngl 99 -fa on -ctk q8_0 -ctv q8_0 -c 4096
  - ROCm nightly: /home/user/Проекты/rocm-nightly/llama-bench -ngl 99 -fa on (gfx1152)
- Зачем: проверить инфраструктуру бенча до основной модели UD-IQ1_S (если сеть стабильна).

### 2026-12-04 — Файнтюны/квантизации альтернативных моделей (для нашего железа 30GB RAM + iGPU gfx1152)

**Qwen3.8-27B** (dense 27B, qwen35 arch):
- Unsloth UD-IQ2_S: 8.42 GB (top-1 84.9%, KLD 0.128, bartowski: 93.64%? — разные источники). UD-IQ4_XS: 14.25 GB (top-1 ~94.2%). UD-Q4_K_M: 16.5 GB (top-1 95.6%). UD-Q4_K_XL: 17.7 GB (96.02%).
- GSQ-RCO (mainline llama.cpp, ISTA-DASLab): IQ2_XS 7.84GB / IQ2_S 8.62GB (93.64%) / IQ3_XXS 9.40GB (94.38%) / IQ3_S 11.00GB (99.43% task-avg, 3.50bpw). Variants with MTP head +~0.3GB. Best quality/size: GSQ-RCO IQ3_S 11.0GB (99.4%).
- Bonsai 2 (Ternary, PrismML fork only, not mainline): PTQ1_0 5.54GB / PQ2_0 6.71GB. Needs PrismML llama.cpp fork.
- bartowski quants: Q4_K_M 17.44GB (KLD 0.0139, top-1 95.0%).
- Atomic AD-IQ3_S 13.84GB (92.41%) / AD-IQ4_XS 16.51GB (95.39%).
- Вывод для 30GB: GSQ-RCO IQ3_S 11.0GB или UD-Q4_K_M 15.4GB (4-bit, 96%); UD-IQ2_S 8.4GB — слабый 2-bit, для маленькой практики ок.
- Note: MTP heads входят в файлы Unsloth (+1.37GB Q4_0 extra file exists); GSQ-RCO has separate -mtp variants.

**Tiel-Coder-35B-A3B** (MoE 35B/A3B, qwen35moe, 40 blocks, 256 experts, 262K ctx, Sharp template, Ornith-1.5-35B-A3B base):
- Quants (unsloth dynamic + own imatrix, MIT): Q2_K_XL 12.3GB / IQ3_XXS 13.2 / IQ3_S 13.7 / Q3_K_XL 16.8 / IQ4_XS 17.7 / Q4_K_S 20.9 / Q4_K_XL 22.4 / Q5_K_XL 26.6 / Q6_K_XL 31.8 / Q8_K_XL 38.5. MTP = +0.4-0.5GB (MTP repo: IQ3_XXS 13.6GB, IQ4_XS 18.1GB, Q4_K_XL 22.7GB).
- Memory at 8K ctx: IQ3_XXS 14.5GB; IQ3_S 15.0GB; Q4_K_XL 23.6GB.
- Fine-tunes: Tiel-Coder-35B-A3B-MTP (same quants + 0.4GB head); Cyber-Tiel-Coder-35B-A3B (huihui-abliterated, same tiers, imatrix cyber-weighted). No other major fine-tunes found.
- SWE-bench-Live 12/25; Claw-Eval 67.2; MMLU-Pro 73.7.
- Вывод: UD-Q4_K_XL 22.4GB (4-bit, 96%-class) — tight на 24GB; IQ4_XS 17.7GB — лучший headroom; IQ3_S 13.7GB — если нужен компактный.
- **Tiel-Coder UD-IQ4_XS (17.7GB) + MTP (18.1GB)** — хороший выбор (MoE + 262K ctx + 4-bit).

**Inkling-2-Mini** (26.4B MoE, 3.4B active): SQ-10 10.47GB / IQ2_S 9.0GB / IQ2_XXS / IQ3_S (не проверено размер) / SQ-20 19.35GB. Uses spec-type draft-mtp.

**Ternary-Bonsai-2.5** (dense 27B, ternary): Q2_0 7.67GB, PTQ1_0 5.54GB — PrismML fork only. Not for Vulkan/ROCm nightly baseline.

**Qwen4-35B-A3B** (основной, unsloth): UD-IQ1_S 21.8GB / IQ2_S 25.9 / IQ3_S 29.3. Engram lazy-load. NOT for 24GB RAM — IQ1_S tight.

**Вывод для нашей 30GB машине (Vulkan/ROCm nightly + iGPU):**
- Практика на маленькой модели: Qwen3.8-27B-GSQ-RCO IQ3_S 11.0GB (mainline llama.cpp, 99.4% quality) — лучше UD-IQ2_S (8.4GB, слабее).
- Основной запуск Qwen4-35B-A3B UD-IQ1_S 21.8GB — tight на 24GB free RAM; engram Lazy.
- Альтернатива: Tiel-Coder UD-IQ4_XS 17.7GB (MoE, 4-bit, 262K ctx) — лучший баланс headroom+качество для 24GB.

### 2026-12-05 — Обновления: Qwen4 в llama.cpp v1.1.1, замер IQ3_XXS на Vulkan

Обновления (12.4-12.5):
- llama.cpp v1.1.1 stable (b12969/74e7f44, Dec 4 2026): Qwen4 (PR #33626, merged Dec 3). Также adds Amazon-FMR/Ergo, MiniCPM5 MoE, Apertus v1.5, clef-omni, DFlash2 for Inkling-2-Mini. ggml v1.2.0.
- Наш build-vulkan (12984) уже включает Qwen4 (post-b12969) → работает (замер ниже).
- AMD ROCm nightly binary (build 11875, commit 1627692ce) УСТАРЕЛ: не знает pre-tokenizer 'qwen4' → не работает. Пришёл из rocm-nightly, qwen4-unsupported. НЕ использовать для Qwen4.
- rdna-boosts (stew675): Qwen4 поддержка добавлена temporary block 0301, r420 — первый рабочий релиз; r422 — container full-rocm-10.2-v18-81a22ceb7-r422. Targets gfx1150/gfx1151, gfx1152 НЕ подтверждён. Сейчас: r383 (block idx), fork point 919794500 (2026-11-20 re-base).
- SelfRef/llama.cpp-rdna — старые форки, не обновлены за день.
- Strata — нет Qwen4-поддержки (непроверено, возможно отсутствует).

Замеры (Vulkan build 12984, UD-IQ3_XXS 26.75 GiB, 56.38B params):
- pp512: 57.18 t/s (prefill)
- tg128: 4.62 tok/s (decode) — ГРЕОНКОСТНО медленно для 50 tok/s цели
- ROCm nightly: НЕ работает (unknown pre-tokenizer 'qwen4').

Итог: цель 50 tok/s НЕ достигнута/не проверена. Загрузка UD-IQ3_XXS (27G) скачалась hf cli быстро. Vulkan decode 4.62 tok/s. Следующие шаги: попытаться с rdna-boosts (r422) или пересобрать ROCm/Vulkan с qwen4 + gfx1152; ожидать поддержку gfx1152 в rdna-boosts.

### 2026-12-05 — rdna-boosts gfx1152 build + IQ2_XXS/IQ3_XXS замеры

Сборка rdna-boosts (r423, block 0301 Qwen4 включён) для gfx1152 с /opt/rocm 7.17.0:
- cmake -B build -DGGML_HIP=ON -DGGML_HIP_RCCL=1 -DGPU_TARGETS="gfx1152" -DGGML_HIP_GRAPHS=ON -DGGML_NATIVE=1 -DCMAKE_BUILD_TYPE=Release
- build: 5cd9881e3 (12886). Built successfully.

Замеры llama-bench (ROCm backend, gfx1152):
- UD-IQ3_XXS (26.75 GiB): НЕ САМБЛЁТСЯ — GTT expert store refusal (RLIMIT_MEMLOCK=8MB hard, needed ~2.7GiB; model doesn't fit: weights 27393.5 MiB > 90% cap 24589.1 MiB). Requires memlock raise or root. NOT RUNNABLE.
- UD-IQ2_XXS (21.78 GiB, 2.0625 bpw): pp512 99.52 t/s, tg128 5.01 tok/s.
- UD-IQ2_XXS (Vulkan build 12984): pp512 52.30 t/s, tg128 4.90 tok/s. (baseline)
- UD-IQ3_XXS (Vulkan build 12984): pp512 57.18 t/s, tg128 4.62 tok/s.
- Qwen4-35B-A3B MTP head (mtp-Qwen4-35B-A3B-Q8_0.gguf, 2.0GB, downloaded): llama-cli run on IQ2_XXS: Generation 4.4 t/s, no draft-draft lines in log, MTP appears NOT to engage visibly. Generation speed 4.4-5.0 tok/s across builds.

Verdict: goal 50 tok/s NOT reached. Decode stuck at ~5 tok/s on this iGPU (Vulkan/ROCm gfx1152) despite rdna-boosts gains on prefill (52→99.5 t/s). Prefill doubled; decode flat.

Blocking factors:
- 8MB hard RLIMIT_MEMLOCK prevents rdna-boosts GTT expert store for IQ3_XXS (27.4 GB). Only IQ2_XXS (22 GiB) fits.
- MTP head did not engage/give speedup (unclear; possible flag mismatch).
- Hardware: iGPU Radeon 860M decode bandwidth-limited; expectations: ~5 tok/s for 35B MoE at low context on gfx1152.

Next: (1) install rdna-boosts with proper ulimit (needs root/CAP_IPC_LOCK — user action); (2) investigate MTP flag correctness; (3) alternative: ngram spec-type (no draft model needed) to test quick gain.

### 2026-12-05 (evening) — MTP draft acceptance verified, no speedup
Test on UD-IQ2_XXS (ROCm/rdna-boosts build 12886):
- --spec-type draft-mtp --spec-draft-n-max 3, draft model = mtp-Qwen4-35B-A3B-Q8_0.gguf (2.0 GB)
- Draft loaded fine (weights 1903 + kv 7 + compute 768 + slack 192 = 2870 MiB reserve)
- Acceptance: 0.5 (17/34 tokens), mean len 2.42, acc rate (0.833, 0.333, 0.250)
- Result: Generation 4.7 t/s (vs 5.0 tok/s without spec) — NO speedup. ngram (n=4,m=3) also flat ~5.0 tok/s.
- GTT expert store refusal (IQ3_XXS) still blocking: weights 27393.5 MiB > 90% cap 24589.1 MiB; 8MB hard RLIMIT_MEMLOCK.

Verdict: 50 tok/s НЕ достигнуто. Hardware-bound: gfx1152 iGPU + iGPU VRAM 24GB. Decode ~5 tok/s across Vulkan and ROCm builds. Prefill 52 (Vulkan) / 99.5 t/s (ROCm boosts).
Blocker needing user action: raise RLIMIT_MEMLOCK (LimitMEMLOCK=infinity or CAP_IPC_LOCK) to run IQ3_XXS (26.75 GiB, quality-best) — or accept IQ2_XXS as the runnable best.

### 2026-12-05 (evening, cont.) — Qwen3.8-27B alternative (dense)
- Скачано: Qwen3.8-27B-UD-IQ2_S.gguf (7.83 GiB, 26.90B params) + UD-Q4_K_M (16.5 GB).
- Замеры IQ2_S (Vulkan 12984): pp512 18.87 t/s, tg128 1.67 tok/s.
- Замеры IQ2_S (ROCm rdna-boosts 12886): pp512 21.49 t/s, tg128 1.66 tok/s.
- Qwen4-35B-A3B UD-IQ2_XXS проигрывает по размеру, но ПОБЕЖДАЕТ по скорости: 99.52 pp512 / 5.01 tg128 (ROCm).
- Итог IQ3_XXS (27.4 GB): arena unavailable on gfx1152 (MOE_EXPERT_GTT_MLOCK=0 не помогает — streaming tier refused: "arena is unavailable on this device"). GTT store route dead on this iGPU.
- 50 tok/s: не достигнуто. Лучший запускаемый: Qwen4 UD-IQ2_XXS (5.01 tok/s, pp512 99.5 t/s).

### 2026-12-05 (evening, cont.) — FLM (FastFlowLM) route — Ryzen AI 350 NPU
Machine hardware: Krackan SoC (Ryzen AI 7 350), iGPU Radeon 840M/860M (gfx1152), XDNA2 NPU at /dev/accel/accel0 (amdxdna driver 0.10, FW 1.1.2.64). FLM (fastflow-sdk 0.1.0) installed in /tmp/venv-flm.

fastflow self-test: ALL PASS (device/ioctl/runtime/ABI/golden result).
flm validate: NPU found, platform aie2p; WARNING — memlock limit too low (8MB hard, needs 9GB). No way to raise (no CAP_SYS_RESOURCE in this session; prlimit fails: EPERM).

FLM models: NOT Qwen4-35B-A3B (no such tag). Closest MoE: qwen3.6-moe:35b-a3b (35GB download, 20.6 GB footprint, NPU2) and qwen3.8-mtp:27b (27GB, fp 16.8 GB, 4096 ctx). Neither downloaded yet.

Measured on NPU (memlock 8MB, warning tolerated):
qwen3.5:9b (9GB) — loaded in ~18 s: TTFT 3.26 s, prefill ~4.4-5.05 t/s, decode 3.05 tok/s. SLOW (expected higher on Ryzen AI 7 350). Root cause: 8 MB hard memlock (needs 9 GB) — FLM is de-rated.

Conclusion: FLM NPU route is NOT a 50 tok/s path here. llama.cpp/Vulkan+ROCm path stays the practical one, capped at ~5-6.7 tok/s decode.

FINAL (2026-12-05) RANKING (measured):
| Model | Engine | pp512 | tg128 | Size | Notes |
| Qwen4 UD-IQ2_XXS | Vulkan 12984 | 52.30 | 4.90 | 21.78 GiB | works, 50 tok/s НЕ достигнуто |
| Qwen4 UD-IQ2_XXS | ROCm rdna-boosts 12886 | 99.52 | 5.01 | 21.78 GiB | best Qwen4 |
| Qwen4 UD-IQ3_XXS | Vulkan 12984 | 57.18 | 4.62 | 26.75 GiB | rdna-boosts refuses (GTT arena unavailable on gfx1152) |
| Qwen3.8-27B UD-IQ2_S | Vulkan | 18.87 | 1.67 | 7.83 GiB | dense, slow |
| Qwen3.8-27B UD-IQ2_S | ROCm | 21.49 | 1.66 | 7.83 GiB | dense |
| Tiel-Coder UD-IQ3_XXS | ROCm | 86.20 | 6.56 | 12.29 GiB | MoE, best so far |
| Tiel-Coder UD-IQ3_XXS | Vulkan | 66.18 | 6.67 | 12.29 GiB | MoE |
| FLM qwen3.5:9b (NPU) | FLM NPU | ~5.0 | 3.05 | 9 GB | memlock 8MB de-rate |

Goal 50 tok/s: NOT reached — hardware-bound (gfx1152 iGPU + iGPU-memlimited NPU).

### 2026-12-05 (evening, cont.) — FLM diagnosis + Qwen3 official benchmarks
FLM official benchmarks (FastFlowLM v0.9.31, Ryzen AI 7 350 Kraken Point):
- Qwen3 0.6B: decode 66.5 (1k) / 57.5 (2k) / 44.5 (4k) / 31.0 (8k) tok/s — officially >30 tok/s at 8k context. That is what user got before.
- Qwen3 1.7B: 40.2 (1k) / 35.8 (2k) / 30.8 (4k) / 23.7 (8k) tok/s.
- Qwen3 4B: 19.6 / 18.1 / 16.3 / 13.7 tok/s.
- Qwen3 8B: 11.9 / 11.5 / 11.1 / 10.4 tok/s.
- Qwen3.8-27B (mtp): ~2.0-4.1 tok/s decode; ~105-113 t/s prefill; NOT >30 tok/s.
- Required: NPU firmware 1.1.x, kernel 7.0+, amdxdna, **memlock unlimited** (in /etc/security/limits.conf + reboot). Validate: flm validate shows Memlock Limit: infinity. Current: 8MB hard → de-rated (we measured qwen3.5:9b at 3.05 tok/s).
Conclusion: Qwen3.8-27B / Qwen4 MoE will NOT hit 50 tok/s on this machine (iGPU + NPU both limited: ~6.7 tok/s llama.cpp, ~5 tok/s FLM NPU with proper memlock for 0.6B/1.7B). >30 tok/s path = FLM NPU with small Qwen3/1.7B, memlock unlimited.

## Ternary-Bonsai-2.5-27B (Q2_0) — замеры 2026-12-05
- Vulkan (build 12984): pp512 93.86 t/s, tg128 10.94 t/s (q8_0 KV, fa on, ngl 99)
- ROCm rdna-boosts (build 12886): pp512 103.01 t/s, tg128 10.22 t/s
- Папка: qwen4-models/ternary-bonsai-q2_0/ (7.14 GiB видимый размер, 26.90B params)
- MTP (Q2_0-mtp, 7.91GB): файл скачан не был (PTQ1_0-mtp требует PrismML fork, не поддерживается на gfx1152)
- Итог: dense 27B ternary — 10-11 tok/s decode, НЕ 50. Не лучший decode на этом железе (у Tiel-Coder IQ3_XXS 6.67, но Bonsai плотнее предзагружен; всё равно << 50).

## 2026-12-05 — перепроверка после снятия memlock (ROCm rdna-boosts 12886, фа on, q8_0 KV)
- Tiel-Coder-35B-A3B UD-IQ3_XXS (12.29 GiB): pp512 441.18, tg128 **31.47** (было 6.56)
- Qwen4-35B-A3B UD-IQ2_XXS (21.78 GiB): pp512 538.45, tg128 **25.86** (было 5.01)
- Qwen4-35B-A3B UD-IQ3_XXS (27.4 GB): НЕ ЗАПУСТИТСЯ — arena unavailable на gfx1152, -lme auto даёт 2048 MiB floor, модель 27.4 GB не влезает
- Qwen3.8-27B UD-IQ2_S (8.03 GiB): pp512 111.40, tg128 **8.03** (было 1.66)
- Ternary-Bonsai-2.5 Q2_0 (7.14 GiB): pp512 103.01, tg128 10.22 / Vulkan 10.94
- Ternary-Bonsai Q2_0-mtp (7.55 GB): llama-cli ROCm, --spec-type draft-mtp --spec-draft-n-max 3: generation **12.8 t/s** (наивно +2.5 tok/s vs non-MTP 10.22) — ускорения нет
- ISTA-DASLab Qwen3.8-27B GSQ-RCO IQ2_S (8.61 GiB): pp512 102.45, tg128 7.42 (label report: IQ3_XXS/3.0625 bpw)
- ISTA-DASLab Qwen3.8-27B GSQ-RCO IQ3_S (10.95 GiB): pp512 112.40, tg128 6.90
- FLM NPU (после memlock infinity): qwen3:0.6b decode **104.87** t/s; qwen3:4b ~decode (обрезан), qwen3.5:9b decode **12.06** t/s
- Strata: собран (build-hip/strata 0.1.73, gfx1152 portable kernels, no tuning tables) — НЕ ТЕСТИРОВАН. Требует конвертацию в .strata pack (20-40 мин, ~110 GB disk) — тяжело; нет результатов.

## 2026-12-05 — Qwen4 кванты между IQ2_XXS и IQ3_XXS + Strata-тест
- UD-IQ2_XS (22.78 GiB, 2.3125 bpw): **Vulkan build 12984**: pp512 307.35, tg128 **26.82**
- UD-IQ2_S (23.78 GiB, 2.5 bpw): **Vulkan build 12984**: pp512 295.22, tg128 **28.09**
  (ROCm rdna-boosts: отказал — «GTT expert store», arena floor 2048 MiB > 22.8 GB free; IQ2_S = 23.3 GB weights)
- Qwen4 итоговая таблица (ROCm 12886 / Vulkan 12984, fa on, q8_0 KV):
  | Квант | Розм. | ROCm pp512 | ROCm tg128 | Vulkan tg128 |
  |---|---|---|---|---|
  | UD-IQ2_XXS | 21.78 GiB | 538.45 | 25.86 | 25.86 (Vulkan 52.30/4.90 before memlock) |
  | UD-IQ2_XS | 22.78 GiB | — | — | 307.35 / 26.82 |
  | UD-IQ2_S | 23.78 GiB | — | — | 295.22 / 28.09 |
  | UD-IQ3_XXS | 27.4 GB | arena unavailable | — | 57.18 / 4.62 (pre-memlock) |
- Strata (HIP gfx1152, build-hip/strata 0.1.73): работоспособен.
  - Конвертация ISTA-DASLab Qwen3.8-Flash-Next-GSQ-RCO-Q2_0-00001/00002 → pack/strata-pack (48 layers, 31.64 GiB experts.bin) — SUCCESS
  - Тест: `strata --pack strata-pack --tokens "760,6511,314,9338,369" --ple-gguf Q2_0/Qwen3.8-Flash-Next-GSQ-RCO-Q2_0-00002-of-00002.gguf --max-new 32 --max-context 256`
  - Итог: decode **5.24 tok/s** (32 tokens in 6106.7ms), prefill 3.11 tok/s, TTFT 1519.9 ms
  - Arena отклонён (needs 31.64 GiB, only 22.84 available) → file-mmap fallback (slower; same answers)
  - Осторожно: output tokens повторяются/деградируют (loop) — качество не проверено
  - Strata = 0.1.73 portable kernels, нет tuning tables

## 2026-12-05 — Качество: Tiel-Coder IQ3_XXS vs Qwen4 UD-IQ2_XXS (ROCm 12886, greedy)
| Промпт | Qwen4 IQ2_XXS | Tiel-Coder IQ3_XXS |
|---|---|---|
| Инструкция (один слов) | PASS — «hello» | PASS — «Hello» |
| Код (fix def total) | PASS — sum + empty check + docstring | PASS — sum(nums) |
| Терминал (rsync) | PASS — точное описание | PASS — точное описание |
| Web search (BTC price) | PASS (honest) — отказ от выдумки | PASS (honest) — отказ от выдумки |
Note: локальные модели не имеют web-доступа; оба честно снизывают ожидание.
Скорость (generation, greedy): Qwen4 ~25.7 t/s | Tiel ~31.3 t/s (Q4 тоже ~25.7, pp 80-86 t/s; Tiel pp 257-260 t/s).

## 2026-12-05 — 128k context speed (ROCm 12886, fa on, q8_0 KV, ngl 99)
| Модель | pp128k | tg128 |
|---|---|---|
| Tiel-Coder-35B-A3B UD-IQ3_XXS | 186.58 t/s | 31.57 tok/s |
| Qwen4-35B-A3B UD-IQ2_XXS | 355.54 t/s | 25.87 tok/s |
Note: Tiel prefill ~186 t/s (12min wall for 128k), IQ2_XXS ~355 t/s. tg почти одинаково (25.9 vs 31.6).

## 2026-12-05 — Все кванты Qwen4 + Inkling-2-Mini (Vulkan 12984 / ROCm 12886, fa on, q8_0 KV)
| Модель (квант) | Размер | backend | pp512 | tg128 |
|---|---|---|---|---|
| Qwen4 UD-IQ1_S (1.5625 bpw) | 19.80 GiB | Vulkan | 307.18 | 32.42 |
| Qwen4 UD-IQ2_XXS (2.0625 bpw) | 21.78 GiB | ROCm | 538.45 | 25.86 |
| Qwen4 UD-IQ2_XS (2.3125 bpw) | 22.78 GiB | Vulkan | 307.35 | 26.82 |
| Qwen4 UD-IQ2_S (2.5 bpw) | 23.78 GiB | Vulkan | 295.22 | 28.09 |
| Qwen4 UD-IQ3_XXS (3.0625 bpw) | 27.4 GB | vulkan | 57.18 | 4.62 |
| Qwen4 UD-IQ3_XXS (ROCm) | 27.4 GB | ROCm | arena ❌ | ❌ |
| Inkling-2-Mini UD-IQ2_XXS (2.0625 bpw) | 7.89 GiB | Vulkan | 155.81 | 21.45 |
| Inkling-2-Mini UD-IQ2_XXS (ROCm) | — | ROCm | GTT store ❌ | ❌ |
| Inkling-2-Mini GSQ-RCO IQ3_S (3.4375 bpw) | 10.63 GiB | ROCm | 203.20 | 17.09 |
| Qwen3.8-27B GSQ-RCO IQ2_S (3.0625 bpw) | 8.61 GiB | ROCm | 102.45 | 7.42 |
| Qwen3.8-27B GSQ-RCO IQ3_S (3.4375 bpw) | 10.95 GiB | ROCm | 112.40 | 6.90 |
| Ternary-Bonsai-2.5 Q2_0 (1.76 bpw) | 7.14 GiB | ROCm | 103.01 | 10.22 |
| Ternary-Bonsai-2.5 Q2_0-mtp | 7.55 GiB | ROCm | — | 12.8 |
| Tiel-Coder IQ3_XXS (3.0625 bpw) | 12.29 GiB | ROCm | 441.18 | 31.47 |
| Qwen3.8-27B UD-IQ2_S (2.5 bpw) | 7.83 GiB | ROCm | 111.40 | 8.03 |

---

## 2026-12-06 — Новая сессия: независимая перепроверка + охота за 50 tok/s

### Контекст
Пользователь поручил: перепроверить ВСЕ цифры independently, пересобрать/обновить все движки, перепроверить все модели/кванты, найтиand скачать новые, цель — 50 tok/s при адекватном кванте. Список моделей подтверждён пользователем (7 пунктов; GSQ-RCO = схема квантов, FLM = движок).

### Состояние окружения на старте
- memlock unlimited ✓, 27 GiB RAM свободно ✓, /dev/accel/accel0 ✓, сеть ✓
- FLM venv пропал (/tmp очищен) → переустановлен: **FLM v1.0.14** в `/home/user/venvs/flm` (постоянный путь)
- llama.cpp mainline: +40 коммитов (MTP fixes, vulkan RDNA3/4 vision opt, moe-cache pipelined I/O) → pull + rebuild Vulkan
- rdna-boosts: HEAD r423 (12886); origin/main = **r438** (2026-12-05/06). Критичные фиксы:
  - r426: MMB HC16 corruption FIXED (unary producer не заполнял BF16 slot) — наш билд r423 мог это страдать!
  - r430: Inkling-2 decode set (+1.5% gfx1151, +7.3% gfx1100, +11.2% gfx1201)
  - r434/r436: GTT store fit-check считает RESIDENT веса — возможно, разблокирует IQ2_XS/IQ2_S/IQ3_XXS
  - r435: RDNA3_0 verify-band two-row policy для IQ3_S/IQ3_XXS/IQ2_S
  - r437: GDN replay graph conv fold — прямой выигрыш decode для Qwen4 (Gated DeltaNet)
- Canonical tip r438: `e091df00c` в stew675/llama.cpp ветка rdna-boosts; tree `5ac23338...` сверен с release.json ✓
- Сборка запущена: `rdna-build` branch `r438` → `build-r438` (GPU_TARGETS=gfx1152, NO_VMM=ON, RCCL=1)

### Новые находки (HF)
1. **peculiar-ragdoll/Tiel-Coder-35B-A3B-GGUF-MTP** — официальные MTP-варианты: UD-IQ3_XXS 12.67 GiB, IQ3_S 13.10, Q2_K_XL 11.81, IQ4_XS 16.88... → скачан MTP-UD-IQ3_XXS
2. **unsloth/Qwen4-35B-A3B-GGUF: MTP/mtp-Qwen4-35B-A3B-Q8_0.gguf** (1.87 GiB) — MTP head для Qwen4 → скачан
3. **kingjones777/Tiel-Coder-35B-A3B-ROCmFP4-STRIX_LEAN-GGUF** (17.46 GiB, TYPE_101, 4.251 bpw) — **58.75 tok/s на Strix Halo gfx1151** (215 GB/s); требует ROCmFPX fork (charlie12345, d3ca537); наш gfx1152 = та же RDNA3.5, но ~120 GB/s → ожидание ~30-45 tok/s. Скачан.
4. **kingjones30/superroc** — свой движок для Strix Halo: ROCmFP4 типы, qwen35moe ROC builds, qwen4exp + MTP sidecar; **73.72 tok/s gen** на MAX+395 с тем же Tiel FP4. Клонируется.
5. **strata-engine/Qwen4-35B-A3B-Strata** — ОФИЦИАЛЬНЫЕ Strata packs: Compact 10.70 GiB (89.3% same-next-word), Balanced 21.08 (96.8%), Ultra 26.15 (97.6%), MTP.strata 0.35 GiB (draft), PLE-Q4 10.73 GiB (mmap, не в VRAM). Требует Strata ≥0.2.26. QAT-кванты! Скачаны Compact+MTP+PLE-Q4+tokenizer.
6. Strata repo: v0.2.28 (2026-12-05); gfx1152 по-прежнему "named and not supported by setup" → ручная сборка с portable dot4 патчем (stash.apply на v0.2.28 прошёл чисто)

### План
1. [x] FLM v1.0.14 переустановлен
2. [~] rdna-build r438 (в фоне) → перепроверка всех ROCm замеров + MTP спекуляции (Tiel MTP IQ3_XXS, Qwen4 MTP head)
3. [~] llama.cpp Vulkan rebuild (+40) → перепроверка Vulkan замеров
4. [~] Strata v0.2.28 + gfx1152 патч → build-hip2 → официальные Qwen4 packs (Compact+MTP+PLE mmap)
5. [ ] ROCmFPX (charlie12345 d3ca537) gfx1152 build → Tiel ROCmFP4 STRIX_LEAN тест
6. [ ] Super Roc build gfx1152 → тот же тест (73 tok/s claim на Strix Halo)
7. [ ] Финальная сводная таблица всех движков×моделей×квантов

### 2026-12-06 (cont.) — MTP-протокол rdna-boosts (исследование)
- r400 benchmark (R9700 gfx1201 ×3, Qwen3.8-27B Q8_0 embedded MTP): `--spec-type draft-mtp` даёт **1.89x–2.92x** (reasoning 1.89x, prose 2.46x, code 2.66x, recall 2.92x); acceptance 0.53–0.99.
- Наше железо (1×gfx1152): Tiel IQ3_XXS 31.47 × ~1.6–2.0 ≈ **50–63 tok/s** — главная надежда на цель.
- CLI: `--spec-type draft-mtp` (embedded head, без -md) или `-md <mtp-file>` (отдельный head); rdna-boosts также имеет `draft-mtp-adaptive`.
- llama-bench НЕ поддерживает spec-type → MTP мерить через llama-cli (`--single-turn --no-display-prompt -n N`, парсить t/s) или llama-server.
- Tiel-MTP-UD-IQ3_XXS скачан (12.67 GiB, embedded head +0.38 GiB vs non-MTP) ✓
- mtp-Qwen4-35B-A3B-Q8_0.gguf (1.87 GiB) скачан ✓ → для Qwen4 UD-IQ2_XXS/IQ1_S через -md
- Tiel ROCmFP4 STRIX_LEAN качается (17.46 GiB)
- Strata packs скачаны (Compact 10.7 + MTP 0.35 + PLE-Q4 10.73 + tokenizer) ✓
- Super Roc: FATAL_ERROR без gfx1151 + нет системных deps (libicu/libcurl/libssl/libpng) → deprioritized; ROCmFPX d3ca537 — рабочая альтернатива для FP4 (сконфигурирован build-gfx1152)
- Strata v0.2.28 + gfx1152 patch → build-hip2 сконфигурирован
- Очередь сборок (CPU 16 ядер, сейчас занят r438): r438 → strata build-hip2 → rocmfp4 build-gfx1152

### 2026-12-06 — rdna-boosts r438 собран + протокол замеров (COMMUNITY-CONFIG.md)
- Билд: `rdna-build/build-r438` (commit e091df00c, tree сверен с release.json r438 ✓), GPU_TARGETS=gfx1152
- Ключевые правила протокола форка:
  - `-r 2+`, цитировать ПОСЛЕДНИЙ rep (у нас -r 3 ✓)
  - qwen4exp PLE: по умолчанию mmap-lazy (наше требование пользователя — НЕ трогать); `--lazy-mode off` кладёт PLE в RAM (prefill flat ~2650 t/s) — НЕ используем
  - `-t 8` (IRQ на топ-ядрах), НИКОГДА два bench одновременно
  - `-ncmoe N` = host-expert tier (последние N weight layers): на Inkling 53.2 vs 9.2 t/s с `-ot CPU` (5.8x!). `-ncmoe 7+` — обрыв (looped layers). Для Qwen4 IQ3_XXS (27.4 GB > GTT) — главный кандидат
  - `-ot` паттерны — unanchored regex_search: `[0-5]` матчит 0-5,10-15,20-23 (!) — ловушка
  - Глубокий контекст: `-d` depth в llama-bench, q8_0 KV, -fa on
- r434 fix: GTT store fit-check считает RESIDENT веса → возможно, IQ3_XXS/IQ2_XS/IQ2_S теперь грузятся
- Запущена перепроверка всех 14 конфигов на r438 (rebench-20261206.sh rocm)

### 2026-12-06 — 🔑 ГЛАВНАЯ НАХОДКА СЕССИИ: AUTO-lazy деградирует до OFF на iGPU (PLE резидент!)

**Диагностика** (временно-отладочный патч whole_gate, откачан):
- `--lazy-mode auto` (дефолт) на Radeon 860M → loader получает **mode=0 (OFF)**, а не AUTO!
- Причина: `src/llama-model.cpp:1972-1982` — "resolve AUTO on systems without mmap support (e.g. iGPUs):
  fall back to OFF unless mmap is in use; see #28160, #31943". ROCm-бэкенд на gfx1152 объявляет
  `props.caps.mmap_support=false` → AUTO→OFF → PLE грузится ПОЛНОСТЬЮ в RAM.
- Проверено эмпирически (DBGADD-лог): default mode=0; `--lazy-mode auto` mode=0; `--lazy-mode on` mode=2 ✓.

**Последствия:**
1. PLE (per_layer_token_embd.weight, **10986 MiB** Q4) резидент по умолчанию → **нарушает требование
   пользователя** (PLE только lazy/mmap с диска). Фикс: явный `--lazy-mode on` / `-lzm on` (обходит fallback).
   Проверено: ROCm_Host 11259→272 MiB, MemAvailable после загрузки 5.9→16.9 GiB.
2. Fit-арифметика r434 считала PLE резидентным → IQ3_XXS "не влезал" (26929 MiB > ceiling 25055).
   С `-lzm on` PLE не Charged → **IQ3_XXS ЗАГРУЗИЛСЯ**: pp512 438.87±3.40, tg128 **24.81**±0.01 ✓
3. Альтернатива: `LLAMA_LAZY_BUF_MB=N` + AUTO → managed pread-reader (фикс. арена N MiB, clock-LRU);
   в форке "measured slower than mmap and resident на gfx1151" — НЕ используем, `-lzm on` чище.

**Все прежние Qwen4-замеры (IQ1_S..IQ2_S, tg 24.92–28.23) сделаны с РЕЗИДЕНТНЫМ PLE** — перепроверить с `-lzm on`.
Tiel/Qwen3.8/Inkling/Bonsai (qwen35moe/qwen35/inkling2_loop) — PLE нет, не затронуты.

**Итоговый протокол для qwen4exp на этом железе:**
`llama-bench/llama-cli ... -lzm on` (или `--lazy-mode on`), PLE из page cache, ~16 GiB RAM свободно.

### 2026-12-06 — MTP speculative decoding на gfx1152: ⚠ прирост почти нулевой (не 1.9–2.9x!)

**Протокол**: llama-cli, -n 256, temp 0, seed 42, --single-turn, промпт «CPU pipeline» (256+ токенов генерации).
Метрика «Generation: X t/s» из тайминг-строки CLI. Логи: `rebench-20261206/rocm-r438__mtp__*.log`.

| Арма | tg (tok/s) | Δ к baseline |
|---|---|---|
| Tiel-Coder-35B-A3B-MTP-UD-IQ3_XXS, spec=none | 31.3 | — |
| Tiel MTP, draft-mtp (n_max=3 дефолт) | 32.4 | **+3.5%** |
| Tiel MTP, draft-mtp-adaptive | 32.5 | +3.8% |
| Qwen4-35B-A3B IQ2_XXS (-lzm on), spec=none | 25.3 | — |
| Qwen4 IQ2_XXS + MTP-head Q8_0 (-md), draft-mtp | 20.2 | **−20%** |

**Выводы:**
1. Эталон форка (1.89–2.92x от draft-mtp) получен на **дискретных R9700×3** — на APU с shared-полосой
   (~120 GB/s) draft+verify-батч потребляет ту же пропускную способность, что и обычный decode,
   и выигрыш съедается. MTP-путь к 50 tok/s на этом железе **не подтвердился**.
2. Qwen4 + отдельный MTP-head: замедление на 20% → acceptance близок к нулю (возможный mismatch
   head-кvanта/base-ревизии) либо overhead draft-прохода доминирует. Требует census (в работе).
3. В форке нет явных логов acceptance; Тюнинг-ключи: --spec-draft-n-max (1..15), --spec-draft-p-min,
   --wmma-verify (RDNA4-only, не наш). Depth-sweep n=1/2/5 запущен (sweep-lazy-mtp-20261206.sh).
4. Baseline-цифры CLI (31.3 Tiel / 25.3 Qwen4) согласуются с llama-bench tg128 (31.87 / 26.12).

### 2026-12-06 — Lazy-sweep Qwen4 (-lzm on) + MTP depth-sweep: n_max=1 = оптимум APU

**Qwen4 lazy-sweep** (llama-bench, -lzm on, PLE lazy; сравнение с резидент-PLE из прежнего rebench):

| Квант | pp512 (lazy) | tg128 (lazy) | tg128 (PLE резидент) | Δ tg |
|---|---|---|---|---|
| IQ1_S (19.80 GiB) | 401.51 ± 6.29 | **27.93 ± 0.12** | 28.23 | −0.30 |
| IQ2_XXS (21.78 GiB) | 378.29 ± 2.59 | **25.28 ± 0.08** | 26.12 | −0.84 |
| IQ2_XS (22.78 GiB) | 383.16 ± 3.24 | **24.19 ± 0.06** | 24.92 | −0.73 |
| IQ2_S (23.78 GiB) | 399.39 ± 2.22 | **25.35 ± 0.14** | 26.36 | −1.01 |
| IQ3_XXS (26.75 GiB) | 438.87 ± 3.40 | **24.81 ± 0.01** | не грузился | НОВО |

Вывод: lazy-PLE стоит всего 0.3–1.0 tok/s, но освобождает 10.7 GiB RAM и разблокирует IQ3_XXS.
**Итоговый протокол qwen4exp на gfx1152: `-lzm on` обязателен.**

**MTP depth-sweep (Tiel IQ3_XXS, CLI n=256, temp 0, seed 42):**

| --spec-draft-n-max | Generation t/s | Δ к plain (31.3) |
|---|---|---|
| 1 | **35.2** | **+12.5%** |
| 2 | 33.5 | +7.0% |
| 3 (дефолт) | 32.4 | +3.5% |
| 5 | 21.2 | −32% |

**Qwen4 IQ2_XXS + MTP-head Q8_0:** n=1 → **27.8 t/s** (+10% к plain 25.3); n=2 → 23.8; n=3 → 20.2 (−20%).

**Выводы:**
1. На APU с shared-полосой verify-батч дорог: каждый draft-токен = дополнительная колонка verify,
   а acceptance падает с глубиной. Оптимум — **n_max=1** (+10–12%). Глубина 5 уже разрушительна (−32%).
2. MTP-путь даёт 35.2 t/s (Tiel) — потолок 50 недостижим только через MTP на rdna-boosts.
3. Acceptance-логов в форке нет (census -lv 4 подтвердил: только init-строки spec).
4. Тюнинг-формула для этого железа: `--spec-type draft-mtp --spec-draft-n-max 1`.

**Побочные находки сессии:**
- Super Roc v0.22.2: все системные deps ЕСТЬ (libwebp 1.6.0, OpenSSL, ICU, curl — прежнее заключение
  «нужен sudo apt» не подтвердилось); не хватал только ROCWMMA → скачан tarball ROCm/rocWMMA develop,
  header в `rocwmma/library/include/`. Гейт gfx1151 пропатчен на `^(gfx1151|gfx1152)$` (1 строка).
  build-gfx1152 сконфигурирован. Поддерживает qwen4exp (Qwen4-35B-A3B + MTP sidecar), stock MoE GGUF
  (qwen35moe Q4_K..Q8_0), ROCmFP4 STRIX_LEAN; запуск: `superroc serve llm --model <gguf>`.
- FLM v1.0.14 (AMD FastFlow): NPU aie2p валиден; в model_list есть `qwen3.8-mtp:27b` (NPU2, q4nx, VLM),
  `qwen3.6-moe:35b-a3b` (NPU2), `qwen3.8-oga-hipep:27b` (GPU expert-parallel, 16.87 GB, INT4 g128),
  `qwen3.8-dflash2:27b` (DFlash2 draft 1.39 GB поверх qwen3.8-mtp). Qwen4-35B-A3B в FLM НЕТ.

### 2026-12-06 — 🎉 Strata strata-q4-lite СОБРАН на gfx1152 + первые цифры Qwen4-35B-A3B Compact

**Ключевая архитектурная находка:** официальные `.strata`-паки (Compact/Balanced/Ultra) исполняет
**отдельный движок `strata-q4-lite`** (`engine/src/q4lite/`, свой CMake, geometry q4_lite), а НЕ референс-
движок `strata` (build-hip2, generate.cpp — тот требует pack/index.txt GGUF-раскладки). Референс-движок
собран (BUILD_EXIT=0, 0.1.75.0, portable-dot4 патч), но для .strata-паков не нужен.

**Сборка:** `cmake -S engine/src/q4lite -B build-q4lite-hip -G Ninja -DQ4LITE_HIP=ON -DQ4LITE_HIP_ARCH=gfx1152`
→ BUILD_EXIT=0 (57 целей, HIP wave32 через hip_compat shim; мой rdna_gr/mmvq патч НЕ требовался).

**Замеры (Compact tier 10.7 GB, 89.3% same-next-word; gen 256, prompt 33 tok, PLE-Q4 direct):**

| Режим | tok/s | × к plain | Acceptance | IDENTICAL |
|---|---|---|---|---|
| Plain | 21.6 | 1.00 | — | — |
| MTP K=1 | **24.44** | **×1.13** | step1 0.718 | ✓ |
| MTP K=2 | 23.07 | ×1.07 | 0.680/0.627 | ✓ |
| MTP K=3 | 18.40 | ×0.86 | 0.702/0.575/0.370 | ✓ |
| PLE mmap A/B | 21.62 | ≈ direct | — | — |

- Загрузка: trunk 2.59 GiB + experts 8.00 GiB (10240/10240 в VRAM, STRP-профиль ранжирует), load 3.7 s;
  MTP sidecar: weights 203 MiB + experts 254 MiB + scratch/KV 470 MiB, load 0.2 s.
- Prefill 33 tok: 0.60 s. Verify K=1: 62.5 ms/round; mtp 7.5 ms/round.
- **Закономерность depth = как в rdna-boosts: K=1 оптимум, K=3 разрушителен** (verify-батч дорог на
  shared-полосе 860M). MTP здесь LOSSLESS (IDENTICAL), в отличие от llama.cpp-пути.
- `--ple-io direct` vs `mmap` на tg НЕ влияет (21.62 vs 21.63) — PLE-чтения вне критического пути tg.
- Output-строка движка печатает честные ids — можно верифицировать качество глазами.

**Сравнение с rdna-boosts:** Strata Compact+MTP (24.4) < Tiel IQ3_XXS+MTP n=1 (35.2) < Qwen4 IQ2_XXS+head (27.8).
Compact — низший tier кванта (S_K ~3.5 bpw experts); эталон M5 Max 79–80 tok/s × (120/546 GB/s) ≈ 17.5 —
мы ВЫШЕ bandwidth-скейла, движок эффективен. Кандидаты дальше: Balanced tier (22.64 GB, 96.8%, влезает в GTT
24 GiB), ROCmFPX Tiel, Super Roc Tiel.

**RUN-файл:** `qwen4-notes/RUN-Strata-Qwen4-gfx1152.sh` (полностью переписан под q4lite CLI:
`--model FILE.strata --ple-gguf PLE --ids|--prompts --gen N [--mtp F --spec K]`).
Токенайзер-хелпер: `qwen4-notes/strata_tokenize.py` (flm-venv, regex).

### 2026-12-06 — Strata Balanced tier + ROCmFPX: оба ниже ожидаемого; потолок остаётся 35.2

**Strata Balanced (22.6 GB, 96.8% same-next-word):**

| Режим | tok/s | ×plain | Acceptance | IDENTICAL |
|---|---|---|---|---|
| plain | 17.29 | 1.00 | — | — |
| MTP K=1 | **18.86** | ×1.09 | 0.778 | ✗ (расхождение с tok 226) |
| MTP K=2 | 17.67 | ×1.02 | 0.795/0.629 | ✗ |

- STRP partial residency отработала как задумано: 9505/10240 experts в VRAM (17.15 GiB) + 735 host-pinned (1.05 GiB), load 7.5 s.
- Balanced = −20% скорости к Compact при +7.5 пп same-next-word. На APU «адекватный квант» ценой скорости;
  лучший Strata-результат всё равно Compact+MTP K=1 = 24.4.
- В MTP-вывode Balanced — DIFFERENT с tok 226 (numerical drift; у Compact было IDENTICAL).

**ROCmFPX (d3ca537, build-gfx1152) — Tiel-Coder-35B-A3B ROCmFP4 STRIX_LEAN:**
- llama-bench (протокол форка): **pp512 295.48 ± 0.76, tg128 25.60 ± 0.06**.
- MTP-головы в файле НЕТ («failed to create MTP context») — 25.60 финал.
- Сборка: webui llama-server не собрался (нет Node.js) — обход `cmake -DLLAMA_BUILD_WEBUI=OFF`,
  таргеты llama-bench/llama-cli/llama-quantize собрана (EXIT=0).
- **Вывод: ROCmFP4 STRIX_LEAN на 860M проигрывает IQ3_XXS GGUF на r438** (25.6 vs 31.3; эталон 58.75 —
  на gfx1151 с 215 GB/s). Путь ROCmFPX закрыт для цели 50.

**Итоговый рейтинг tg на gfx1152 (после Strata/ROCmFPX):**
1. Tiel IQ3_XXS + MTP n=1 (r438) — **35.2**
2. Qwen4 IQ2_XXS + MTP-head n=1 (r438) — 27.8
3. Strata Compact + MTP K=1 — 24.4
4. Qwen4 IQ1_S lazy (r438) — 27.9 plain / 24.81 tg128
5. Strata Balanced + MTP K=1 — 18.9
6. ROCmFPX Tiel ROCmFP4 — 25.6

### 2026-12-06 — Super Roc: rocwmma-version.hpp сгенерирован вручную; KAT-Coder скачан

- **Блокер сессии решён без sudo**: tarball rocWMMA develop не содержит `rocwmma/rocwmma-version.hpp`
  (это configure_file-шаблон из `internal/rocwmma-version.hpp.in`). Сгенерирован вручную
  (`rocwmma/library/include/rocwmma/rocwmma-version.hpp`, версия 0.9.0 — Super Roc использует только
  макросы, deepseek_v4_flash backend лишь включает заголовок). Пересборка запущена.
- **KAT-Coder-V2.5-Dev-Abliterated-MTPq8-Q4_0_ROCMFP4_STRIX_LEAN.gguf скачан** (18.3 GiB,
  `qwen4-models/kat-coder-superroc/`): embedded MTP Q8_0, одна карта Super Roc
  (84.7 gen / 107.3 code на MAX+395 → лучший кандидат на 50 tok/s после скейла ~×0.47).
- Урок: `hf download` без --local-dir иногда «успешно» (exit 0) оставляет 0-byte .incomplete в кэше —
  проверять размер файла, качать в --local-dir.

### 2026-12-06 — 🏆 Super Roc СОБРАН на gfx1152: KAT-Coder + MTP d=4 = 39.23 tok/s (rekord sessii)

Сборка: `cmake --build build-gfx1152 --target superroc` → BUILD_EXIT=0 после ручной генерации
`rocwmma-version.hpp` (гейт `gfx1151|gfx1152` пропатчен ранее; ROCWMMA tarball develop + 0.9.0 header).

**Замеры (`superroc bench -p 512 -n 128 -r 5`, gfx1152, ROCm/HIP, VRAM 24 GiB):**

| Модель | Режим | pp512 | tg128 |
|---|---|---|---|
| Tiel ROCmFP4 STRIX_LEAN (17.46 GiB) | plain | 380.23 ± 0.39 | 30.82 ± 0.11 |
| KAT-Coder-V2.5-Dev MTPq8 (18.29 GiB) | plain | 383.26 ± 0.07 | 30.98 ± 0.12 |
| KAT-Coder + MTP | d=1 | — | 25.98 ± 0.12 |
| KAT-Coder + MTP | d=2 | 382.49 | 34.82 ± 0.42 |
| KAT-Coder + MTP | d=3 | 383.14 | 35.70 ± 0.35 |
| **KAT-Coder + MTP** | **d=4** | — | **39.23 ± 0.04** |
| KAT-Coder + MTP | d=5 | — | 27.29 ± 0.11 |
| KAT-Coder + MTP | d=4, 6 experts | — | 26.10 ± 0.93 |
| KAT-Coder + MTP | d=2, 6 experts | — | 32.92 ± 0.24 |

- **Embedded MTP работает через `--mtp-model <тот же файл>`** (bench требует явный флаг; карта KAT
  говорит «no separate draft file» — для bench передаём путь к самому себе, движок находит MTP-блок).
- **d=4 — оптимум на 860M** (в отличие от rdna-boosts, где n=1!): ядра Super Roc дешевле на verify-токен,
  глубина 4 окупается; d=5 разрушителен как и везде.
- 6-expert режим (SUPERROC_ROUTED_EXPERTS=6) ХУЖЕ на APU: topk sidecar тоже падает до 6, acceptance проседает.
- Super Roc vs ROCmFPX на одном файле (Tiel ROCmFP4): 30.82 vs 25.60 (+20%) — ядра Super Roc быстрее.
- **Qwen4-35B-A3B UD-IQ2_XXS НЕ поддерживается**: «Unsupported GGUF storage type 17» (IQ-кванты;
  Super Roc читает только K-кванты/Q8/ROCmFP4). Путь Super Roc×Qwen4-IQ закрыт.
- MTP draft vocab: 98816/248320 строк (39.8%); MTP KV single F16 plane.

**Новый итоговый рейтинг tg128 на gfx1152:**
1. **KAT-Coder-V2.5-Dev MTPq8 + Super Roc d=4 — 39.23 ± 0.04** ← рекорд
2. Tiel IQ3_XXS + MTP n=1 (r438) — 35.2
3. KAT-Coder + Super Roc d=3 — 35.70 (стабильнее d=4? нет: ±0.35 vs ±0.04 — d=4 стабильнее)
4. Qwen4 IQ2_XXS + MTP-head n=1 (r438) — 27.8
5. Super Roc Tiel ROCmFP4 — 30.82
6. Strata Compact + MTP K=1 — 24.4
7. ROCmFPX Tiel ROCmFP4 — 25.60

### 2026-12-06 — Vulkan-перепроверка (master 2ed8d0971, RADV KRACKAN1): Vulkan БЫСТРЕЕ r438 ROCm на tg

Полный прогон rebench-20261206.sh vulkan (11 моделей, -p 512 -n 128 -r 3, qwen4exp с -lzm on):

| Модель | Vulkan pp512 | Vulkan tg128 | r438 ROCm tg128 | Δ tg |
|---|---|---|---|---|
| Qwen4 IQ1_S (-lzm on) | 299.69 ± 1.57 | **30.34 ± 0.10** | 28.23 | **+2.11 VK** |
| Qwen4 IQ2_XXS (-lzm on) | 295.48 ± 5.38 | **28.17 ± 0.03** | 26.12 | **+2.05 VK** |
| Qwen4 IQ2_XS | 298.53 ± 2.98 | 25.69 ± 0.03 | 24.92 | +0.77 VK |
| Qwen4 IQ2_S | 290.57 ± 1.70 | 26.75 ± 0.02 | 26.36 | +0.39 VK |
| Qwen4 IQ3_XXS | 307.72 ± 2.61 | 24.76 ± 0.06 | 24.81 (lazy) | ≈ |
| Tiel IQ3_XXS | 324.49 ± 1.80 | **34.07 ± 0.16** | 31.87 | **+2.20 VK** |
| Tiel MTP IQ3_XXS* | 314.67 ± 6.35 | 33.73 ± 0.22 | 31.78 | +1.95 VK |
| Inkling IQ2_XXS | 153.63 ± 1.21 | 21.25 ± 0.10 | FAILED (sizing) | VK работает |
| Inkling GSQ IQ3_S | 160.51 ± 0.43 | **21.38 ± 0.25** | 17.59 | **+3.79 VK** |
| Qwen3.8-27B UD-IQ2_S | 97.76 ± 0.62 | 8.34 ± 0.07 | 8.01 | +0.33 VK |
| Qwen3.8-27B GSQ IQ2_S | 95.39 ± 0.33 | 7.92 ± 0.01 | 7.61 | +0.31 VK |
| Qwen3.8-27B GSQ IQ3_S | 93.99 ± 0.55 | 7.05 ± 0.01 | 6.87 | +0.18 VK |
| Bonsai Q2_0 | 93.69 ± 0.28 | 10.93 ± 0.01 | 9.97 | +0.96 VK |

\* llama-bench не поддерживает spec-type — строки MTP-файла на Vulkan = plain.

**Выводы:**
1. **Vulkan/master обгоняет r438 ROCm на tg у ВСЕХ MoE-моделей** (+0.2…+3.8), проигрывает только на pp512
   (295-325 vs 391-438). RADV 25.x лучше свежих ROCm-ядер форка на gfx1152 для decode.
2. Tiel IQ3_XXS на Vulkan: **34.07** — почти уровень KAT+Super Roc plain/d3; с r438-MTP-протоколом
   (если собрать форк с Vulkan) потенциально ~38.
3. Inkling IQ2_XXS sizing-bug существует только в ROCm-сборке r438 — Vulkan его не имеет.
4. Финальный чемпион reste — KAT-Coder+Super Roc d=4 (39.23); Vulkan-путь — лучшая llama.cpp-альтернатива.

### 2026-12-06 — 🏆🏆 ФИНАЛЬНЫЙ РЕКОРД: Tiel+MTP на Vulkan (r438-форк) = 40.2 tok/s

Собран r438-форк с Vulkan (`build-r438-vk`, GGML_VULKAN=ON, BUILD_EXIT=0). Tiel-Coder-35B-A3B-MTP-UD-IQ3_XXS
(12.66 GiB), протокол llama-cli n=256 temp 0 seed 42:

| Режим | Generation t/s |
|---|---|
| plain (--spec-type none) | 34.7 |
| **draft-mtp n_max=1** | **40.2** ← рекорд сессии |
| draft-mtp n_max=2 | 40.0 |
| draft-mtp n_max=3 | 34.1 |

- Vulkan+RADV decode-ядра + MTP-планировщик форка = **+16% к plain** и **+14% к лучшему ROCm-результату** (35.2).
- n=1≈n=2 (40.2/40.0), n=3 разрушает — та же закономерность APU.
- Prompt: 144-159 t/s (Vulkan pp медленнее ROCm, но для tg не важно).

**Qwen4 IQ2_XXS + MTP-head на Vulkan — КРАШ** (баг форка): `GGML_ASSERT(ggml_get_op_params_i32(dst, 2) == 0)`
ggml-cpu/ops.cpp:12941 при инициализации draft-mtp с отдельным head'ом. Qwen4+MTP остаётся только на ROCm (27.8).

**ИТОГОВЫЙ РЕЙТИНГ tg на gfx1152 (все движки, честные протоколы):**
1. **Tiel MTP IQ3_XXS + r438-Vulkan draft-mtp n=1 — 40.2** ← ЧЕМПИОН
2. KAT-Coder-V2.5-Dev MTPq8 + Super Roc d=4 — 39.23 ± 0.04
3. KAT-Coder + Super Roc d=3 — 35.70
4. Tiel IQ3_XXS + r438-ROCm MTP n=1 — 35.2
5. Tiel IQ3_XXS + r438-Vulkan plain — 34.7 (tg128 bench: 34.07)
6. Qwen4 IQ2_XXS + r438-ROCm MTP-head n=1 — 27.8
7. Super Roc Tiel ROCmFP4 — 30.82
8. Strata Compact + MTP K=1 — 24.4
9. ROCmFPX Tiel ROCmFP4 — 25.60

---

## ФИНАЛЬНАЯ ТАБЛИЦА: движки × модели × кванты × точность × умность (2026-12-06)

### A. Точность представленных квантов (что мы реально тестировали)

| Модель / квант | bpw | Размер | Формат | Источник точности | Оценка сохранения |
|---|---|---|---|---|---|
| Tiel MTP UD-IQ3_XXS (r438-Vk/ROCm) | 3.0625 | 12.66 GB | unsloth UD dynamic (own imatrix) | UD-серия: IQ3_XXS у MoE 35B-A3B ≈ 92–95% от базы (по аналогии Qwen3.8-27B: IQ3_S 99.4% GSQ / UD-IQ4_XS ~94%) | **~93%** |
| KAT-Coder MTPq8 Q4_0_ROCMFP4 | ~4.25 | 18.3 GB | ROCmFP4 STRIX_LEAN + MTP Q8_0 | Super Roc card: ppl 7.579 (digit-identical к ROCmFPX); FAST 4.25bpw ≈ +5% ppl; KAT 6-exp ppl 6.40→6.51 | **~95%** (4-bit класс) |
| Tiel Q4_0_ROCMFP4 STRIX_LEAN | ~4.25 | 17.5 GB | ROCmFP4 (attn K/V recipe gfx1151) | та же серия ROCmFPX: 4-bit ≈ +3–5% ppl | **~95%** |
| Qwen4 UD-IQ2_XXS (r438) | 2.0625 | 21.8 GB | unsloth UD dynamic | 2-bit класс: UD-IQ2_S у Qwen3.8-27B top-1 84.9% → IQ2_XXS ещё ниже | **~85%** |
| Qwen4 UD-IQ1_S | 1.5625 | 19.8 GB | unsloth UD dynamic | 1.5-bit: экстремальное сжатие, деградация заметна | **~75%** |
| Qwen4 UD-IQ3_XXS | 3.0625 | 26.8 GB | unsloth UD dynamic | 3-bit MoE ≈ 92–95% | **~93%** |
| Strata Compact (.strata) | ~2.4 | 8.0 GB | Strata Q4-lite (свой формат) | same-next-word **89.3%** (замерен у нас) | **~89%** |
| Strata Balanced (.strata) | ~3.4 | 17.2 GB | Strata Q4-lite | same-next-word **96.8%** (замерен) | **~97%** |
| Inkling-2 GSQ-RCO IQ3_S | 3.4375 | 11.4 GB | GSQ+RCO (ISTA-DASLab) | лаборатория: **99.43% task-avg** (в пределах 1 пп от базы) | **~99%** |
| Inkling-2 IQ2_XXS | 2.0625 | 7.9 GB | unsloth | 2-bit класс | **~85%** |
| Qwen3.8-27B UD-IQ2_S | 2.5 | 8.4 GB | unsloth UD | карточка: top-1 84.9%, KLD 0.128 | **~85%** |
| Qwen3.8-27B GSQ IQ3_S | 3.5 | 11.0 GB | GSQ-RCO | **99.43% task-avg** | **~99%** |
| Ternary-Bonsai-2.5 Q2_0 | ~1.76 (ternary) | 7.1 GB | PrismML PQ2_0 | ternary by design; карточка: agentic 90% FP16 | **~90%** (но база слабее) |
| FLM Qwen3.6-35B-A3B NPU2 | 4 (q4nx) | 21 GB | NPU2 w4 | формат FLM; база Qwen3.6-35B-A3B | **~93–95%** |
| Qwen4 MTP-head Q8_0 | 8 | 0.6 GB | Q8_0 | Q8 ≈ lossless | **~99.9%** |

### B. «Умность» оригинальных моделей (сводка бенчей, официальные карточки)

| Модель | DeepSWE v1.1 | SWE-bench Verified | Terminal-Bench | GPQA | MMLU-Pro | Примечание |
|---|---|---|---|---|---|---|
| **Qwen4-35B-A3B** (Alibaba, 12.2026) | **61.8** | — | 21.2 (TB 4.1) | 86.9 | 83.8 | Мульти-модальная (vision+video), 1M ctx, MTP 1 слой; #1 среди open-weight своего класса на radar |
| **KAT-Coder-V2.5-Dev** (Kwaipilot, 07.2026) | — | **69.4** | 41.0 (TB 2.1) | — | — | Сpecially заточен под agentic coding (SFT 127K + RL); база Qwen3.6-35B-A3B (SWE 64.4) |
| **Tiel-Coder-35B-A3B** (fine-tune Ornith-1.5-35B) | — | SWE-Live 12/25 | — | — | 73.7 | Claw-Eval 67.2; кодинг-агент; whatmodel score 69 (как KAT) |
| **Qwen3.8-27B** (dense) | 42.2 | — | 5.6 (TB 4.1) | 89.2 | — | Сильна в знании (GPQA), слаба в агентике |
| **Inkling-2-Mini** (Thinking Machines) | 48.2 | — | 5.6 (TB 4.1) | 86.9 | — | 26.4B MoE; AA-Briefcase 1263 (ниже Qwen4) |
| **Qwen3.8-Flash-Next** (125B/6B) | 58.7 | — | 24.2 | 91.7 | — | Не влезает в 30 GB (справочно) |
| **Ternary-Bonsai-2.5-27B** | — | — | — | — | — | Ternary 1.76-bit; «90% FP16 agentic» — заявление PrismML, без бенчей в нашей таблице |
| **Qwen3.6-35B-A3B** (NPU2/FLM) | — | 64.4 (KAT-реплей) | 32.0 (TB 2.1) | — | — | База KAT-Coder и Tiel-линейки |

Вывод по «умности» (код/агентика): **KAT-Coder-V2.5-Dev ≥ Qwen4-35B-A3B > Tiel-Coder ≈ Inkling-2-Mini > Qwen3.8-27B (агентика) / Bonsai (слабее всё)**.
Для通用 чата/знаний: Qwen4 (GPQA 86.9, мультимодальность) — лучшая общая; Qwen3.8-27B —知识 сильна, агентика слаба.

### C. Рекомендации скорость/качество (наше железо: 860M gfx1152, 30 GB)

| Сценарий | Выбор | Почему |
|---|---|---|
| 🏆 Максимум скорости + хороший квант | **Tiel MTP UD-IQ3_XXS + r438-Vulkan draft-mtp n=1** | 40.2 t/s, ~93% качества, 12.7 GB — лучший баланс |
| 🥈 Максимум «умности» при 35–40 t/s | **KAT-Coder MTPq8 ROCmFP4 + Super Roc d=4** | 39.2 t/s, ~95% (4-bit), SWE-bench 69.4 — самая умная из быстрых |
| 🥉 Максимум качества в пределах скорости | **Strata Balanced + MTP K=1** | 18.9 t/s, 96.8% same-next |
| Знания/общий чат | Qwen4 UD-IQ3_XXS (26.8 GB, впритык) или Qwen3.8-27B GSQ IQ3_S (11 GB, 99.4%) | GSQ-RCO — лучший квант по точности/размеру |
| Компакт | Inkling-2 GSQ IQ3_S 11.4 GB (99.4% task-avg) | 21.4 t/s Vulkan |
| Не рекомендую | Qwen4 IQ1_S (1.56 bit, ~75%) | Скорость не выше IQ2_XXS, качество сильно хуже |

### D. Тесты на ЗАПОЛНЕННОМ 128k контексте (2026-12-06; ВЕЧЕРОМ ПЕРЕСМОТРЕНО)

**⚠️ Коррекция протокола**: ранние цифры tg@128k (34.22 / 33.64 / 20.33) — **артефакт протокола bench**.
`llama-bench -p 131072 -n 128` и `superroc bench -p 131072` меряют tg128 **отдельной последовательностью**
(пустой/короткий prompt), а не на заполненной pp-глубине. Доказательства:
1. Старая таблица: tg@128k ≈ tg empty (34.22 vs 34.07 — «Δ~0» был невозможен при реальной глубине).
2. Репро `superroc bench -p 131072 -n 128 -r 1 --speculative mtp -d 4` (2026-12-06 21:14–21:35):
   pp131072 = 203.32 (это реально), но tg128 @ d4-mtp = 36.78 — уровень **короткого** контекста (39.2),
   тогда как тот же движок в сервере на честной глубине 122.5k даёт **12.7**.
3. Серверный замер через OpenAI API с реальным заполнением (prompt_tokens 122-125k) — цифры ниже.
Колонка pp у bench была честной; колонка tg — нет.

**Честная глубина — серверный протокол (llama-server/Super Roc serve, OpenAI API, реальный fill):**

| Модель (движок, KV) | tg пусто | tg @30k | tg @60k | tg @97k | tg @122-125k | pp @128k |
|---|---|---|---|---|---|---|
| **Tiel MTP IQ3_XXS** (r438-Vk, q8_0 KV) | 43.8 | 37.1 | 30.1 | — | **22.7** @124.5k | 165.8 |
| Tiel plain (r438-Vk, q8_0 KV) | ~34.7* | — | — | — | 16.8 @122.6k | — |
| KAT MTP d=4 (Super Roc, f16 KV) | 39.2 | — | — | 15.9 @96.9k | **12.7** @122.5k | 241.3 |
| KAT plain (Super Roc) | — | — | — | — | 14.6 @122.5k | — |
| Qwen4 MTP (r438-ROCm, q8_0 KV) | 22.9 | — | — | — | **12.3** @124.5k | 276.8 |

\* plain tg empty в сервере не замерялся отдельно; ~34.7 — CLI-значение r438-Vk plain.

- **Деградация с глубиной реальна у всех** — старая строка «Tiel −0% на 128k» не подтвердилась.
- У Tiel draft-acceptance **не падает** с глубиной (0.81 пусто → 0.88@30k → 0.81@60k → 0.85@124k):
  деградирует сам decode (attention на глубоком KV), а не спекуляция.
- MTP против plain на глубине: **Tiel MTP 22.7 > plain 16.8** (MTP выигрывает);
  **KAT MTP 12.7 < plain 14.6** (на глубине MTP у Super Roc проигрывает — draft-прогон дорожает).
- Qwen4 на глубине теряет сильнее всех (22.9→12.3, −46%): PLE 10.7 GB lazy-read на каждом токене.
- **Итог: чемпион глубины — Tiel MTP (22.7 @125k); в сессиях 50-100k заметна деградация уже с ~60k (30.1).**

### E. ИТОГОВАЯ СВОДКА (главная таблица сессии)

| # | Конфигурация | Движок | tg128 (пусто) | tg честно на глубине | pp512 | Точность | Умность оригинала | Рекомендация |
|---|---|---|---|---|---|---|---|---|
| 1 | Tiel MTP UD-IQ3_XXS 12.7GB | r438-fork Vulkan, draft-mtp n=1 | **40.2** | 37.1@30k / 30.1@60k / **22.7@125k** | 144-159 (cli) / 324 (bench) | ~93% | SWE-Live 12/25, MMLU-Pro 73.7 | 🏆 лучший баланс скорость+качество+глубина |
| 2 | KAT-Coder MTPq8 ROCmFP4 18.3GB | Super Roc d=4 | 39.23 | 15.9@97k / **12.7@122k** (plain 14.6) | 383 | ~95% | **SWE-bench 69.4 SOTA** | 🥈 максимум «умности» при ~40 t/s (но глубина слабая) |
| 3 | Tiel UD-IQ3_XXS | r438-ROCm MTP n=1 | 35.2 | — | 438 | ~93% | (та же модель) | запасной вариант, pp в 2.5× выше |
| 4 | KAT-Coder d=3 | Super Roc | 35.70 | — | 383 | ~95% | (та же) | стабильная альтернатива d=4 |
| 5 | Tiel UD-IQ3_XXS | r438-Vk plain | 34.7 | — | 324 | ~93% | — | без MTP |
| 6 | Super Roc Tiel ROCmFP4 | Super Roc plain | 30.82 | — | 380 | ~95% | (та же) | MTP-головы нет |
| 7 | Qwen4 IQ2_XXS + head Q8 | r438-ROCm MTP n=1 | 27.8 | — | 392 | ~85% | **GPQA 86.9, DeepSWE 61.8, 1M ctx, vision** | 🧠 умнейшая general-модель; IQ2_XXS — компромисс |
| 8 | Qwen4 IQ2_XXS | r438-Vk plain | 28.17 | 12.3@124k (ROCm-сервер, MTP) | 295 | ~85% | — | глубина: −46% (PLE) |
| 9 | Strata Compact 8GB | strata-q4-lite MTP K=1 | 24.4 | — | — | 89.3% s-n-w | Qwen4 family | компактный Qwen4 |
| 10 | Strata Balanced 17.2GB | strata-q4-lite MTP K=1 | 18.9 | — | — | 96.8% s-n-w | — | 🎯 максимум качества Qwen4 в .strata |
| 11 | Inkling-2 GSQ IQ3_S 11.4GB | r438-Vk | 21.38 | — | 160 | **99.4% task-avg** | DeepSWE 48.2 | лучший квант по точности/GB |
| 12 | Qwen3.8-27B GSQ IQ3_S 11GB | r438 (vk/rocm) | 7.05 | — | 94 | 99.4% | GPQA 89.2, агентика слабая | dense, медленно на iGPU |
| 13 | Qwen3.6-35B-A3B NPU2 21GB (q4nx) | FLM NPU (XDNA2) | ~17.5 end2end | — | — | ~93-95% | SWE 64.4 (KAT-реплей) | NPU-путь медленнее GPU; резерв |
| 14 | Ternary-Bonsai-2.5 Q2_0 7.1GB | r438-vk | 10.93 | — | 94 | ternary ~90% (заявл.) | слабее всех | не для продакшена |
| — | Qwen4 IQ1_S 19.8GB | r438 / vk | 27.9-30.3 | — | 300-407 | ~75% | — | ❌ не рекомендую |
| — | Qwen4 IQ2_XXS Super Roc | Super Roc | — | — | — | — | — | ❌ storage type 17 (IQ не поддерживается) |

**Вердикт по цели 50 tok/s**: на этом железе (~120 GB/s shared, 30 GB RAM) недостижим ни на одном
адекватном кванте 35B-A3B. Достижимый потолок ≈ 40 t/s (Tiel+MTP+Vulkan) — это ~80% от теории
(активные ~1.2-1.5 GB/token × 120 GB/s ≈ 80-100 t/s без учёта inefficiency). Для 50+ tok/s нужно
железо с ≥256 GB/s (Strix Halo MAX+395: те же модели дают 84-107 t/s на Super Roc).

**Финальные рекомендации:**
1. **Повседневный чемпион**: Tiel-Coder-35B-A3B MTP UD-IQ3_XXS + `RUN-TielMTP-Vulkan-CHAMPION.sh`
   (40.2 t/s пусто; 22.7 @125k честно, ~93% качества, 12.7 GB).
2. **Если нужна максимальная «умность» кода**: KAT-Coder-V2.5-Dev MTPq8 + Super Roc d=4
   (`RUN-SuperRoc-gfx1152.sh`, 39.2 t/s, SWE-bench 69.4) — НО на глубоком контексте проигрывает
   plain (12.7 vs 14.6 @122k) и Tiel MTP (22.7 @125k).
3. **Если нужен Qwen4** (vision/1M ctx/GPQA): IQ2_XXS + MTP-head на ROCm (27.8) или Strata Balanced
   (96.8% quality, 18.9 t/s). IQ3_XXS (26.8 GB) — только с 32+ GB RAM. На 125k контексте — 12.3 t/s.
4. **Длинный контекст**: Tiel MTP (22.7 t/s @125k) — чемпион; деградация плавная, в сессиях
   50-100k будет ~30 t/s. Старые «34 @128k» — артефакт bench-протокола (см. раздел D).






### F. Характеристики и фичи моделей (2026-12-06, полная версия в FINAL-TABLE.md)

| Модель | Архитектура | Параметры |Ctx | Модальности | Уникальные фичи |
|---|---|---|---|---|---|
| Qwen4-35B-A3B (qwen4exp) | MoE, гибрид Gated DeltaNet + Qwen Sparse Attention | 35B / 3B act + 20B n-gram emb + 2B MTP; 40 слоёв; 256 exp (8r+1s, ffn 512) | **1M нативно**, out 262K | **текст+картинки+видео** | PLE/engram n-gram таблица 10.7GB (bigram/trigram); MTP 1 слой multi-step; gated residual 4 ветви; thinking off/low/high/xhigh; LiveCodeBench 81; #1 open-weight класса |
| KAT-Coder-V2.5-Dev (qwen35moe) | MoE, GDN-гибрид | 35B / 3B act; 256 exp / 40 слоёв | 262K нативно (YaRN →1M) | только текст (vision нет в open-весах) | **embedded MTP Q8**; thinking on/off + preserve; structured tool-calls; SFT 127K + RL; abliterated; **SWE-bench Verified 69.4 SOTA** |
| Tiel-Coder-35B-A3B (qwen35moe) | MoE, GDN-гибрид | 35B / 3B act; 40 блоков; 256 exp; d_model 2048 | 262K | текст | agentic-coding fine-tune (база Ornith-1.5-35B-A3B); **MTP-head 0.4B встроен** (MTP-репо); Sharp template; MIT |
| Qwen3.8-27B (qwen35 dense) | dense, 16×(3×GDN→FFN → 1×Gated Attn→FFN) | 27B | 262K / 1M ext | текст | MTP 1 слой; GPQA 89.2 (знание), агентика слабая (TB 5.6) |
| Inkling-2-Mini (inkling2_loop) | MoE, **loop-архитектура** | 26.4B / 3.4B act; 24 слоя; 128 exp (8 act) | **1M (1,024,000)** | текст | thinking-модель; Apache 2.0 |
| Qwen3.6-35B-A3B NPU2 (FLM) | MoE | 35B / 3B act | — | **мультиимальна (vision_weight)** | NPU2 q4nx формат; **база KAT-Coder/Tiel**; SWE 64.4 |
| Ternary-Bonsai-2.5-27B (qwen35) | **ternary dense ~1.76-bit** | 27B (24.35B LM + 0.47B vision + 2.54B embed) | 262K | vision-компонент есть | MTP-вариант; «90% FP16 agentic» — заявление PrismML |

Ключевое: **мультиимальность (vision) — только у Qwen4 и Qwen3.6-NPU2**. 1M-контекст — Qwen4, Inkling-2,
Qwen3.8-27B (ext). MTP «из коробки» — Tiel MTP, KAT (embedded Q8), Qwen3.8, Bonsai (вариант); Qwen4 —
отдельный head (наш +2B MTP Q8_0 файл).

### G. Чемпионы в OpenCode (2026-12-06)

Три чемпиона зарегистрированы как OpenAI-совместимые провайдеры в `~/.config/opencode/opencode.json`
(переключение — через выбор модели в TUI; сервер конкретного чемпиона должен быть запущен):

| Провайдер | Модель | Порт | Движок / флаги (как замерялись) |
|---|---|---|---|
| `tiel/tiel-mtp-iq3xxs` | Tiel MTP UD-IQ3_XXS | 8081 | build-r438-vk llama-server, `--spec-type draft-mtp --spec-draft-n-max 1`, -fa on, q8 KV, **c 131072 --parallel 1** |
| `kat/kat-coder-mtpq8` | KAT-Coder MTPq8 ROCmFP4 | 8082 | superroc serve, `--speculative mtp --mtp-model <сам файл> -d 4 --min-draft-tokens 1`, **c 131072** |
| `qwen4/qwen4-iq2xxs-mtp` | Qwen4 IQ2_XXS + MTP-head Q8 | 8083 | build-r438 llama-server (ROCm!), `-md <head> --spec-type draft-mtp`, `-lzm on` обязателен, **c 131072 --parallel 1** |

Запуск/остановка: `qwen4-notes/serve-champions.sh tiel|kat|qwen4|stop-all|status`.
Одновременно в памяти только ОДИН чемпион (30 GB RAM) — скрипт убивает сервер своего порта перед стартом.
Замечания:
- llama-server для build-r438-vk достроен отдельно (цель llama-server, 2026-12-06).
- Qwen4+MTP — ТОЛЬКО ROCm-сборка (Vulkan крашится, GGML_ASSERT ops.cpp:12941).
- **Контекст 131072 (128k) у всех трёх** (по требованию пользователя; было 32768/16384).
  У llama-server добавлен `--parallel 1` — иначе KV умножается на число слотов (4×131072 не влезет).
  limits в opencode.json: context 131072 / input 126976 / output 4096. KAT prep_mem поднят 20→22 GB.
  Все серверы подтверждены: n_slots=1, n_ctx_slot=131072; KAT RSS 18.6 GB (host avail падает до ~3.5 GB —
  впритык, не запускать параллельно с тяжёлым); Tiel/Qwen4 живут в GTT, RSS 0.6-11.7 GB.
- Проверка каждого сервера: /v1/models + chat-completion → лог /tmp/opencode/champion-serve-test.log.

**End-to-end проверка (2026-12-06, все три PASSED):**

| Чемпион | /v1/models | Chat | tg в сервере (пустой) | Примечание |
|---|---|---|---|---|
| tiel (8081) | ✅ | ✅ «4» | 39.1 t/s | acceptance 0.8 |
| kat (8082) | ✅ | ✅ «4» | 37.2 t/s | acceptance 0.64 (16/25) |
| qwen4 (8083) | ✅ | ✅ «Четыре» | 21.7 t/s* | *короткий ответ 29 tok, acceptance 0.38; bench 27.8 — на длинной генерации |

**Инцидент OOM и фикс (важно!):** первый прогон KAT убил OOM-killer (16:31:29, superroc,
journalctl: kswapd0 invoked oom-killer). Причина: после теста Tiel page cache держал его
13.6 GB файла → MemAvailable упал до 13.9 GB, Super Roc (нужно ~20 GB) добил. Уронил заодно
shell-демон OpenCode (task_memcg=Alacritty). Фиксы в `serve-champions.sh`:
1. `evict-model-cache.py` — `posix_fadvise(DONTNEED)` по всем большим .gguf в qwen4-models/
   (без root; вытесняет clean page cache, RAM возвращается сразу).
2. `prep_mem` guard — перед стартом проверяет MemAvailable ≥ нужного (tiel 14 / kat 22 / qwen4 24 GB),
   иначе отказ вместо падения в OOM.
3. kill_port: awk-паттерн `:$1$` (был `:$1 ` — не матчил строку ss с переносом, stop-all не убивал KAT).
После фикса: KAT и Qwen4 поднялись с 28 GB available, stop-all работает, порты освобождаются.

### H. Серверные 128k-замеры чемпионов + A/B изоляция деградации (2026-12-06 вечер)

**Метод**: llama-server/Super Roc serve с 128k, OpenAI chat-completions, реальный fill синтетикой
(~3.35 chars/token), 128 токенов генерации, temperature 0. Скрипты: `/tmp/opencode/test-128k.py`,
`/tmp/opencode/ab-128k.py`; логи `/tmp/opencode/test-128k.log`, `/tmp/opencode/ab-128k.log`.

**Первый прогон (test-128k.py):**

| Чемпион | tg пусто | tg @ deep | prompt_tokens | wall prefill+gen | RSS |
|---|---|---|---|---|---|
| tiel | 43.78 | 22.72 | 124 644 | 756 s | 0.6 GB |
| kat | 39.20 | 15.91 | **96 906** ⚠ недобор (probe 2.61 ch/tok) | 410 s | 18.7 GB |
| qwen4 | 22.93 | 12.25 | 124 477 | 460 s | 11.7 GB |

**A/B (ab-128k.py) — изоляция причин:**

| Тест | tg | Глубина | Примечание |
|---|---|---|---|
| tiel **plain** @125k | **16.76** | 122 618 | БЕЗ MTP — ещё медленнее MTP! |
| tiel MTP @30k | 37.09 | 29 565 | acceptance 0.88 |
| tiel MTP @60k | 30.14 | 58 951 | acceptance 0.81 |
| kat MTP d=4 @125k (испр. fill) | **12.67** | 122 481 | подтверждает 15.9@97k тренд |
| kat **plain** @125k | **14.59** | 122 481 | на глубине MTP ПРОИГРЫШ |
| superroc **bench -p 131072** репро | tg 36.78 / pp 203.32 | — | ⚠️ артефакт: tg ≠ глубина |

**Выводы:**
1. **Старая колонка «tg@128k» в таблицах bench — артефакт протокола**: bench гоняет tg128 отдельной
   короткой последовательностью (доказано репро: pp131072 реально 203 t/s, а tg 36.78 = уровень пустого).
   Честная глубина только через сервер с реальным fill.
2. **Деградация с глубиной есть у всех** (Tiel 43.8→37.1@30k→30.1@60k→22.7@125k). У Tiel
   draft-acceptance НЕ падает (0.85@124k) — деградирует сам decode, не спекуляция.
3. **MTP на глубине**: Tiel MTP (22.7) > plain (16.8) — MTP выигрывает; KAT MTP (12.7) < plain (14.6) —
   у Super Roc на 122k draft-прогон дорожает сильнее выигрыша. Для KAT в OpenCode на длинных сессиях
   имеет смысл `--speculative off` (проверить).
4. **Qwen4 −46% на глубине** (22.9→12.3): PLE 10.7 GB lazy-read на каждом токене.
5. Финальная рекомендация по профилю сессии: короткие сессии → любой чемпион на пустом 39-44 t/s;
   длинные (>60k контекста) → **Tiel MTP (30.1@60k, 22.7@125k)** — чемпион глубины.
6. **f16-KV vs q8_0-KV у Tiel @125k — ОПРОВЕРГНУТО** (`/tmp/opencode/tiel-f16kv.py`,
   лог `/tmp/opencode/tiel-f16kv.log`, 22:01–22:13):
   | KV | MTP tg | plain tg |
   |---|---|---|
   | q8_0 (наш конфиг) | 22.7 | 16.8 |
   | f16 | 21.5 | 16.3 |
   f16 НЕ быстрее (−5%/−3%, в пределах шума, но тренд一致). Вывод: деградация с глубиной —
   **внимание/decode на gfx1152, а не KV-квантизация**. q8_0 KV оставляем в серверных конфигах.
   Draft-acceptance @125k f16-MTP: 0.83 (тот же уровень, что у q8 — 0.85).

## 2026-12-07 — Radiance 2.6.0 на gfx1152: сборка, баг disk-tier, первые замеры

**Движок**: Radiance 2.6.0 (codeberg.org/StillDeadcode/radiance, 9daa52a), сборка из исходников
(ROCm 7.17 / clang-24, `./build.sh`). Авто-детект цели сработал: libr3d `^gfx11` → gfx1152,
libhalo `^gfx115` → тоже (APU-ядра). Плагины: libr3d.so + libhalo.so + 30+ arch-плагинов.
`amdgpu.cwsr_enable=1` уже был.

**Модель-кандидат**: keptn/ornith-1.5-35B-A3B-w4a8 (19.75 GB .rad, qwen35_fp8-плагин, MTP-драфтер
глубина 3 встроен). `--check` принял, контейнер 2.x-формата.

### Баг 2.6.0: disk-tier + expert_tiered не стартует (исправлен локально)
Симптом: `E mover: no pinned memory for the file tier's 4 staging slots of 1.55 MiB` при ЛЮБОМ
host-pool-mib (проверено 4096/8192/12288 MiB).
Причина: APU-ledger — host pool и VRAM делят один 24-GiB бюджет (ttm.pages_limit); claimable
10.60 GiB после arena/staging/queues, «left to the host» 3.83 GiB. Эксперты ornith 15.91 GiB >
14.24 GiB (VRAM+pool максимум) → без disk-tier OOM. С disk-tier: planner.cpp:1279 резервирует
file_stage_reserve (staging 4×1.55 MiB + окна 4×32 MiB + zero 8 MiB) из СВОЕГО host_budget, но
mover.cpp:245 extra-pool жадно добивает весь surplus pool свободными slot'ами ДО резерва staging
(строка ~350) → staging всегда пуст.
**Фикс** (core/place/mover.cpp, +17 строк, локальный патч): в расчёте `spare_host` вычитать
`file_stage_reserve(widest_ssd, routed)` — surplus остаётся под staging/окна/zero.
После патча: **орниф загрузился за 9.0 s, 7.98 GiB/карту** (VRAM 5.10 + host pool 12.10 + 2.65 GB
холодных экспертов стримятся с NVMe per-step).

### Рабочий конфиг APU (serve-radiance.sh)
max-num-seqs 1 (протокол последовательный; KV 1.51 GiB вместо 6.02 при 4 seqs), kv-cache-dtype i8,
host-pool-mib 12288, weights-disk-tier true, kernels libhalo:libr3d:libavx:libref,
max-model-len 131072, MTP auto (глубина 3).

### Первые замеры ornith (empty context, сервер 384 gen, essay-prompt)
- **MTP auto + libhalo: 24.9 tok/s** (ttft 0.47s)
- MTP auto + libr3d-приоритет: **25.4 tok/s** (+2%, шум — выбор ядер не узкое место)
- **spec off (MTP выкл): 20.0 tok/s** → MTP даёт +24%
- Стрим-бенч недосчитывал токены (reasoning-дельты под другими ключами) — исправлено;
  ориентир — серверные `tok/s` в логе.
- Для сравнения: Tiel MTP IQ3_XXS 40.2, KAT MTPq8 39.23 (пустой, CLI). Ornith w4a8 медленнее:
  2.65 GiB экспертов стримятся с NVMe на шаг (~100 MB/s O_DIRECT) + w4a8 GPTQ-эксперты.

### Глубина 125k у ornith — заблокирована disk-tier'ом
125k-prefill: каждый 8192-токенный чатурн рутит ВСЕх 256 экспертов × 40 слоёв → постоянный
стрим с NVMe; за 11 мин прочитано 162 GB (read_bytes), прогресса нет ( watchdog «step: nothing
logged for 21s» × 15). Bench убит. Вывод: disk-tier годится только для empty/короткого контекста.
**Разблокировка**: raised `ttm.pages_limit` (boot param 6291456 стр = 24 GiB → нужен root):
+2-3 GiB GTT → эксперты 15.91 GiB влезают в VRAM+pool без disk-tier. Команда для пользователя:
`echo 6815744 | sudo tee /sys/module/ttm/parameters/pages_limit` (26 GiB) — и перезапуск
radiance (движок читает лимит при старте).

### Inkling-2-Mini IQR-V4 на Radiance (14.43 GB, DFlash2 depth 7)
Загрузился БЕЗ disk-tier (VRAM 6.07 + pool 7.98, 0 B on disk, 32.5 s).
**17.8 tok/s** (сервер, 384 gen) — медленнее Vulkan IQ3_S (21.38). Drafter: DFlash2 (7 токенов
одним блочным проходом), не MTP.
**Глубина 121k** (rad-bench 122k, CPT=3.0 калиброван): tg=4.36, ttft=15.0s (холодный prefill
первого прогона 870s ≈ 7 мин прогрел prefix-cache). Деврада −76% — куда хуже Tiel (−44%).
Radiance-деградация с глубиной сильно хуже champion-стека.

### MiniCPM5-2B IQ8R (smoke)
Контейнер `-iq8r` всё равно block-fp8 В ДРАФТЕРЕ → `num-speculative-tokens: 0` лечит.
Загрузка 1.0 s, **38.6 tok/s** (256 gen). Движок работает end-to-end на gfx1152. ✓

### Форк radiance-strix (jsaigou, 1.17.0) — w4w5: собран, но структурно не влезает
Сборка из исходников под gfx1152 (989 целей, RC=0). Два локальных патча, чтобы libhalo
(Strix Halo-библиотека) собралась и загрузилась на Krackan:
(а) `libhalo/CMakeLists.txt`: фильтр целей `^gfx1151$` → `^gfx115[12]$` — gfx1152 та же
RDNA3.5 ISA (wave32 + WMMA gfx11 layout), « garbage on other targets » сюда не относится;
(б) `libhalo/halo_rows.cpp` `rad_plugin_open()`: KFD-проверка `gfx_target_version == 110501`
→ `|| 110502` (иначе «plugin declines this machine»).

**Ядра**: libr3d форка НЕ годен для w4w5 — `had_quant_act_fp8`/`gated_had_quant_fp8` только
K==128 (single-group форма gfx1102), модель требует n=2048/512 → 222 device-банда без ядра.
Есть их в libhalo. Но `libhalo:libr3d` вместе = конфликт схем (sample_logprobs, mla_attn —
разные роли операндов) → loader отклоняет конфликтный плагин и валит загрузку.
**Рабочая комбинация: `--kernels libhalo:spechub`** (MTP-драфтер depth 3 активен).

**БЛОКИРОВКА w4w5 (структурная, не конфигурационная)**: experts 17.06 GiB (10496 юнисов
gate_up+down+scale) требуют полной резидентности VRAM+pool — file-tier (`--weights-disk-tier`)
не читает relayout-юнисы in-place («stored form is not the container's: a relayout, a dtype
conversion or a shard») → 1884 юниса × 3.08 GiB «fits in no tier» → E NOMEM.
Ограничение НЕ зависит от host-pool-mib (проверено 12288→13312: gap константен, обе стороны
−1): experts_VRAM + pool_room = 24(GTT) − OH(4.58; host_reserve=PHYS/8=3.83 hardcoded
engine_bringup.cpp:1847) − statics(2.85) − KV − emb(0.97) ≈ **15.6 GiB при KV→0 < 17.06**.
Вывод: **w4w5 не запустится на 24-GiB GTT ledger ни при каком контексте**.
Варианты разблокировки: ttm.pages_limit ≥26 GiB (root, boot param) + ctx ≤32k (впритык
4.95 ≤ 5.12); либо патч host_reserve PHYS/8→PHYS/24 + ctx 32k. Решение — за пользователем.

**Итог по Radiance-матрице** (решение пользователя 2026-12-07 — тема закрыта, w4w5 как
заблокированная): оригинал 2.6.0 — ornith ✓ (24.9-25.4 tok/s empty, MTP +24%,
125k заблокирован disk-tier'ом), inkling ✓ (17.8 empty / 4.36@121k), minicpm5 ✓ (38.6 smoke);
форк 1.17 — w4w5 структурно заблокирован памятью. Radiance проигрывает champion-стек
(Tiel 40.2 / KAT 39.23): на APU-24GiB все 35B-модели упрутся в ledger; преимущество
llama.cpp r438 в плотной упаковке IQ3-квантов (13-15 GB) против 17-21 GB .rad-экспертов.
Radiance имеет смысл на Strix Halo (128 GB unified) или dGPU.

### 2026-12-09 — QWEN4-35B-A3B НА RADIANCE: вывод «отсеян арифметикой» ПЕРЕСМОТРЕН, модель ЗАПУЩЕНА

По указанию пользователя — fresh-разбор Radiance с нуля (не доверять выводам предшественника).
**Итог: Qwen4-35B-A3B IQ3R-V4-DFlash2 работает на gfx1152, энграмма (PLE) на диске.**

**Ключевые факты, добытые из кода/доков:**
- PLE/engram = n-gram-таблица (40 слоёв, `embed_lookup_q`, rtn fp8_e4m3, 19.07 GiB в IQ3R-V4).
  `ngram-placement: disk` → host-gather (libavx `avx_ngram.cpp`) читает строки **прямо из mmap
  .rad-контейнера**; пул памятью не charged (`planner.cpp::pin_mapped`). `auto` не годился бы —
  мог resolve'нуть в `ram` (19 GiB locked). YAML-ключ валиден (fleet-парсер строит ключи из
  имён флагов движка; проверено `rad-yaml`).
- libhalo 2.6.0 нативно покрывает gfx1152 (`^gfx115`): QSA (qsa_block_key/score/select/work),
  attn_paged_gqa8 h256, GDN-ядра, MTP/DFlash2 (dflash_select/dflash_tree). Форк strix не нужен.
- Арифметика: контейнер 36.10 GiB = PLE 19.07 (на диск, вне ledger) + experts 12.63 +
  trunk/drafter ~4.3. Резидент 16.94 GiB < claimable ~19.4 → **влезает** (предшественник
  сравнивал все 36-39 GiB с ledger — ошибка).

**Два подводных камня (оба решены):**
1. `num-speculative-tokens: 2` (doc, MTP-голова) отвергнут DFlash2-контейнером: query-блок
   должен быть степенью двойки, чекпоинт обучен на 8 → **spec=7, draft-window adaptive**.
2. `hc_write_read` (fused hyper-connection) есть только в libr4d → declare unsupported.
   Лечится `RADIANCE_HC_WRITE_READ=0` (libhalo имеет расщеплённые hc_enter/write/read/project).

**Старт-отчёт (ledger):** VRAM 7.20 + host pool 8.50 + disk 0 B + **mapped 19.07 GiB**;
disk-tier weights не понадобился; KV i8 1.49 GiB / 131120 tok (весь 128k резидент);
load 17.01 GiB за 44.4 s. Скрипт: `qwen4-notes/serve-qwen4-rad.sh`.

**Замеры (серверные timings — radiance 2.6.0 отдаёт их в non-streaming ответе; клиентский
стрим занижен bund'лингом reasoning-дельтов):**
- **empty tg (384 gen, essay): 32.73 tok/s**, draft 213/560 (38% acceptance).
  Быстрее llama.cpp Qwen4 IQ2_XXS (27.8) при кванте ВЫШЕ (3-bit trellis vs 2-bit UD);
  inkling-Radiance был 17.8.
- **depth 125k cold: 29.57 tok/s** (prompt 125351, ttft 219.2s ≈ 570 tok/s prefill,
  draft 209/497 = 42%). Первый холодный @112k: 29.48 (41%) — согласуется. **Деполно всего
  −10%** (32.73→29.5) — QSA sparse-attention (top-512 блоков) + полная резидентность весов.
  Для сравнения: llama.cpp Qwen4 12.3@124.5k (−56%), Tiel MTP 22.7@125k (−44%),
  inkling-Radiance 4.36@121k (−76%). **Лучшая глубина среди всех протестированных стеков.**
- Аномалии/нюансы: (1) один холодный прогон дал 74.2 tok/s при 92% acceptance — дегенеративный
  повторяющийся выход (non-determinism), повторный прогон того же промпта — 29.57 со связным
  эссе; (2) ТЁПЛЫЙ прогон с prefix-hit (cache 110592) — ttft 29.7s, но `hit_holes_draft`
  обнуляет drafter-окно → acceptance 0%, tg 16.8 (патология; кандидат на
  `--checkpoint-draft-window: true`); (3) pp ≈ 726 tok/s.

Сравнение: Tiel 40.2 / KAT 39.23 — чемпионы remain; но Qwen4 (лучший общий интеллект
среди ≤40B open) теперь жив на Radiance и это третий рабочий 35B-стек на APU.

### 2026-12-09 (вечер) — ОПТИМИЗАЦИЯ QWEN4-RADIANCE: контекст ×2 (131k→262k) БЕЗ потери скорости

Задача: выжать скорость и максимизировать контекст. Полный sweep в RUN-Radiance-gfx1152.sh §5b;
протокол — rad-exp.sh (evict → setsid-сервер → empty r1/r2 → pp-зонд 741 tok), один bench за раз.

**Механика потолок­а контекста (единый 24 GiB GTT-ledger):** statics + expert-slab + KV +
activation-arena + host-pool (pinned, charged 1:1). KV i8 = 10.70 KiB/ток (262144 → 2.81 GiB).
При max-model-len >131k planner растит KV за счёт expert-slab → pool-переполнение → weights-
from-disk спилл. **Disk-спилл ЛЮБОГО размера убивает decode**: file-stager paced каждый шаг с
NVMe — 2.51 GiB → futex-hang 80s+, 1.20 GiB → hang, 784 MiB → tg 11.29 (ttft 25s на 51 tok!),
84 MiB → терпимо. Вывод: disk must be 0 B.

** Champion ctx262b2 = max-model-len 262144 + host-pool-mib 12288 + max-num-batched-tokens
2048 + checkpoint-draft-window true:**
- arena 3.33→1.11 GiB (чанки и так ≤2048 по checkpoint-interval — pp не страдает);
- disk 0 B (VRAM statics 3.44 + pool 12.26 = все 16.94 GiB весов резидентны);
- KV 2.81 GiB = **262216 токенов** (1.0 sessions @262144);
- tg **31.17/33.36** (шум baseline 32.73), pp **707.3** (baseline 726). **Контекст ×2 бесплатно.**
- APU-нюанс: pool 12 GiB на той же DRAM → чтение zero-copy, скорость не падает.
- RAM-рамка: pool 12.26 + ckpt 2.19 + reserve PHYS/8 3.83 + OS ≈ 21 GiB / 30.6 — available
  ~3 GiB под нагрузкой; браузер держать скромным, pool выше не поднимать.

**Принято из sweep'а:** `checkpoint-draft-window: true` — нейтрально на empty (30.7-32.7),
лечит warm-патологию acceptance (тот же хит 110592: до cdw 0%/tg 16.8, после 42%/tg 31.0/
ttft 2.8s). **НО вечерняя доводка (ниже): warm-хиты на qwen4exp в целом ненадёжны → ship
без cdw и без слотов вообще.**

**Отклонено (данные):** ci8192+batch16k (tg 2.2/13.2, pp 23.4 — катастрофа); 262k/192k plain
pool 8 (hang от спилла); pool 10 @192k (784 MiB → tg 11.3); pool 12 @262k batch 8192 (arena
3.40 GiB режет KV до 52284 tok → 400 на длинных промптах); slots 0 (не ограничитель KV);
kv-resident 32768 стриминг (tg −12%, pp −23%); draft-depth0, spec-15, HC_QUANT_E4M3 —
нейтрально/no-op; prefill-interleave/mixed-step — irrelevant при max-num-seqs 1; i4r KV —
qwen4exp не сервирует rotated caches (только glm5next); expert-pin/profile — нет stats-JSON.

**Урок (откачено):** патч host_reserve PHYS/8→PHYS/24 в engine_bringup.cpp вызвал HOST OOM
(ядро убило radiance, anon-rss 14.3 GiB). На 30.6 GiB RAM pinned-запас не трогать. Движок
пересобран с откатом; unstaged-патч mover.cpp (+17 строк, нужен для disk-tier) сохранён.

**Глубина на ctx262b2:** prefill 223.8k tok идёт на полной скорости (528 tok/s, ttft 424s),
НО decode на 224k — tg 16.5, draft 0%, **дегенеративный выход** (повтор-петля с 1-го токена):
модель/квант упор в стену экстремальной глубины (гипотеза: QSA top-512 блоков за пределами
дальнобойного качества). **depth-112k (125000×CPT3.0): tg 37.39, draft 42%, выход связный** —
контекст до ~125k надёжен холодным путём (cold 125351: tg 27.8 связно; cold 111926: 29.9-32.4).

**WARM-HIT CORRUPTION (ключевая находка вечера):** повторные запросы бьют в prefix-cache
(checkpoint-slots: linear-state GDN + drafter-окно, retention geometric-backoff/tip-only).
Матрица хитов (prompt+extend после восстановления):
`110592+1334 ✅ чисто (31.0/42%) | 110592+14759 ❌ | 81920+43431 ❌ | 124928+423 ❌ ×2` —
деген-петля «FERemes» с 1-го токена, draft 0%, tg ~17. **Порча EVEN от чистого источника
и под tip-only** → триггер = сам факт restore+продолжение, не глубина границы и не политика.
Заражение линии возможно (tip-чекпоинт сессии-жертвы замораживает порчу), но не обязательно.
Гипотеза механизма (core/mem/prefix.cpp): slot хранит состояние конца генерации, хит
релэйблится на interval-границу → позиционный сдвиг GDN-state. **Чистых хитов 1 из 4 —
режим непригоден (тихий деген = худший отказ).**
**★ Ship-решение: `checkpoint-slots: 0`** — движок сам: «every prefix hit prefills from the
start» → хитов нет → порча невозможна; cdw убран. Цена: нет warm-ускорения (повтор длинного
промпта платит полный TTFT ~200s @112k). Гарантия качества прежде скорости. RAM-бонус:
pinned-checkpoints 0 (−2.2 GiB к baseline), available ~5 GiB. Матрица/воспроизведение для
upstream-баг-репорта — RUN §5b.
**Верификация ctx262s0b (финал вечера):** empty tg 31.20/33.24 (draft 31/38%) — slots 0 не стоит
скорости; cold-112k tg 33.06, draft 46%, связно, ttft 196.65s (~570 tok/s); pp-зонд 717.1 tok/s;
serve-скрипт (slots 0) даёт идентичный YAML, sanity-прогон 32.34 связно. Сервер под чемпионом
оставлен запущенным на 127.0.0.1:8081.

**OpenCode-интеграция (по запросу пользователя):** в `~/.config/opencode/opencode.json` добавлен
провайдер `rad` (http://127.0.0.1:8081/v1) с моделью `qwen4` = «Qwen4-35B-A3B IQ3R-V4 (262k
champion)» — capabilities как у сервера (tools/image/video/reasoning none…xhigh, reasoning_content),
limits 262144/258048/32768. Конфиг пользователя (default `local/qwen4-radiance` → <remote-host>:18086)
НЕ тронут — чемпион добавлен рядом. Живой тест эндпоинта пройден (model=qwen4, finish stop).
Раздел G (3 чемпиона 2026-12-06) — историческая справка, актуальный чемпион = `rad/qwen4`.

## 2026-12-10 (день): radiance 2.8.0 + title-fix + защита слота

**Пул и пересборка.** 9daa52a (2.6.0) → ac71a05 (2.8.0) через 2.7.0: 1124 файла (libhalo/libavx
переписаны, qwen4exp_fp8 обновлён, server/adapters/*, документы). `./build.sh` — 174/174 fast-тестов
PASSED, бин 2.8.0 (328 MB). Все ключи нашего YAML живы; формат контейнера совместим (проверка
radfile — только более строгая валидация layout'а экспертов).

**Конфиг чемпиона без изменений** (serve-qwen4-rad.sh), плюс **`max-tokens-cap: 32768`** —
инженерный кап на выдачу любого запроса (per-model YAML-ключ, startup: «max_tokens capped at
32768»). Смысл: OpenCode title-путь слал `max_tokens = context − prompt = 261670`; модель
уходила в деген-петлю (tps 16, draft 0%, без EOS) и **навсегда** занимала единственный слот
(`max-num-seqs 1`) — чат «qq» ждал в очереди до `finish=abort` через 269 с. Кап режет до
32768 с `finish_reason length`, слот не блокируется вечно.

**Отключение title-генерации (вопрос пользователя).** В `~/.config/opencode/opencode.json`:
`"agents": {"title": {"disabled": true}}` — V2-ключ (schema: `Config.AgentEncoded.disabled`;
legacy `agent.title.disable` — deprecated, не использовать). Проверено: `/api/agent` больше не
показывает `title`; в серверном логе title-запросов (`msgs=2 tools=0 prompt=474`) нет. Конфиг
подхватывается live, рестарт OpenCode не нужен.

**Верификация 2.8.0 (тот же конфиг, evict перед стартом, load 39.1 s):**
- tg empty: r1 **37.29** / r2 **33.70** tok/s (256 tok; протокол §6 — промпт-эссе, иначе модель
  stopping'ится на 20-25 токенах и tg шумит) — уровень 2.6.0 (31.20/33.24);
- tg@112k: **33.14** tok/s (ttft 206.62 s, prefill 545 tok/s) == чемпион 33.06;
- pp-зонд 764 tok: 662.4 tok/s (чемпион 717.1 на 741 — разница протокола/шум);
- ssd_reads 0, KV 262216 токенов, disk-спилла нет;
- **связность**: rad-coherence.py — 3 промпта (русское объяснение, haiku, Python-функция),
  все `finish=stop`, `repeat12=0.00`, текст осмысленный (деген-метрика 0). Дефолт-режим мыслит
  (reasoning 51-475 токенов); `reasoning_effort: none` отключает thinking;
- **OpenCode end-to-end**: `opencode run --model rad/qwen4` → chat `tools=12 prompt=4920` →
  `finish=stop`, gen=95, **29.0 tok/s**, СВЯЗНЫЙ ответ; title-запросов нет.

**Потеря инструментария и возврат.** `/tmp/opencode` очищен — `rad-bench2.py`/`rad-exp.sh` утрачены.
Восстановлено как постоянные скрипты в `qwen4-notes/`: `rad-bench.py` (режимы `empty|depth|pp`,
JSON-отчёты `bench-<tag>.json`) и `rad-coherence.py`. Протокол замеров — RUN §6.

**Warning startup 2.8.0 (informational):** «small-bar: card 0000:c1:00.0 — host видит 512 MiB из
24 GiB VRAM; fix: Resizable BAR в firmware». На APU unified memory это норма; скорость не пострадала.

**Состояние:** сервер 2.8.0 запущен на 127.0.0.1:8081 (PID из `ss`), OpenCode-провайдер `rad/qwen4`
рабочий; default-конфиг пользователя (`local/qwen4-radiance` → <remote-host>:18086) не тронут.

---

## 2026-12-15 — IQ4R-V4 + DFlash2: скачан, замерен, приговорён (radiance 2.9.0)

**Задача:** добавить в конфигурацию IQ4R-квант Qwen4-35B-A3B с MTP и DFlash2 — «адекватный
квант, не самый маленький».

**Найдено и скачано:** `davetha/Qwen4-35B-A3B-Radiance-IQ4R-V4-DFlash2` (39.85 GiB) — 4-bit
trellis-эксперты (GPTQ-калиброванные) + 5-bit trunk, rotated int8 остальное, vision tower и
MTP-голова сохранены, DFlash2-драфтер смержен `rad-convert --reuse`. sha256 = LFS-oid HF ✓.
Формат RAD1 v2 — совместим с 2.8.0/2.9.0 без конвертации. Автор таргетит 32-GiB R9700
(272 tok/s DFlash2 adaptive); глубина drafter'а строго 3 или 7 → у нас spec=7.

**Radiance 2.9.0:** pull ac71a05→acd9098, 180/180 fast-тестов PASSED, бин 335.6 MB. Локальный
патч mover.cpp (file-tier staging reserve) замещён апстримом — `file_stage_reserve` теперь
charge'ится до fill host-pool в planner'е. Копия патча: `qwen4-notes/mover-filetier-2.8.0-local.patch`.

**Приговор — арифметика ledger'а:** claimable ≈ 18.8 GiB (24 − fixed 1.36 − left-to-host 3.83);
IQ4R требует statics 3.37 + веса 19.45 = 22.8 GiB — не влезает **даже при KV=0**. Disk-тир
обязателен и убивает decode (file stager paced с NVMe, ~35 ssd_reads/токен в деграде):

| конфиг | tiers | tg empty | ssd_reads |
|---|---|---:|---:|
| pool 16384 @ 262k | STARTUP OOM (claimable 2.82 < statics 3.37) | — | — |
| pool 12288 @ 262k | disk 3.05 GiB | **2.01 / 6.64** | 21-25k |
| pool 14336 @ 131k | disk 1.34 GiB | **4.87 / 14.03** | 8-10k |
| чемпион IQ3R @ 262k | disk 0 B | **33.55** (2.9.0) | 0 |

Качество контейнера ЦЕЛОЕ (релеевское рассеяние связно, finish=stop, repeat12=0) — приговор
только скорости и контекста. PLE-таблица (19.07 GiB, та же что у чемпиона) бутылочным
горлышком НЕ была — весь деград из expert file-tier.

**Что осталось в конфигурации:**
- `serve-qwen4-rad-iq4r.sh` — артефакт с вердиктом в заголовке (для ≥32 GiB VRAM — годен);
- OpenCode: entry `rad/qwen4-iq4r` добавлен и снят в тот же день (общий порт 8081 → тихая
  подмена IQ3R под nhãnом IQ4R); провайдер `rad` = один чемпион `qwen4`;
- чемпион-скрипт и YAML не менялись; `local/qwen4-radiance` (default) не тронут.

**Верификация чемпиона на 2.9.0:** tiers идентичны 2.8.0 (VRAM 3.44 + pool 12.26 + disk 0),
tg 33.55, ssd_reads 0, кап max_tokens 32768 ✓. Сервер 2.9.0 работает на 127.0.0.1:8081.

**Вывод:** чемпион остаётся IQ3R-V4-DFlash2. Для IQ4R на этом APU нужны чуда-минимум: карта
≥32 GiB VRAM, либо ctx ≤32k + batch 1024 + tower в RAM (впритык, агентам непригодно).
Подробный протокол — RUN §7; bench-отчёты: `bench-iq4r-e1/e2.json`, `bench-iq4r-131k-e1/e2.json`.

**A/B глубины DFlash2 (после IQ4R-приговора, тот же день):** вопрос «а может MTP быстрее?» —
в чемпион-контейнере MTP-головы НЕТ (парсинг каталога .rad: `mtp.*.weight` = 0, `dflash.*` =
77; MTP-only IQ3R-репо на HF отсутствует; MTP-билд — IQ4R-V4, но тот же ledger-дедлок).
Единственный рычаг — глубина DFlash2: spec 0 = 25.2, spec 3 = 38.4 empty / 34.1 depth,
spec 7 = 38.6 empty / 33.7 depth (acceptance 0.52 vs 0.39 — эффекты компенсируются).
**ВЕРДИКТ: spec 3 ≈ spec 7 в пределах шума; чемпион остаётся spec 7** (все бейслайны сняты
на нём, block-8 trained). Урок дня: spec-7 sanity 33.55 сразу после 40-GiB disk churn IQ4R —
артефакт состояния хоста, не конфиг; выборка ≥2 прогонов. Протокол — RUN §7b.

**rkcth IQ3R-V4 с нативным MTP (тот же день, после §7b):** протестирован как альтернатива чемпиону
— 36.66 GiB, sha256 ✓, MTP spec2 + draft-suffix on/6, BF16 hc-миксеры (KLD автора: PPL +1.03%
против BF16-референса с BF16 PLE). Итог: **−23% скорости** (резидентно 29.8 vs 38.6 — 6 serial-
проходов на шаг против одного block-pass у DFlash2) И структурный disk-тир 433 MiB на ctx 262144
(statics 3.60 + KV 3.07 > elastic) → для резидентности нужен ctx 131072. **Не чемпион.** Заодно
закрыт вопрос BF16-энграммы: готовых на живой базе нет, самоделка несоразмерна (70 GB + Grams
автора недоступны), а PPL +1% у IQ3R с fp8 PLE — заслуга 3-bit экспертов, не таблицы. Протокол —
RUN §7c; champion восстановлен и проверен (tg 37.58, disk 0).

**Чистка диска (2026-12-15):** по запросу «всё, кроме чемпиона» удалено ~615 GiB — qwen4-models
(421G GGUF-эпоха), все radiance-models кроме чемпиона (IQ4R/rkcth/ornith/inkling/minicpm/w4w5, 138G),
HF-кэш (57G). Диск: 92% → 22% (692 GB free). Чемпион цел (tg 38.04 post-clean), evict-скрипт
адаптирован отсутствием старых корней. RUN §7d.

**Чистка движков (2026-12-15):** удалено ~31 GiB — все движки кроме mainline radiance/ (strix-форк,
llama.cpp×3, strata, superroc, ROCmFPX/FP4, rocm-nightly, rocwmma, strata-app, Tiel/KAT).
Единственная неповторимая работа (3 локальных git-дифа + Qt-заготовки) →
`qwen4-notes/archive/old-engines-2026-12-15/`. Диск: 166G used / 721G free (19%; итог дня 92%→19%).
RUN §7e.

**Реструктуризация репозитория (2026-12-15):** ~195 файлов в корне → тематические
каталоги: `docs/` (wiki, FINAL-TABLE, SOTA, ACTION-NEEDED), `protocols/` (8 RUN-файлов),
`scripts/serve/` (5 launch-скриптов), `scripts/tools/` (bench/инструментарий),
`data/bench/` (30 JSON), `data/logs/` (70 логов), `data/rebench-20261206/`, `patches/`.
README переписан как гайд: чтение-гайд, дерево, хронология эпох, таблица «старый путь →
новый». Инструменты синхронизированы: rad-bench.py пишет в data/bench/, serve-скрипты
зовут evict по новому пути. Верификация: bash -n / py_compile / evict-прогон / чемпион
resident. Исторические документы (RUN/wiki) сохранены с оригинальными путями — маппинг в README.

**Кандидат Swift MX3.2-DFlash2 — приговор: не чемпион (2026-12-15, ночь):** испытан
`davetha/Swift-Qwen4-35B-A3B-Radiance-MX3.2-DFlash2` (36.85 GiB, sha256 ✓) — reasoning-efficient
файнтюн Qwen4-35B-A3B (заявлено −54.2% thinking-токенов, +7.0pp Terminal-Bench 2.1) в per-layer
mixed-precision (3/4-bit по KL) + DFlash2-драфтер, проверен автором на R9700. Конфиг = чемпион
(одна переменная: контейнер), порт 8082, скрипт-артефакт `serve-swift-rad.sh`. Ожидание spill'а
не подтвердилось: веса 17.76 GiB влезли (VRAM 3.93 + pool 12.52, **disk 0 B**), ssd_reads 0 везде.
Замеры today (interleaved, evict перед стартами): tg empty — Swift 33.1-38.1 (4 прогона) vs
чемпион 32.4/36.0 — **parity**; tg depth @112k — Swift 29.2/28.3 vs чемпион 34.3/30.5 —
**−11…−15%, распределения не пересекаются** (худший чемпион лучше лучшего Swift). Coherence
3/3 у обоих (repeat12 0.00). Thinking-токены на toy-промптах: смешанно (haiku 705 vs 900,
факториал 63 vs 46, небо 117 vs 114) — заявленное −54% не подтвернилось. **Вердикт: чемпион
остаётся IQ3R-V4-DFlash2 spec7.** Контейнер оставлен на диске до решения владельца. RUN §8.
