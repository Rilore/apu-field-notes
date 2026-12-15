#!/bin/bash
# RUN-Radiance-gfx1152.sh —Radiance 2.6.0 (оригинал, codeberg.org/StillDeadcode/radiance, commit 9daa52a)
# на Radeon 860M (gfx1152, Krackan Point, RDNA3.5 APU). 2026-12-07.
# Сборка: ./build.sh (ROCm 7.17 / hipcc clang-24, CMake 4.5.1, ninja -j16).
#   Авто-детект цели: -DR3D_BUILD_TARGET="gfx1152" (libr3d ^gfx11), libhalo ^gfx115 (покрывает gfx1152!).
#   БЕЗ AppImage — только сборка из исходников.
# Плагины: build/radiance_home/{kernels,architectures}; export RADIANCE_HOME=...
#
# Протокол замеров (как у чемпионов OpenCode):
#   - сервер OpenAI chat-completions, порт 8081, контекст 131072, kv-cache-dtype i8 (аналог q8_0)
#   - empty-tg: стриминг, 128 токенов, tg = 128/(t_last - t_first)
#   - depth: fill ~125k синтетикой, затем 128 токенов на глубине
#   - один bench за раз; evict-model-cache.py перед каждым стартом
#
# ==== 1. Smoke: minicpm5-2b-iq8r (3 GB) ====
# fp8-вариант контейнера отвергнут 2.6.0 (block fp8 в attn_qkv); iq8r докачан.
# iq8r: block-fp8 остался В ДРАФТЕРЕ → num-speculative-tokens: 0 лечит (подсказка в ошибке).
# РЕЗУЛЬТАТ: загрузка 1.0 s, 5.37 GiB/карту, 38.6 tok/s (256 gen) — движок end-to-end OK.
#
# ==== 1b. Орниф: память APU (24 GiB GTT = единый ledger с RAM) ====
# Эксперты ornith 15.91 GiB; claimable-карты 10.60 GiB (после arena 1.30, step staging, queues,
# «left to the host» 3.83). host_pool и VRAM делят один 24-GiB бюджет: +4 GiB pool = -4 GiB
# VRAM-экспертов (проверено: 6.24+7.91 → 2.24+3.91). Без disk-tier эксперты не влезают
# (14.24 GiB < 15.91) → OOM. С disk-tier — БАГ 2.6.0: mover.cpp extra-pool (строка ~245)
# жадно ест весь surplus host pool СВОБОДными slot'ами ДО резерва file-tier staging (строка ~350)
# → «E mover: no pinned memory for the file tier's 4 staging slots of 1.55 MiB» при любом
# host-pool-mib (проверено 4096/8192/12288). ПЛАН НЕ ВЁРСТ: planner.cpp:1279 сам резервирует
# file_stage_reserve из host_budget, но mover меряет pool, а не план.
# ФИКС (локальный патч core/place/mover.cpp, +17 строк): в расчёте spare_host вычитать
# file_stage_reserve(widest_ssd, routed) — место под staging/окна/zero остаётся extra-pool'у.
# Рабочий конфиг /tmp/opencode/rad-ornith-tiered.yaml: max-num-seqs 1 (протокол последовательный,
# как --parallel 1 у чемпионов; KV 1.51 GiB вместо 6.02), kv i8, host-pool-mib 12288,
# weights-disk-tier true (2.65 GiB холодных экспертов стримятся с NVMe), kernels libhalo:libr3d.
#
# ==== 2. Ornith-1.5-35B-A3B w4a8 (19.75 GB, MTP-drafter) — класс Tiel/KAT ====
bash $HOME/Проекты/qwen4-notes/serve-radiance.sh ornith 8081 auto
# РЕЗУЛЬТАТ (сервер 384 gen, essay-prompt, empty ctx):
#   MTP auto + libhalo:  24.9 tok/s (ttft 0.47s)
#   MTP auto + libr3d-приоритет: 25.4 tok/s (+2%, шум — ядра не узкое место)
#   spec off (num-speculative-tokens 0): 20.0 tok/s → MTP +24%
#   125k-prefill: НЕВОЗМОЖЕН с disk-tier — 2.65 GiB холодных экспертов стримятся с NVMe
#   на каждом чатурне (162 GB read за 11 мин без прогресса). Разблокировка = ttm.pages_limit
#   +2-3 GiB (root, boot param) — пользователь выбрал ПРОПУСТИТЬ ornith-125k.
#
# ==== 3. Inkling-2-Mini IQR-V4 (14.43 GB, DFlash2 depth 7) — сравнение с Vulkan IQ3_S 21.38 ====
# РЕЗУЛЬТАТ (загрузился БЕЗ disk-tier: VRAM 6.07 + pool 7.98, 0 B on disk, 32.5 s):
#   empty: 17.8 tok/s (сервер 384 gen) — медленнее Vulkan IQ3_S (21.38)
#   depth 121k (rad-bench 122k, CPT=3.0): tg=4.36, ttft=15.0s (прогрет prefix-cache;
#     первый прогон 870s — холодный prefill 121k ≈ 7 мин). Деврада -76% (17.8→4.36),
#     куда хуже Tiel (-44%). Drafter: DFlash2 (7 токенов одним блочным проходом), не MTP.
#
# ==== 4. w4w5 (jsaigou Qwen3.6-35B-A3B W4W5-RTN, 21 GB) — форк radiance-strix 1.17 ====
# 2.6.0 отвергает (block-FP8 trunk «Convert the checkpoint again with an int8 recipe»).
# Форк собран из исходников под gfx1152 (targets gfx1152, RC=0). Два локальных патча:
#   (а) libhalo/CMakeLists.txt: rad_plugin_gpu_targets "^gfx1151$" → "^gfx115[12]$"
#       (gfx1152 = Krackan, та же RDNA3.5 ISA, wave32+WMMA — безопасно);
#   (б) libhalo/halo_rows.cpp rad_plugin_open(): gfx_target_version 110501 || 110502.
# Ядра: libr3d форка НЕ годен (had_quant_act_fp8 только K==128 single-group gfx1102-формы;
#   модель требует n=2048/512) → нужен libhalo. Комбинация libhalo:libr3d даёт конфликт схем
#   (sample_logprobs/mla_attn) → loader отклоняет плагин. Рабочая загрузка: --kernels libhalo:spechub.
# БЛОКИРОВКА (структурная): experts 17.06 GiB требуют полной резидентности VRAM+pool —
#   file-tier не читает relayout-юнисы in-place («stored form is not the container's»).
#   Ограничение не зависит от host-pool-mib (обе стороны −1 при +pool):
#   experts_VRAM + pool_room = 24(GTT) − OH(4.58, вкл. host_reserve=PHYS/8=3.83) − statics(2.85)
#                             − KV − emb(0.97) ≈ 15.6 GiB при KV→0  <  17.06 GiB.
#   => w4w5 НЕ ЗАПУСТИТЬСЯ на 24-GiB ledger ни при каком контексте.
#   Варианты: ttm.pages_limit ≥26 GiB (root) + ctx ≤32k — впритык (4.95 ≤ 5.12);
#   или патч host_reserve PHYS/8→PHYS/24 + ctx 32k.
# РЕШЕНИЕ (2026-12-07, пользователь): ЗАКРЫТЬ как заблокированную. Radiance-итог подведён
#   в FINAL-TABLE.md (раздел «Radiance 2.6.0 / форк radiance-strix»). Тема Radiance закрыта.
#
# Сравнение с чемпионами (CLI tg пусто, qwen4-notes/rebench-20261206):
#   Tiel MTP IQ3_XXS r438-Vk n=1: 40.2 | KAT MTPq8 SuperRoc d=4: 39.23 | Inkling IQ3_S Vk: 21.38
# Честная глубина (сервер, 125k): Tiel MTP 22.7 | KAT 15.9@97k | Qwen4 12.3@124.5k
#
# ==== 5. QWEN4-35B-A3B IQ3R-V4-DFlash2 (36.10 GB) — ПЕРЕСМОТР вывода «отсеян арифметикой» ====
# 2026-12-09. Fresh-разбор ПОДТВЕРДИЛ: арифметика меняется — PLE-таблица (19.07 GiB,
# rtn fp8_e4m3, file-direct) уходит на ДИСК через `ngram-placement: disk`: host-gather
# (libavx avx_ngram.cpp) читает строки из mmap .rad-контейнера, пул памятью НЕ charged
# (planner.cpp pin_mapped: «never copied into a pool»). Резидентны только experts+trunk
# 16.94 GiB → влезают в claimable ~19.4 GiB. Контейнер: davetha/Qwen4-35B-A3B-Radiance-IQ3R-V4-DFlash2
# (GPTQ 3-bit trellis experts + DFlash2-драйвер, block-trained @8).
# Скрипт: qwen4-notes/serve-qwen4-rad.sh. КЛЮЧЕВЫЕ НЮАНСЫ:
#   - num-speculative-tokens: 2 (doc QWEN4-35B.md, MTP-голова) НЕ РАБОТАЕТ с DFlash2-контейнером:
#     «query block must be power of two; checkpoint trained at 8» → spec=7 (block 8), draft-window adaptive.
#   - RADIANCE_HC_WRITE_READ=0 — hc_write_read существует только в libr4d (RDNA4); libhalo
#     покрывает расщеплённые hc_enter/hc_write/hc_read/hc_project. Без этой переменной declare=unsupported.
#   - kernels libhalo:libr3d:libavx:libref; libavx даёт host-gather PLE (2245 host-опов).
# СТАРТ-ОТЧЁТ (ledger): weights by tier: VRAM 7.20 + host pool 8.50 + disk 0 B + MAPPED 19.07 GiB;
#   disk-tier НЕ понадобился (все 16.94 GiB весов резидентны); KV i8 1.49 GiB на 131120 токенов
#   (весь 128k влезает); checkpoints 32×65 MiB pinned host; load 17.01 GiB за 44.4 s.
# РЕЗУЛЬТАТ (сервер 384 gen, essay-prompt, empty ctx, ServerTimings — radiance 2.6.0 отдаёт их
#   в non-streaming ответе; клиентский стрим- tg занижен bund'лингом reasoning):
#   empty tg: 32.73 tok/s (draft 213/560 = 38% acceptance) — БЫСТРЕЕ llama.cpp IQ2_XXS (27.8)
#     при КВАНТЕ ВЫШЕ (IQ3R 3-bit trellis vs 2-bit UD); быстрее inkling-Radiance (17.8).
#   depth 125k ХОЛОДЫЙ (prompt 125351 tok): tg=29.57 tok/s, ttft=219.2s (~570 tok/s prefill),
#     draft 209/497 (42%). Первый холодный прогон @112k: 29.48 (41%) — согласуется.
#     Аномалия: ОДИН холодный прогон дал 74.2 (draft 92%, 358 драфтов) — дегенеративный
#     повторяющийся выход (non-determinism chained dispatches); повторный холодный прогон
#     того же промпта → 29.57 со связным эссе (контент сохранён: rad-q4rad-depth125cold2.content.txt).
#     ТЕПЛОЕ (prefix hit cache=110592 после предыдущего depth-прогона): ttft 29.7s, но
#     hit_holes_draft → пересчёт drafter-окна → acceptance 0%, tg 16.8 (патология; лечится
#     --checkpoint-draft-window, не тестировалось).
#     Деполно всего −10% (32.73→29.5). Для сравнения: llama.cpp Qwen4 12.3@124.5k (−56%),
#     Tiel MTP 22.7@125k (−44%), inkling-Radiance 4.36@121k (−76%). ЛУЧШАЯ глубина среди всех стеков.
#   pp: 726 tok/s (pp741, холодный GPU); контекст 131072 влезает целиком (KV i8 1.49 GiB).#
# ==== 5b. ОПТИМИЗАЦИЯ 2026-12-09 (вечер): контекст 131072 → 262144 БЕЗ потери скорости ====
# Протокол: /tmp/opencode/rad-exp.sh (свой сервер + evict + empty-bench r1/r2 + pp-зонд 741 tok),
# YAML-генератор /tmp/opencode/gen-rad-yamls2.py (дедуп ключей: последний побеждает).
# Механика ledger'а (единый 24 GiB GTT, OH ~4.58, claimable ~19.4):
#   statics(VRAM) + expert-slab(VRAM) + KV(VRAM) + activation-arena(VRAM) + host-pool(pinned,
#   charged 1:1) + kv-зеркала/checkpoints. KV i8 = 10.70 KiB/ток: 131072→1.49, 196608→2.15,
#   262144→2.81 GiB. ДISK-СПИЛЛ ЛЮБОГО РАЗМЕРА УБИВАЕТ DECODE (file stager: каждый шаг paced
#   с NVMe; 2.28 MiB/слой буфер): 2.51 GiB → hang (futex 80s+), 1.20 GiB → hang, 784 MiB →
#   tg 11.29 (ttft 25s на 51-токен промпте!). 84 MiB (случайный ctx262s) → терпимо (~2 MiB/
#   слой влезает в stager-буфер). ВЫВОД: disk must be 0 B.
# SWEEP (empty tg srv r1/r2, pp-зонд 741 tok):
#   baseline 131k pool8 batch8192:      32.73 / —        pp 726   depth125k 29.57 ( champion §5)
#   +checkpoint-draft-window (cdw):     30.69/32.68      —        НЕЙТРАЛЬНО; ПРИНЯТ (лечит
#       warm-патологию: prefix-hit обнулял drafter-окно → acceptance 0%, tg 16.8)
#   checkpoint-interval 8192+batch16k:  2.21/13.21      pp 23.4  КАТАСТРОФА — отклонено
#   pool 12288 @131k:                   31.11/33.19     pp 700.7 НЕЙТРАЛЬНО (шум)
#   draft-depth0 on:                    29.40/32.55     pp 699.8 НЕЙТРАЛЬНО — отклонено
#   RADIANCE_HC_QUANT_E4M3=1:           30.76/31.60     pp 696.5 NO-OP (контейнер уже e4m3,
#       вывод бит-в-бит) — отклонено
#   num-speculative-tokens 15:          31.63/29.55     pp 701.4 НЕЙТРАЛЬНО/хуже (DFlash2
#       обучен на block-8) — отклонено
#   262k + kv-resident 32768 (pool 8):  24.68/28.82     pp 537.9 стриминг −12%/−23%, spill
#       84 MiB — РАБОТАЕТ но superseded (пункт ниже)
#   262k plain pool 8:                  HANG (spill 2.51 GiB → futex 80s+) — отклонено
#   192k plain pool 8:                  HANG (spill 1.20 GiB) — отклонено
#   патч host_reserve PHYS/8→PHYS/24:   HOST OOM (ядро убило radiance, anon-rss 14.3 GiB +
#       браузер) — ОТКАЧЕНО. Урок: на 30.6 GiB RAM pinned-бюджет ~13 GiB, запас не трогать.
#   262k pool 12 (batch 8192):          KV режется до 52284 токенов (arena 3.40 GiB съедает
#       ledger; W: "holds 52284 tokens but the context limit is 262144") — отклонено
#   262k pool 12 slots 0:               те же 52284 — checkpoint-slots НЕ ограничитель KV
#   192k pool 10:                       KV полны 196656, но spill 784 MiB → tg 11.29 — отклонено
#   192k pool 12 (batch 8192):          disk 0, KV cap 102800 (нужно +923 MiB) — отклонено
#   192k pool 12 batch 4096:            disk 0, KV ПОЛНЫ 196672, arena 3.33→1.76 GiB,
#                                       tg 31.16/33.19, pp 719.8 ✓
# ★ 262k pool 12288 batch 2048 (ctx262b2): disk 0 B (VRAM 3.44 statics + pool 12.26),
#       arena 1.11 GiB, KV 2.81 GiB = 262216 токенов (1.0 sessions @262144),
#       tg 31.17/33.36 (шум baseline 32.73), pp 707.3 (чанки и так ≤2048 по checkpoint-
#       interval — batch 2048 НЕ трогает prefill). КОНТЕКСТ ×2 БЕСПЛАТНО.
#   depth-250k (факт. prompt 223801 tok при CPT 3.0): prefill 528 tok/s ПОЛНАЯ скорость
#       (ttft 424s — ledger/arena/batch глубоко-чанкят нормально), НО decode: tg 16.53,
#       draft 0/451 (0%), выход дегенеративный с 1-го токена («不问emesemesFER...» петля).
#       Стена экстремальной глубины — модель/квант (гипотеза: QSA top-512 блоков теряют
#       дальнобойный выбор), НЕ конфиг: на 125k та же архитектура давала 29.57 связно.
#   depth-140k (prompt 125351 = apples-to-apples с baseline 29.57): ПЕРВЫЙ прогон cache 81920
#       (частичный хит, sparse-зона geometric-backoff) → tg 17.5, draft 0%, ВЫВОД ДЕГЕНЕРАТ
#       («emesemesFER» петля с 1-го токена). ttft 82.7s.
# ДИАГНОСТИКА CACHE-ЛИНИИ (вечер, серверный лог):
#   1) cdw ДЕЙСТВИТЕЛЬНО лечит baseline warm-патологию: тот же хит 110592 (tip), что раньше
#      давал acceptance 0%/tg 16.8, теперь: cache 110592, ttft 2.8s, tg 31.0, draft 42%, СВЯЗНО.
#   2) Частичный хит на глубокой sparse-границе (81920 = 40-й чекпоинт сессии 112k, 32 слота
#      всего, retention geometric-backoff вытесняет середину) → ВОССТАНОВЛЕНИЕ КОНТЕКСТА
#      ПОВРЕЖДЕНО → деген-декод (target-состояние, не только drafter: drafters не портят target).
#   3) ЗАРАЖЕНИЕ ЛИНИИ: tip-чекпоинт сессии-жертвы (124928) заморозил порчу; ре-ран 140k с
#      cache 124928 (99.7% хит) → снова деген (tg 16.8, draft 0%). Одна плохая граница отравляет
#      все последующие хиты от этой сессии.
#   4) Холодный 224k (cache 0) → деген НЕЗAVISИМО от cache — стена глубины модели (см. выше).
#   5) kv tiers уже off (no --prefix-cache-mib) — переиспользование идёт из VRAM + pinned slots.
# ФИКС-КАНДИДАТ: checkpoint-policy tip-only + checkpoint-slots 4 (280 MiB pinned, −1.9 GiB RAM):
#   хит возможен только на tip (проверено чисто) ИЛИ полный re-prefill (всегда чисто); sparse-
#   граница исключена. Верификация (ctx262to): cold-140k → warm-140k (tip-hit) → 125k (< tip →
#   полный re-prefill) — см. результаты ниже.
# РЕЗУЛЬТАТЫ tip-only (ctx262to): cold-140k (cache 0): tg 27.81, draft 33%, СВЯЗНО ✓;
#   warm-140k (cache 124928, extend 423): tg 16.45, draft 0%, ДЕГЕН ❌ — от ЧИСТОГО источника!
#   s125k (prompt 111926 < tip → cache 0, полный re-prefill): tg 29.92, draft 44%, СВЯЗНО ✓ —
#   safe-fallback работает. ИТОГ: tip-only НЕ лечит — порча привязана к ГЛУБОКОМУ tip (124928),
#   а не к политике; чистый хит один: 110592 (tip сессии 111926, geometric-сервер).
# КОД (core/mem/prefix.cpp, core/sched/geometry.cpp): GeometricBackoff держит tip + «лесенку»
#   marks на степенях двойки (81920 = 5×16384 — хит первого 140k landed ровно на mark);
#   KeepTipOnly держит tip + (floor_>0) последний checkpoint не выше tip−floor. У нашей модели
#   has_linear (GDN) → window_ckpt=false, checkpoint'ы = linear-state каждые 2048.
# ГИПОТЕЗА МЕХАНИЗМА: slot хранит состояние на конце генерации (prompt+gen), а хит релэйблится
#   на interval-границу (124928 vs 125735 — сдвиг ~800 токенов) → GDN-state не по позиции →
#   деген. Точная локализация — материал для upstream-bug-report (воспроизведение ниже).
# ВОСПРОИЗВОДЕНИЕ БАГА (radiance 2.6.0, qwen4exp, ctx262to/tip-only или geometric):
#   1) холодный запрос 125351 tok (связный вывод) → сессия кэшируется, tip 124928;
#   2) ТОТ ЖЕ запрос повторно → cache 124928, ttft ~1s → вывод дегенеративный, draft 0%;
#   3) контроль: хит 110592 (сессия 111926) — ЧИСТО (tg 31.0, draft 42%); полный re-prefill — ЧИСТО.
# ФИНАЛЬНАЯ ПАРА (отсекает «глубину tip» от «длины extend»):
#   A) warm 111926 под tip-only: cache 0 (движок сам отказался от хита — tip сессии лежит между
#      границами) → полный re-prefill, tg 32.41, draft 35%, СВЯЗНО ✓;
#   B) warm 125351 → cache 110592 (ТА ЖЕ когда-то чистая граница!) + extend 14759 →
#      tg 17.72, draft 0/384, ДЕГЕН ❌. => Триггер = ВОССТАНОВЛЕНИЕ+ПРОДОЛЖЕНИЕ (extend),
#      а не глубина границы: 110592+1334 чисто, 110592+14759 — порча. Матрица хитов:
#        110592+1334 ✅ | 110592+14759 ❌ | 81920+43431 ❌ | 124928+423 ❌ (×2, чистый источник)
#      Чистых хитов 1 из 4 — режим НЕпригоден для продакшена (тихий деген = худший отказ).
# ★ ШИП-РЕШЕНИЕ: checkpoint-slots 0 (ctx262s0b) — единственный режим с гарантией: движок сам
#   «every prefix hit on this model prefills from the start» → хитов нет → порча невозможна.
#   cdw убран (без слотов не на чем ехать). RAM: pinned-checkpoints 0 (−2.2 GiB к baseline),
#   available ~5 GiB. serve-qwen4-rad.sh обновлён (slots 0; tip-only/geometric — в чёрный список).
# ВЕРИФИКАЦИЯ ctx262s0b (свежий сервер, evict перед стартом):
#   empty r1: tg 31.20/31.21 (draft 31%) | r2: 33.24/33.26 (draft 38%) — уровень ctx262b2
#     (31.17/33.36) и baseline (32.73): slots 0 НЕ стоит скорости.
#   cold-112k (prompt 111926, cache 0): tg 33.06/33.09, draft 46%, выход СВЯЗНЫЙ, ttft 196.65s
#     (~570 tok/s prefill); сервер закрыл на 355 ток. (finish=length убрал хвост — reason 355).
#   pp-зонд (741 tok): 717.1 tok/s — уровень ctx262b2 (707) и baseline (726).
#   sanity после dry-run serve-скрипта: tg 32.34, связно. YAML serve-скрипта == radyaml-ctx262s0b.
# ВЫВОД: 262144 — разумный потолок этого стека (связанный декодинг надёжно до ~125-140k, за
#   ~200k деген-стена модели; pool выше не поднимать — RAM available ~3 GiB под нагрузкой).
#   depth-125k на ctx262b2 (prompt 111926 tok — CPT 3.0; baseline-протокол давал 125351):
#       tg 37.39, draft 258/614 (42%), выход СВЯЗНЫЙ (эссе), ttft 199.8s (560 tok/s).
#       ≥ baseline 29.57@125k (там же draft 42% — разница в протоколе длины/шуме хоста).
#       Точное apples-to-apples: depth 140000 → ~125.3k tok — см. ниже.
# ФИНАЛЬНЫЙ КОНФИГ = serve-qwen4-rad.sh (обновлён): max-model-len 262144 (4-й аргумент $CTX),
#   host-pool-mib 12288, max-num-batched-tokens 2048, checkpoint-slots 0 (cdw убран), остальное §5.
# ПРОЧЕЕ: kv-cache-dtype i4r/i6r — qwen4exp НЕ сервирует (rotated-кэши только glm5next) — тупик;
#   expert-profile/expert-pin-top — нужен radiance-expert-stats JSON (нет) — пропущено;
#   prefill-interleave/mixed-step-target-ms — irrelevant при max-num-seqs 1.
# РАМКА (host, slots 0): pool 12.26 + ckpt 0 + reserve PHYS/8 3.83 + OS ≈ 19 GiB / 30.6 — ок,
#   available ~5 GiB (vs ~3 при slots 32); браузер держать скромным.
#
# ============================================================================
# §6. radiance 2.8.0 (2026-12-10): pull + rebuild + верификация чемпиона
# ============================================================================
# ПУЛ: 9daa52a (2.6.0) → d6be929 (2.7.0) → ac71a05 (2.8.0); 1124 файла, переписаны
#   libhalo/libavx/qwen4exp_fp8, server/adapters/*, документы. Сборка: ./build.sh
#   (cmake+Ninja, HIP gfx1152), 174/174 fast-теста PASSED, бин 328 MB, RAD_VERSION 2.8.0.
# КОНФИГ БЕЗ ИЗМЕНЕНИЙ (serve-qwen4-rad.sh): все наши ключи живы в 2.8.0
#   (ngram-placement, checkpoint-slots, max-tokens-cap, host-pool-mib, kv-cache-dtype i8,
#    num-speculative-tokens 7, draft-window adaptive, placement expert_tiered, slots 0).
#   ДОБАВЛЕНО: max-tokens-cap: 32768 (per-model ключ YAML) — защита слота от runaway-запросов
#   (OpenCode title-путь слал max_tokens=context-prompt=261670 → деген-петля навсегда держала
#   единственный слот max-num-seqs 1). Startup-лог: «max_tokens capped at 32768» ✓.
# ЗАМЕРЫ (2.8.0, тот же конфиг, evict перед стартом, load 39.1 s):
#   tg empty r1 37.29 / r2 33.70 tok/s (256 tok, промпт-эссе; протокол §6 ниже) —
#     уровень 2.6.0 (31.20/33.24), шум в пределах;
#   tg@112k 33.14 tok/s (ttft 206.62 s, prefill 545 tok/s на 112k) == чемпион 33.06;
#   pp-зонд 764 tok → 662.4 tok/s (чемпион 717.1 на 741 tok; разница в шум/протоколе);
#   ssd_reads 0, kv 262216 токенов, disk-спилла нет.
# СВЯЗНОСТЬ (rad-coherence.py, 3 промпта, finish=stop, repeat12=0.00): русское объяснение
#   (рэлеевское рассеяние, 87 слов), haiku (14 слов), Python-функция факториала (282 слова).
#   Дефолт-режим мыслит (reasoning-токены 51-475); reasoning_effort:none отключает thinking.
# OPENCODE END-TO-END: opencode run --model rad/qwen4 → chat tools=12 prompt=4920 →
#   finish=stop, gen=95, 29.0 tok/s, СВЯЗНЫЙ ответ; title-запросов в логе НЕТ
#   (~/.config/opencode/opencode.json: agents.title.disabled=true — V2-ключ, legacy
#   agent.title.disable deprecated). Слот больше не занимает фоновая генерация.
# ПРЕДУПРЕЖДЕНИЕ STARTUP (новое в 2.8.0, informational): «small-bar: card 0000:c1:00.0 —
#   host видит 512 MiB из 24 GiB VRAM; fix: Resizable BAR в firmware». На APU unified memory
#   это норма; замеры скорости не пострадали.
# ПОТЕРЯ/ВОЗВРАТ ИНСТРУМЕНТАРИЯ: /tmp/opencode очищен — rad-bench2.py и rad-exp.sh утрачены.
#   Восстановлено как qwen4-notes/rad-bench.py (режимы empty|depth|pp, JSON-отчёты bench-*.json)
#   и qwen4-notes/rad-coherence.py. ПРОТОКОЛ §6: empty = промпт-эссе + max_tokens 256
#   (иначе модель stopping'ится на 20-25 токенах и tg шумит); depth = тот же стрим на длинном
#   промпте (tg после первого токена); pp = 741-токен зонд, max_tokens 1.
#
# ============================================================================
# §7. IQ4R-V4 + DFlash2 (2026-12-15): radiance 2.9.0 + приговор контейнеру на этом APU
# ============================================================================
# ЗАДАЧА: скачать IQ4R-квант с MTP и DFlash2, завести в конфигурацию (serve-скрипт/YAML + OpenCode).
#
# КОНТЕЙНЕР: davetha/Qwen4-35B-A3B-Radiance-IQ4R-V4-DFlash2 (HF, 42 790 420 480 B = 39.85 GiB).
#   Состав: GPTQ-калиброванные 4-bit trellis-эксперты + 5-bit trellis trunk, rotated int8 остальное,
#   vision tower и MTP-голова сохранены; DFlash2-драфтер (RadixArk) смержен rad-convert --reuse
#   (его linears rotated int8, ~0.4 GiB). Формат RAD1 v2 — читается 2.8.0/2.9.0 без конвертации.
#   Автор таргетит 32-GiB R9700: DFlash2 adaptive = 272 tok/s (README), глубина строго 3 или 7.
#   Скачан hf download --local-dir (БЕЗ HF_XET_HIGH_PERFORMANCE); sha256 сверен с LFS-oid:
#   4c352ed3c09b60c9f5846059f29b21cf05da381ecc34822845ef3a1cf98924d1 ✓. Путь:
#   radiance-models/davetha/Qwen4-35B-A3B-Radiance-IQ4R-V4-DFlash2/qwen4-35b-a3b-iq4r-v4-df2.rad
#
#Radiance 2.9.0: pull ac71a05→acd9098 (290 файлов), ./build.sh — 180/180 fast-тестов PASSED,
#   бин 335.6 MB. Локальный патч mover.cpp (резерв file-tier staging в host pool, +17 строк 2.8.0)
#   ЗАМЕЩЁН апстримом: 2.9.0 сам charge'ит file_stage_reserve до fill host-pool (planner.cpp,
#   отказ если не влезает). Копия патча: qwen4-notes/mover-filetier-2.8.0-local.patch + git stash.
#
# АРИФМЕТИКА LEDGER'а (почему IQ4R — тупик НА ЭТОМ ЖЕЛЕЗЕ):
#   claimable ≈ 18.8 GiB (24 total − held/drift 0.18 − arena 1.11 − staging/queues 0.08
#   − left-to-host 3.83 [PHYS/8, фикс]). Host-pool charged 1:1 против того же ledger'а.
#   IQ4R: statics 3.37 + веса 19.45 (VRAM-experts + pool + disk) = 22.8 GiB > 18.8 — НЕ ВЛЕЗАЕТ
#   ДАЖЕ ПРИ KV=0. Disk-тир необязателен и убивает decode: file stager paced'ит шаги с NVMe
#   (та же болезнь, что KV-спилл §1b, но на стороне весов; ~35 ssd_reads на токен при деграде).
#   PLE-таблица та же 19.07 GiB (mmap с диска) — у чемпиона она НЕ была бутылочным горлышком
#   (ssd_reads 0 при tg 33), значит весь приговор — на expert file-tier.
#
# ЗАМЕРЫ (evict перед каждым стартом; протокол §6: empty = промпт-эссе + 256 tok):
#   1) pool 16384 @ ctx 262144: STARTUP OOM — claimable 2.82 GiB < statics 3.37 → KV 0% → отказ
#      (бюджет-отчёт печатает точную декомпозицию; «experts 0 B, kv cache 0 B»).
#   2) pool 12288 @ ctx 262144: старт 38.9 s; tiers: VRAM 3.80 + pool 12.60 + DISK 3.05 GiB.
#      tg empty r1 2.01 (ttft 95.3 s!, ssd_reads 21012) / r2 6.64 (ttft 11.2 s, ssd 25036).
#      bench-iq4r-e1/e2.json. Prefill тоже стонет: 300-токен промпт = 95 s холодного ttft.
#   3) pool 14336 @ ctx 131072 (due-diligence, KV 1.4 GiB): tiers VRAM 3.51 + pool 14.60 +
#      DISK 1.34 GiB; tg r1 4.87 (ssd 8384) / r2 14.03 (ssd 9764) — в 2.4x медленнее чемпиона.
#      bench-iq4r-131k-e1/e2.json. Контекст вдвое меньше И скорость вдвое-втроже меньше.
#   СВЯЗНОСТЬ (rad-coherence, max_tokens 256, effort none): контейнер КАЧЕСТВЕННО ЦЕЛ —
#   релеевское рассеяние связно (89 слов, finish=stop, repeat12 0.00); факториал связный
#   ( verbose, оборван лимитом); haiku — весь бюджет ушёл в reasoning (256/256). Приговор
#   только скорости; дегена нет.
#
# ВОЗВРАТ ЧЕМПИОНА + ВЕРИФИКАЦИЯ 2.9.0 (IQ3R-V4-DFlash2, тот же конфиг §6):
#   load → tiers VRAM 3.44 + pool 12.26 + disk 0 B + mapped 19.07 (идентично 2.8.0);
#   tg empty 33.55 (ttft 0.24 s, ssd_reads 0) — уровень 2.8.0 (33.70/37.29) в пределах шума;
#   «max_tokens capped at 32768» ✓, «radiance 2.9.0» ✓. Сервер на 8081 работает.
#
# ИНТЕГРАЦИЯ (что осталось в конфигурации):
#   - serve-qwen4-rad-iq4r.sh — скрипт СОХРАНЁН как артефакт (дефолт POOL=12288, аргументы
#     [port] [spec] [container] [ctx]); заголовок несёт вердикт. Для карты ≥32 GiB VRAM —
#     официальный таргет автора, на 24-GiB-GTT APU — не запускать.
#   - OpenCode: entry rad/qwen4-iq4r ДОБАВЛЕН и СНЯТ в тот же день — оба сервера сидят на одном
#     порту 8081 (одновременно не влезут в RAM), entry молча бил бы в IQ3R под nhãnом IQ4R =
#     тихая подмена модели. Провайдер rad остался с одним qwen4 (чемпион).
#   - чемпион-скрипт/YAML НЕ менялись; default-конфиг local/qwen4-radiance не тронут.
#
# ВЕРДИКТ: чемпион остаётся IQ3R-V4-DFlash2 (tg 33-37 @ ctx 262144, disk 0 B). IQ4R на этом APU
#   скоростно непригоден при ЛЮБОМ контексте (арифметика выше); качество кванта выше, но цена —
#   2.4-7x просадка tg и половина контекста. Варианты на будущее: карта ≥32 GiB VRAM, либо
#   IQ4R с выносом vision-tower в RAM + batch 1024 + ctx ≤32k (впритык, для агентов непригодно).
#
# ============================================================================
# §7b. A/B глубины DFlash2 на чемпион-контейнере (2026-12-15): spec 3 vs 7 vs 0
# ============================================================================
# ВОПРОС: есть ли MTP-вариант IQ3R быстрее DFlash2? ОТВЕТ: MTP-головы в чемпион-контейнере
#   НЕТ (распарсен каталог .rad: mtp.*.weight = 0, dflash.* = 77 строк; только config-ключи
#   text_config.mtp.*). Отдельного IQ3R-V4-MTP репо на HF нет (у davetha лишь IQ3R-V4-DFlash2
#   и Uncensored-вариант); docs/QWEN4-35B.md: community-билд с MTP-головой — IQ4R-V4 (spec 2 =
#   215 tok/s на R9700) — но это тот же ledger-дедлок (§7). Единственный свободный рычаг —
#   ГЛУБИНА DFlash2 (legally depth ∈ {3,7}; block-trained @8 → block 8 = spec 7).
# ПРОТОКОЛ: evict + рестарт на каждый spec; empty = §6 (эссе+256); depth = промпт ~112k +
#   стрим 256; A/B вперемешку по времени суток, один bench за раз; depth-проги верифицированы
#   по логу: finish/cache/gen (cache 0 = полный prefill, warm-hit'ов нет; slots 0 держит слово).
# РЕЗУЛЬТАТЫ (tg tok/s, 2.9.0, тот же хост/сборка/конфиг кроме spec):
#   spec 0:  empty 24.86/25.52 (x̄ 25.2) — базовая линия, draft_accept 0;
#   spec 3:  empty 37.45/38.65/38.66/38.68 (x̄ 38.4, σ~0.5); depth@112k 34.10/34.12 (x̄ 34.1);
#            draft_accept 0.508-0.521 (позиции 73/62/74% и 77/66/55%);
#   spec 7:  empty 38.11/39.02 (x̄ 38.6); depth@112k 32.75/34.72 (x̄ 33.7, σ~1.4);
#            draft_accept 0.389.
#   Аномалия раненого дня: spec-7 sanity 33.55 СРАЗУ после IQ4R-экспериментов (40 GiB disk
#   churn выел page-cache mmap'нутого PLE) — одиночный прогон в деградированном состоянии хоста;
#   свежие A/B-проги (38.1-39.0) его опровергли. Урок: одиночный tg-прогон после смены контейнера —
#   не показатель; минимальная выборка 2-4 прогона + interleaving.
# ВЕРДИКТ: spec 3 ≈ spec 7 — СтАТИСТИЧЕСКИ НЕРАЗЛИЧИМЫ (empty Δ+0.5% в пользу 7, depth Δ+1%
#   в пользу 3, обе стороны в пределах шума). Механика: короткая глубина — выше acceptance
#   (0.52 vs 0.39) но больше проходов на токен; длинная — ниже acceptance, но один block-pass
#   на 8 строк амортизирует фикс-издержки шага. На APU (8 CU, ~120 GB/s) эффекты точно компенсируются.
#   РЕШЕНИЕ: чемпион остаётся spec 7 — конфиг «в том виде, в котором замерялся» (§5b/§6 все
#   бейслайны 31.2-37.4 сняты на spec 7; block-8 trained). serve-qwen4-rad.sh НЕ менялся
#   (дефолт SPEC=7). Глубина 1 (block 2) не тестировалась: README автора — «depth must be 3
#   or 7», выигрыша от ещё более короткого draft на этом APU ждать не от чего (кривая плоская).
#   bench-отчёты: bench-spec0-e1/e2, bench-spec3-e1..e4, bench-spec3-depth/depth2,
#   bench-spec7ab-e1/e2, bench-spec7ab-depth, bench-spec7-depth2.
#
# ============================================================================
# §7c. rkcth IQ3R-V4 (нативный MTP + BF16 hc) как альтернатива чемпиону — ПРИГОВОРЁН (2026-12-15)
# ============================================================================
# ЗАДАЧА: протестировать rkcth/Qwen4-35B-A3B-Radiance-IQ3R-v4 (36.66 GiB, sha256 -c ✓ d80b6f45…49)
#   — чистый IQ3R-V4 с НАТИВНОЙ MTP-головой (u2), hc_down/hc_up + ple_key/value в BF16 (у чемпиона
#   hc — fp8_e4m3!), PLE-скаляр 5.127e-3 (чемпион 8.728e-3). KLD автора против BF16-референса
#   (включая BF16 PLE-таблицу, 64761 поз.): mean KL 0.0492 / top-1 92.4% / PPL +1.03%.
# ПРЕДЫСТОРИЯ (поиск BF16-энграммы, вопрос пользователя): готового BF16PLE на живой базе НЕТ —
#   все BF16ngram-репо в мёртвых классах (djeddyau IQ4R/IQ5R 78.7/82.4 GiB; davetha Swift-Uncensored-
#   IQ6R-BF16PLE; NeuralNotwerk Uncensored-IQ4R-BF16ngram). Самоделка несоразмерна: 70 GB чекпоинт +
#   Grams автора недоступны (calib=/work/iq4r/calib3) + trellis-конвертация часы-сутки + новые байты
#   экспертов = новая модель. Данные против: PPL +1.03% у IQ3R с fp8 PLE — дельта от 3-bit экспертов,
#   не от таблицы; авторы держат в BF16 только мелкие чувствительные части.
# СКРИПТ: serve-qwen4-rad-rkcth.sh — MTP spec 2 + draft-suffix on + draft-suffix-max 6 (рекомендация
#   автора; ключи живы в 2.9.0: config.cpp:1292), остальной конфиг чемпиона (slots 0, ngram disk,
#   batch 2048, kv i8, expert_tiered, кап 32768). draft-window не задан (adaptive = механика DFlash2).
# ЗАМЕРЫ (evict → старт; движок: «'mtp' drafts 6 token(s) a step in 6 SERIAL pass(es)»):
#   1) pool 12288 @ ctx 262144: tiers VRAM 3.72 + pool 12.07 + DISK 433.65 MiB — диск СТРУКТУРНЫЙ:
#      statics 3.60 GiB (BF16 hc!) + KV 3.07 GiB@262k (у чемпиона 3.37/2.81) съедают elastic.
#      tg 15.40 (cold) / 24.59, ssd_reads ~2.5k/запрос; draft_accept 0.54 (поз.0 78%, поз.1 39%).
#   2) pool 12800/12600 @ 262k: STARTUP OOM — claimable 6.35/6.54 < statics 3.60 + KV 3.07 = 6.67;
#      elastic 2.94 < 3.07 → backing 96% + «experts short of 290.74 MiB» → отказ. Потолок @262k = 12288.
#   3) pool 13800 @ ctx 131072 (ПОЛНОСТЬЮ РЕЗИДЕНТНО, disk 0 B, ssd_reads 0): tg 29.47/30.09 (x̄ 29.8).
# ИЗОЛЯЦИЯ: disk-тир стоил rkcth ~5 tok/s (24.6 → 29.8 при disk 0); разрыв MTP vs DFlash2 —
#   29.8 vs 38.6 (−23%) при одинаковом резидентном состоянии. МЕХАНИКА: MTP+suffix = 6 ПОСЛЕДОВАТЕЛЬНЫХ
#   проходов на шаг (serial dispatch latency на 8-CU iGPU доминирует); DFlash2 spec7 = ОДИН block-pass
#   по 8 строкам. От baseline spec0 (25.2): MTP+suffix +18%, DFlash2 spec7 +53%. draft_accept 0.54
#   (MTP) vs 0.39 (DFlash2) — выше, но не компенсирует сериальность.
# ПОДТВЕРЖДЕНИЕ ИЗВНЕ: автор rkcth — «If using a bundled DFlash2 variant, set num-speculative-tokens: 3»
#   == наш §7b A/B (spec3 ≈ spec7 > spec0).
# ВЕРДИКТ: rkcth/MTP — НЕ чемпион: медленнее на 23% И для резидентности требует ctx 131072 (на 262k
#   структурный disk 433 MiB → ещё −5 tok/s). Ценой преимущества качества (BF16 hc, замеренный KLD)
#   speed-плюс и ×2 контекста чемпиона не покрываются. Чемпион остаётся davetha IQ3R-V4-DFlash2
#   spec7 @262k (38.1-39.0 empty / 33.7 depth / disk 0). ВОЗВРАТ ПРОВЕРЕН: tg 37.58, ssd 0, tiers
#   идентичны §6. Контейнер rkcth оставлен на диске (36.66 GiB) — на будущую карту ≥32 GiB VRAM
#   (его таргет) или как quality-reference; на gfx1152-APU не запускать.
# bench-отчёты: bench-rkcth-e1/e2, bench-rkcth-res-e1/e2, bench-champ-restore-check.
#
# ============================================================================
# §7d. ЧИСТКА ДИСКА (2026-12-15, по явному запросу пользователя — «всё, кроме чемпиона»)
# ============================================================================
# УДАЛЕНО (~615 GiB; диск 92% → 22% занято, 692 GB free):
#   - qwen4-models/ ЦЕЛИКОМ (421 GiB, GGUF-эпоха llama.cpp): flash-next-q2_0 (100G), qwen4-strata (43G),
#     ud-iq1_s/iq2_s/iq2_xs/iq2_xxs/iq3_xxs (~130G), kat-coder-superroc (19G), tiel-mtp-iq3xxs,
#     tiel-rocmfp4-strix-lean (18G), tiiel-iq3xxs, inkling-iq2_xxs/iq3_s, ista-qwen38-*, qwen3.8-27b-iq2_s,
#     qwen38-iq2_s/iq3_s/q4km, ternary-bonsai-q2_0, qwen4-mtp-head;
#   - radiance-models/ кроме чемпиона: davetha/IQ4R-V4-DFlash2 (39.85G, §7 приговор), rkcth/IQ3R-v4
#     (36.66G, §7c приговор), jsaigou/W4W5-RTN (21G, структурный блокс §1b), keptn/ornith (20G),
#     StillDeadcode/inkling-iq4r + minicpm5×2 (20.5G);
#   - ~/.cache/huggingface/hub (57 GiB, GGUF-кэш старой эпохи; токены/конфиг HF не тронуты).
# СОХРАНЕНО: чемпион davetha/Qwen4-35B-A3B-Radiance-IQ3R-V4-DFlash2 (36.10 GiB, .rad + рецепты + yaml),
#   .disk-tier/ (пустой, нужен YAML'ами), исходники radiance/radiance-strix/rocmfp4-src и пр. код.
# ВЕРИФИКАЦИЯ ПОСЛЕ ЧИСТКИ: сервер healthy (resident); evict-model-cache.py терпит отсутствующий корень
#   qwen4-models (os.walk пропускает); sanity tg 38.04, ssd_reads 0 — чемпион не задет.
# ЗАМЕТКА: знания об удалённых моделях сохранены в FINAL-TABLE/wiki (результаты, конфиги, вердикты);
#   для повторной верификации старых чемпионов (Tiel 40.2 / KAT 39.23 Vulkan) потребуется ре-скачивание.
#
# §7e. ЧИСТКА ДВИЖКОВ (2026-12-15, «убери все лишние движки, только нужный radiance»)
# УДАЛЕНО (~31 GiB): radiance-strix (15G, форк jsaigou — 0 unpushed, локальный диф libhalo сохранён),
#   rocmfp4-src (4.5G), rdna-build (4G), rocm-nightly (3.2G — системный /opt/rocm НЕ тронут, hipcc
#   из него, radiance/build на эти каталоги не ссылается — проверено CMakeCache), llama.cpp (1.3G),
#   strata (739M, Niko1221/Strata gfx1152-work — 0 unique commits, диф rdna-кернов сохранён),
#   llama-cpp-rdna-boosts (427M), superroc (302M, диф сохранён), ROCmFPX (286M), llama.cpp-rdna (224M),
#   rocwmma (14M), strata-app (AppImage), Tiel/ + KAT/ (Qt-заготовки → архив).
# АРХИВ ЕДИНСТВЕННОЙ РАБОТЫ: qwen4-notes/archive/old-engines-2026-12-15/ — 3 git-дифа
#   (radiance-strix-libhalo, superroc-cmake, strata-rdna-kernels) + исходники Tiel/KAT + README.
#   Все репо были запушены в origin (unpushed: 0) — восстанавливаются клонированием + патчами.
# ОСТАЛОСЬ В Проектах: radiance/ (28G — из них 28G build/: исходники+бины+ядра 2.9.0; чистая
#   пересборка сжала бы до ~1-2G ценой ~30 мин — не делалась), radiance-models/ (37G — чемпион
#   36.1G + .disk-tier), qwen4-notes/ (749M — заметки, bench-отчёты, архив, патчи).
# ДИСК: 166G used / 721G free (19%). ИТОГО за день: 92% → 19% (~646 GiB freed).
# ВЕРИФИКАЦИЯ: сервер healthy (resident); radiance git цел (acd9098, stash@{0} на месте, tree clean).
#
# ============================================================================
# §8. КАНДИДАТ Swift MX3.2-DFlash2 — ПРИГОВОР: НЕ ЧЕМПИОН (2026-12-15, ночь)
# ============================================================================
# Контейнер: davetha/Swift-Qwen4-35B-A3B-Radiance-MX3.2-DFlash2
#   swift-qwen4-35b-a3b-mx32-df2.rad, 36.85 GiB, sha256 70d68a76…0b6c6a ✓ (сверен с HF).
# База: ukisai/Swift-Qwen4-35B-A3B (gated reasoning-efficient файнтюн Qwen4-35B-A3B:
#   −54.2% thinking-токенов на медиане Terminal-Bench, +7.0pp TB 2.1). Контейнер автора:
#   per-layer mixed-precision experts (3/4-bit по KL) + RadixArk DFlash2-драфтер; проверен на
#   R9700/2.6.0 (tool calls, needle@73K, BetterBench 289.0 tok/s decode).
# КОНФИГ = чемпион, одна переменная (контейнер): spec 7, ctx 262144, pool 12288, batch 2048,
#   slots 0, cap 32768, kv i8, ngram disk. Скрипт: scripts/serve/serve-swift-rad.sh (порт 8082).
# LEDGER (ожидание spill'а НЕ подтвердилось): контейнер-чтение 17.76 GiB (чемпион ~16.9),
#   weights by tier: VRAM 3.93 + host pool 12.52, **disk 0 B**, mapped PLE 19.07; KV 262216 токенов.
# ЗАМЕРЫ (today, interleaved; один bench за раз, evict перед каждым стартом):
#   tg empty (4 прогона): Swift 33.12 / 38.07 / 33.60 / 36.66 (медиана ~35.1)
#                         чемпион fresh (2): 32.41 / 36.01 — PARITY в шуме (история 2.9.0: 37.58–39.36)
#   tg depth @112k (interleaved A/B, 2+2): Swift 29.22 / 28.29  vs  чемпион 34.29 / 30.54
#                         → распределения НЕ пересекаются (худший чемпион 30.54 > лучший Swift 29.22);
#                           Swift −11…−15% на глубине. TTFT prefill: Swift 196s vs чемпион 206–207s.
#   ssd_reads: 0 во всех прогонах обоих.
# СВЯЗНОСТЬ (rad-coherence, 3 промпта: ru-проза / haiku / python-код): Swift 3/3 OK, repeat12 0.00,
#   finish=stop — как и чемпион. reasoning-токены на тех же промптах: небо 117 vs 114 (par),
#   haiku 705 vs 900 (Swift −22%), факториал 63 vs 46 (Swift +37%) — смешанно; toy-промпты
#   НЕ подтверждают заявленные −54% thinking-токенов (нужен агентный e2e-замер — не делался).
# ВЕРДИКТ: **не чемпион.** Empty-context parity, глубина −11…−15% (убеждающе, 2+2 без пересечения),
#   thinking-преимущество на проверенных промптах не выявлено. Чемпион остаётся
#   davetha/Qwen4-35B-A3B-Radiance-IQ3R-V4-DFlash2 spec7 @262k. Гипотеза «−54% thinking
#   окупит −15% скорости» не доказана и правдоподобно сомнительна: −15% × 1/0.46 ≈ нужен
#   −54%+ экономии ТОКЕНОВ на реальной задаче — на toy-промптах её нет.
# СТАТУС КОНТЕЙНЕРА: оставлен на диске (36.85 GiB) до решения владельца (прецедент чистки §7d —
#   только по явному запросу). serve-скрипт оставлен как артефакт с этим вердиктом в шапке.
# bench-отчёты: bench-swift-empty-1..4, bench-swift-depth-112k / -b,
#   bench-champ-ab-1 / -2, bench-champ-ab-112k-a / -b.
