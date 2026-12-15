# ФИНАЛЬНАЯ ТАБЛИЦА — gfx1152 (Radeon 860M, Ryzen AI 7 350, 30 GB) — 2026-12-06
# (2026-12-09: добавлен Qwen4-35B-A3B IQ3R-V4-DFlash2 × Radiance 2.6.0 — #6; раздел Radiance пересмотрен; ВЕЧЕРОМ: оптимизация — контекст 131k→262k без потери скорости, см. RUN §5b)

Все движки собраны из исходников (AppImage не использовались): r438-форк ROCm+Vulkan, master Vulkan,
Super Roc, ROCmFPX, Strata q4-lite, FLM NPU.

## Главная таблица (модель × квант × движок × характеристики × точность × умность)

| # | Конфигурация | Характеристики / фичи модели | tg128 пусто | tg честная глубина (сервер) | pp512 | Точность кванта | Умность оригинала | Вердикт |
|---|---|---|---|---|---|---|---|---|
| 1 | **Tiel-Coder-35B-A3B MTP UD-IQ3_XXS (12.7 GB) × r438-fork Vulkan × draft-mtp n=1** | MoE 35B / 3B active; 40 блоков; 256 экспертов; GDN-гибрид (Gated DeltaNet + attention через слой); ctx 262K; **MTP-head 0.4B встроен**; agentic-coding fine-tune (база Ornith-1.5-35B-A3B); Sharp template; MIT; текст | **40.2** | **22.7 @125k** (37.1@30k, 30.1@60k) | 324 (bench) / 144-159 (cli) | ~93% (UD 3-bit dynamic) | SWE-Live 12/25; MMLU-Pro 73.7; Claw-Eval 67.2 | 🏆 ЧЕМПИОН: скорость+глубина+баланс |
| 2 | KAT-Coder-V2.5-Dev MTPq8 Q4_0_ROCMFP4 STRIX (18.3 GB) × Super Roc × d=4 | MoE 35B / 3B active; 256 exp / 40 слоёв; GDN-гибрид; ctx 262K нативно (YaRN → 1M); **embedded MTP Q8 (multi-step)**; thinking on/off + preserve-traces; structured tool-calls; SFT 127K + RL; abliterated; Apache 2.0; **только текст** (vision в open-весах нет) | 39.23 ± 0.04 | **12.7 @122k** (15.9@97k; plain 14.6) | 383 | ~95% (4-bit; ppl digit-identical ROCmFPX) | **SWE-bench Verified 69.4 — SOTA класса**; Multilingual 63.0; Pro 45.96; SciCode 44.2 | 🥈 максимум «умности» кода |
| 3 | Tiel UD-IQ3_XXS × r438-ROCm × MTP n=1 | (та же, что #1) | 35.2 | — | **438** | ~93% | (та же модель) | pp в 1.4× выше; для длинных промптов |
| 4 | KAT-Coder × Super Roc d=3 | (та же, что #2) | 35.70 ± 0.35 | — | 383 | ~95% | (та же) | альтернатива d=4 |
| 5 | Tiel UD-IQ3_XXS × r438-Vk plain | (та же, что #1) | 34.7 | — | 324 | ~93% | — | без MTP |
| 6 | **Qwen4-35B-A3B IQ3R-V4-DFlash2 (36.1 GB .rad) × Radiance 2.6.0 × DFlash2 spec=7** | Та же модель, что #8, но 3-bit trellis (GPTQ fwht128) вместо 2-bit UD; **PLE/engram 19.07 GiB fp8 — НА ДИСКЕ** (`ngram-placement: disk`, mmap host-gather, пул не charged); QSA sparse-attn (top-512 блоков); DFlash2 block-драйвер (обучен block-8 → spec=7); мультиимальна (vision tower в контейнере); ctx 1M нативно, серверно **262144** (2026-12-09 evening: pool 12288 + batch 2048 + checkpoint-slots 0 — warm-hit ненадёжен, см. раздел Radiance); Apache 2.0 | **32.73** (draft 38%); ctx262b2: 31.2/33.4 | **29.5 @125k** (29.48@112k) — **деградация всего −10%, ЛУЧШАЯ глубина среди всех стеков**; ctx262b2: **37.4 @112k связно** (draft 42%); @224k: tg 16.5, draft 0%, дегенеративный выход — стена экстремальной глубины | 726 (pp741); ctx262b2: 707 | IQ3R 3-bit trellis — выше 2-bit UD (#8) | (та же модель) | 🥇 король глубины; энграмма на диске, веса 16.94 GiB полностью резидентны (см. раздел Radiance) |
| 7 | Tiel Q4_0_ROCMFP4 STRIX × Super Roc plain | MoE 35B/3B; **без MTP-головы** в файле; attn K/V recipe gfx1151 | 30.82 | — | 380 | ~95% | (та же) | — |
| 8 | Qwen4-35B-A3B UD-IQ2_XXS (21.8 GB) + MTP-head Q8 × r438-ROCm n=1 | **MoE 35B / 3B act + 20B n-gram embedding + 2B MTP**; 40 слоёв; 256 exp (8 routed + 1 shared, ffn 512); **гибрид Gated DeltaNet + Qwen Sparse Attention**; **PLE/engram n-gram-таблица 10.7 GB** (bigram/trigram, lazy-load); gated residual (4 ветви, rank 256); **MTP 1 слой (multi-step)**; **ctx 1M нативно (1,048,576), out 262K**; **мультиимальна: текст+изображения+видео**; thinking off/low/high/xhigh (default high); tool-calls; Apache 2.0 | 27.8 | — | 392 | ~85% (2-bit UD) | **GPQA 86.9; DeepSWE 61.8; LiveCodeBench 81; #1 open-weight класса**; NL2Repo 51.7 | 🧠 лучшая general-модель |
| 9 | Qwen4 IQ2_XXS × r438-Vk plain (-lzm on) | (та же, что #8) | 28.17 | ~~20.33~~ артефакт; честно: 12.3@124k (ROCm-сервер, MTP) | 295 | ~85% | — | глубина: −46% (PLE) |
| 10 | Strata Compact (8 GB) × strata-q4-lite MTP K=1 | Qwen4 family; .strata-пак; PLE mmap с диска; MTP встроен в пак | 24.4 | — | — | 89.3% same-next-word | Qwen4 family | компактный Qwen4 |
| 11 | Strata Balanced (17.2 GB) × strata-q4-lite MTP K=1 | (то же, partial residency 9505/10240 experts VRAM) | 18.9 | — | — | **96.8% same-next-word** | — | 🎯 максимум качества Qwen4 |
| 12 | Inkling-2-Mini GSQ-RCO IQ3_S (11.4 GB) × r438-Vk | MoE 26.4B / 3.4B act; **loop-архитектура (inkling2_loop)**; 24 слоя; 128 exp (8 act); **ctx 1M (1,024,000)**; thinking-модель; Apache 2.0 | 21.38 | — | 160 | **99.4% task-avg** (ISTA) | DeepSWE 48.2; GPQA 86.9; TB 4.1 5.6 | лучший квант точность/GB |
| 13 | Qwen3.8-27B GSQ-RCO IQ3_S (11 GB) × r438 | **dense 27B**; гибрид 16×(3×Gated DeltaNet→FFN → 1×Gated Attn→FFN); ctx 262K нативно / 1M ext; MTP 1 слой; текст | 7.05 | — | 94 | 99.4% task-avg | GPQA 89.2 (агентика слабая: TB 5.6, DeepSWE 42.2) | dense — медленно на iGPU |
| 14 | Qwen3.6-35B-A3B NPU2 21GB (q4nx) × FLM/XDNA2 NPU | MoE 35B / 3B act; **vision_weight — мультиимальна**; NPU2 w4-формат; **база KAT-Coder и Tiel-линейки**; SWE 64.4 (KAT-реплей) | ~17.5 end2end | — | — | ~93-95% | SWE-bench 64.4; TB 2.1 32.0 | NPU — резерв, медленнее GPU |
| 15 | Ternary-Bonsai-2.5 Q2_0 (7.1 GB) × r438-Vk | **ternary ~1.76-bit dense 27B** (24.35B LM + 0.47B vision + 2.54B embed); ctx 262K; MTP-вариант существует; PrismML | 10.93 | — | 94 | ternary ~90% (заявл. «90% FP16 agentic») | слабее всех в сравнении | игрушечный уровень |
| ❌ | Qwen4 UD-IQ1_S (19.8 GB) × любой | (та же, что #8 — 1.56-bit) | 27.9-30.3 | — | 300-407 | ~75% | — | НЕ РЕКОМЕНДУЮ |
| ❌ | Qwen4 IQ2_XXS × Super Roc | (та же, что #8) | — | — | — | — | — | storage type 17 — IQ не поддерживается |

## Radiance 2.6.0 / форк radiance-strix (2026-12-07; gfx1152, из исходников)

Отдельная ветка исследования: AMD Radiance (codeberg.org/StillDeadcode/radiance) + форк
jsaigou/radiance-strix 1.17. Рабочий конфиг APU: max-num-seqs 1, kv i8, host-pool 12-13 GiB,
kernels libhalo:libr3d. Требуется локальный патч mover.cpp (баг file-tier staging — подробности
в RUN-Radiance-gfx1152.sh §1b).

| Модель (.rad) | Движок | tg пусто (сервер) | tg глубина | Вердикт |
|---|---|---|---|---|
| Ornith-1.5-35B-A3B w4a8 (19.75 GB, MTP d=3) | 2.6.0 + патч | **24.9-25.4** (MTP +24% vs spec-off 20.0) | 125k ✗ (2.65 GiB экспертов с NVMe на шаг — 162 GB read без прогресса) | рабочий, но медленнее champion-стека |
| Inkling-2-Mini IQ4R-V4 (14.43 GB, DFlash2 d=7) | 2.6.0 | 17.8 | **4.36 @121k** (деврада −76%) | проигрывает Vulkan IQ3_S (21.38) |
| MiniCPM5-2B IQ8R (smoke) | 2.6.0, spec 0 | 38.6 | — | end-to-end OK |
| Qwen3.6-35B-A3B W4W5-RTN (21 GB) | форк 1.17 + libhalo-патчи | ✗ не стартует | — | **структурно заблокирован**: experts 17.06 GiB > 15.6 GiB максимум ledger'а (disk-tier не читает relayout); решение — закрыть |
| Qwen4-35B-A3B IQ3R-V4-DFlash2 (36.10 GB) | 2.6.0 оригинал | **32.73** (384 gen, draft 38%); ctx262b2: 31.17/33.36 | **29.5 @125k cold** (ttft 219s; −10% от empty); ctx262b2: **37.4 @112k связно** (draft 42%); @224k: 16.5, дегенеративно (стена глубины) | ✅ **РАБОТАЕТ** (2026-12-09): PLE 19.07 GiB на диске (`ngram-placement: disk`), веса 16.94 GiB резидентны, disk-tier 0 B; spec=7 (DFlash2 block-8) + `RADIANCE_HC_WRITE_READ=0`; **default с вечера 2026-12-09: ctx 262144 + pool 12288 + batch 2048 + checkpoint-slots 0** (контекст ×2 без потери скорости; slots 0 — warm-hit corruption: 3 хита из 4 дают тихий деген-вывод, матрица+репро в RUN §5b; ценой нет warm-ускорения); sweep — RUN §5b; главная таблица #6 |
| Qwen4-35B-A3B IQ4R-V4-DFlash2 (39.85 GB) | 2.9.0 | ✗ **2.01-6.64** @262k (pool 12288, disk 3.05 GiB); ✗ 4.87-14.03 @131k (pool 14336, disk 1.34 GiB) | — (до глубины не добраться: ttft 300-токен промпта 95 s холодного) | ❌ **ПРИГОВОРЁН этому APU** (2026-12-15): statics 3.37 + веса 19.45 = 22.8 GiB > claimable-потолок 18.8 GiB — disk-тир необязателен и убивает decode (~35 ssd_reads/токен, file stager paced с NVMe); pool 16384 → STARTUP OOM; качество контейнера ЦЕЛОЕ (coherence связен) — приговор только скорости/контекста; автор таргетит 32-GiB R9700 (272 tok/s); скрипт-артефакт `serve-qwen4-rad-iq4r.sh`; протокол — RUN §7 |
| Swift-Qwen4-35B-A3B MX3.2-DFlash2 (36.85 GB) | 2.9.0 | 33.12/33.60/36.66/38.07 (медиана ~35.1; чемпион в тот же день 32.41/36.01 — parity) | **28.29/29.22 @112k** vs чемпион 30.54/34.29 — **−11…−15%**, распределения не пересекаются | ❌ **НЕ ЧЕМПИОН** (2026-12-15, RUN §8): disk 0 B (веса 17.76 GiB влезли: VRAM 3.93 + pool 12.52), связность 3/3, но глубина −11…−15%; заявленные −54% thinking-токенов на toy-промптах не подтвердились (haiku 705 vs 900, факториал 63 vs 46, небо 117 vs 114); контейнер оставлен на диске до решения владельца; скрипт-артефакт `serve-swift-rad.sh` |

**Вывод (пересмотрен 2026-12-09)**: прежний вердикт «Qwen4 отсеян арифметикой» — ОШИБКА:
сравнивались все 36-39 GiB контейнера с 24-GiB ledger, но PLE/engram-таблица (19.07 GiB)
уходит на диск через `ngram-placement: disk` (mmap host-gather, пул не charged) — резидентны
только experts+trunk 16.94 GiB < claimable ~19.4. Qwen4-Radiance получился **королём глубины**
(29.5@125k, −10% — против Tiel 22.7/−44% и llama.cpp 12.3/−56%) и обгоняет llama.cpp Qwen4
IQ2_XXS на пустом (32.73 vs 27.8) при более качественном кванте. По empty-tg чемпионы
остаются впереди (Tiel 40.2 / KAT 39.23). Ornith/inkling/w4w5-вердикты без изменений.
**Вечерний sweep (2026-12-09):** дефолт Qwen4-Radiance поднят до контекста **262144**
(pool 12288 + batch 2048 + **checkpoint-slots 0**; tg 31.2/33.4 ≈ baseline 32.73, pp 707,
disk-спилл 0 B). Потолок экстремальной глубины: @224k prefill на полной скорости, но decode
дегенеративен (tg 16.5, draft 0%) — это стена модели/кванта (QSA), не конфиг. **Warm prefix-hit
ненадёжен** (3 хита из 4 → тихий деген-вывод, даже под tip-only и от чистого источника;
матрица/репро — RUN §5b) → slots 0: все хиты = полный prefill, гарантия связности ценой
отсутствия warm-ускорения.
**Обновление 2.8.0 (2026-12-10):** pull 2.7.0+2.8.0, пересборка (174/174 fast-тестов), тот же
конфиг + `max-tokens-cap: 32768` (защита слота от runaway-запросов). tg empty 37.29/33.70,
tg@112k 33.14 (== чемпион 33.06), pp-зонд 662 (шум протокола), связность 3/3 промптов OK,
OpenCode end-to-end связный (29 tok/s, tools=12). Детали — RUN §6.
**Обновление 2.9.0 (2026-12-15):** pull acd9098, пересборка (180/180 fast-тестов, бин 335.6 MB);
апстрим сам реализовал file-tier staging reserve в host-pool (локальный патч mover.cpp замещён,
копия — `mover-filetier-2.8.0-local.patch`). Чемпион-конфиг не менялся: tiers идентичны 2.8.0
(VRAM 3.44 + pool 12.26 + disk 0), tg empty **33.55**, ssd_reads 0, кап на месте. В тот же день
испытан и приговорён IQ4R-V4-DFlash2 (см. строку таблицы выше и RUN §7): на 24-GiB-GTT APU
не влезает в ledger при любом контексте. OpenCode `rad/qwen4` = чемпион, без изменений.

## 128k-контекст (2026-12-06; ВЕЧЕРОМ ПЕРЕСМОТРЕНО — см. ниже)

**⚠️ Коррекция протокола**: старые цифры tg (34.22 / 33.64 / 20.33 из `llama-bench -p 131072 -n 128`
и `superroc bench -p 131072 -n 128`) — **артефакт**: bench меряет tg128 отдельной последовательностью,
НЕ на preenchенной pp-глубине. Доказательства: (1) в старой таблице tg@128k ≈ tg empty (34.22 vs 34.07);
(2) репро superroc bench 2026-12-06: pp131072=203.32 (реально), tg128=36.78 ≈ короткое (39.2), тогда как
тот же движок в сервере на честной глубине 122.5k даёт 12.7. Колонка pp была реальной, tg — нет.

**Честная глубина (серверный протокол, OpenAI API, реальный fill):**

| Модель (движок) | tg пусто | tg @30k | tg @60k | tg @97k | tg @122-125k | pp @128k |
|---|---|---|---|---|---|---|
| **Tiel MTP IQ3_XXS** (r438-Vk, q8 KV) | 43.8 | 37.1 | 30.1 | — | **22.7** | 165.8 |
| Tiel plain (r438-Vk, q8 KV) | ~34.7 | — | — | — | 16.8 | — |
| KAT MTP d=4 (Super Roc) | 39.2 | — | — | 15.9 | **12.7** | 241.3 |
| KAT plain (Super Roc) | — | — | — | — | 14.6 | — |
| Qwen4 MTP (r438-ROCm, q8 KV) | 22.9 | — | — | — | **12.3** | 276.8 |

- У Tiel draft-acceptance НЕ падает с глубиной (0.85 @124k против 0.81 пусто) — деградирует сам decode.
- **KV-гипотеза опровергнута**: f16 KV у Tiel @125k НЕ быстрее q8_0 (MTP 21.5 vs 22.7; plain 16.3 vs 16.8).
  Деградация — внимание/decode на gfx1152, не квантизация KV. q8_0 оставляем в конфигах.
- На глубине KAT plain (14.6) БЫСТРЕЕ MTP (12.7); у Tiel MTP (22.7) всё ещё быстрее plain (16.8).
- PLE у Qwen4 на глубине бьёт сильнее прежней оценки (−46% от 22.9).
- Серверные конфиги 128k (-c 131072, --parallel 1) работают и помещаются в память: KAT RSS 18.6 GB
  (host free падает до ~3.5 GB — впритык), Tiel/Qwen4 живут в GTT.
- **Итог: чемпион глубины — Tiel MTP (22.7 @125k), но деградация с глубиной реальна у всех;
  в OpenCode-сессиях заметна уже после ~60k контекста (30.1).**

## Выводы

1. **Цель 50 tok/s недостижима** на этом железе с адекватным квантом 35B-A3B: потолок ≈ 40 t/s
   (Tiel+MTP+Vulkan). Теория при ~120 GB/s shared ≈ 80-100 t/s, реальность ~40 из-за inefficiency
   iGPU и GTT. Для 50+ нужно ≥256 GB/s (Strix Halo: те же KAT 84-107 t/s).
2. **Повседневно**: Tiel MTP IQ3_XXS (RUN-TielMTP-Vulkan-CHAMPION.sh) — 40.2 t/s; на глубоком контексте
   деградирует плавно (37.1@30k → 30.1@60k → 22.7@125k), остаётся чемпионом глубины.
3. **Максимум интеллекта**: KAT-Coder Super Roc (SWE 69.4) при 39.2 t/s; Tiel ROCm (pp 438) для длинных промптов.
4. **Qwen4** (единственная с vision/1M ctx/multimodal): IQ2_XXS 27.8 t/s — компромисс; качество поднять через
   Strata Balanced (96.8%) ценой скорости, или IQ3_XXS при 32+ GB RAM.
5. **Точность/GB**: GSQ-RCO IQ3_S (99.4%) — методология ISTA-DASLab лучшая из проверенных квантов.
6. **NPU (XDNA2)**: рабочий, но медленный путь (~17.5 t/s end-to-end) — резерв, не основа.
7. **Мультиимальность есть только у Qwen4** (текст+картинки+видео) и Qwen3.6-35B-A3B NPU2 (vision_weight) —
   если нужно «посмотреть на скриншот», другие модели не подойдут.

## RUN-файлы (готовые команды)
- `RUN-TielMTP-Vulkan-CHAMPION.sh` — чемпион
- `RUN-SuperRoc-gfx1152.sh` — KAT-Coder + Tiel ROCmFP4
- `RUN-MTP-r438-ROCm.sh` / `RUN-Qwen4-UD-IQ2_XXS-ROCm.sh` — ROCm-путь
- `RUN-Strata-Qwen4-gfx1152.sh` — Strata q4-lite
- `RUN-ROCmFPX-Tiel-gfx1152.sh` — ROCmFPX
- `RUN-Radiance-gfx1152.sh` — Radiance 2.6.0 + форк strix (баг-репорт, патчи, замеры)
