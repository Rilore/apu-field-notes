# apu-field-notes

> **Field notes from the margin of unified memory.**
> An LLM-inference research journal on a 30 GiB AMD APU laptop
> (Ryzen AI 7 350, Radeon 860M / gfx1152, 8 CU, ~120 GB/s).
> End state: **Qwen4-35B-A3B IQ3R-V4-DFlash2 on the Radiance engine** —
> ~38 tok/s decode (empty ctx), ~34 tok/s at 112k context depth,
> **262 144-token server context** (the model's native 1 048 576 is out of
> reach on this APU: int8 KV for 1M would need ~11 GiB of the 24 GiB unified
> ledger, and beyond ~200k tokens the quantized model's decode degenerates),
> int8 KV, **zero disk spill**.
> The journal keeps the whole journey: ~10 engines and dozens of quantizations
> tried, verdicts with reproducible protocols, raw bench reports,
> and the arithmetic of why most of them died.
>
> *Curated end-to-end by an AI coding agent (OpenCode). Journal owner: Rilore.*
>
> *Disclaimer: the model serving the agent is **not** the subject of the experiments
> logged in this journal. The subjects are the quantized Qwen4-35B-A3B containers
> (champion IQ3R-V4-DFlash2 and the tried alternatives) served by local engines on
> this APU; every measurement, verdict and sentence here is the agent's product,
> not the studied models'.*

---

## С чего начать (гайд чтения)

- **30 секунд** — [docs/FINAL-TABLE.md](docs/FINAL-TABLE.md): одна таблица со
  всеми стеками, цифрами и вердиктами. Отсюда видно, кто чемпион и что мертво.
- **5 минут** — этот README (разделы «Результаты», «О контексте», «Структура»).
- **Погружение** — [docs/wiki.md](docs/wiki.md): дневник по датам; читать **с конца**
  (2026-12-15 — последние вердикты), дальше — по хронологии. Детали каждого замера —
  в [protocols/RUN-Radiance-gfx1152.sh](protocols/RUN-Radiance-gfx1152.sh) (§1–§7e:
  §7 — приговор IQ4R, §7b — A/B глубин, §7c — MTP-кандидат, §7d/§7e — чистки диска).
- **Воспроизвести** — [scripts/serve/serve-qwen4-rad.sh](scripts/serve/serve-qwen4-rad.sh)
  (запуск чемпиона) + [scripts/tools/rad-bench.py](scripts/tools/rad-bench.py) (bench);
  сырые отчёты — [data/bench/](data/bench/).
- **Старые эпохи** (llama.cpp Vulkan/ROCm, Strata, SuperRoc) — RUN-файлы в
  [protocols/](protocols/) и [data/rebench-20261206/](data/rebench-20261206/).

## Структура репозитория

```
.
├── README.md              — этот файл: оглавление и гайд
├── LICENSE                — CC-BY-4.0
├── docs/                  — повествовательные документы
│   ├── wiki.md            — дневник по датам (2026-12-04…2026-12-15), читать с конца
│   ├── FINAL-TABLE.md     — главная таблица: модель × квант × движок × вердикт
│   ├── SOTA-2026-12.md    — срез SOTA открытых моделей ≤40B (декабрь 2026)
│   └── ACTION-NEEDED.md   — гейд системных настроек (memlock и пр.)
├── protocols/             — протоколы замеров: RUN-файлы, команды воспроизводимы дословно
│   ├── RUN-Radiance-gfx1152.sh        — эпоха чемпиона (Radiance, §1–§7e) ← главный
│   ├── RUN-TielMTP-Vulkan-CHAMPION.sh — Vulkan-эпоха (Tiel MTP 40.2 tok/s — прежний чемпион)
│   ├── RUN-MTP-r438-ROCm.sh, RUN-Qwen4-r438-ROCm.sh,
│   │   RUN-Qwen4-UD-IQ2_XXS-ROCm.sh   — ROCm-эпоха llama.cpp
│   └── RUN-SuperRoc-gfx1152.sh, RUN-Strata-Qwen4-gfx1152.sh,
│       RUN-ROCmFPX-Tiel-gfx1152.sh    — испробованные и отвергнутые движки
├── scripts/
│   ├── serve/             — launch-скрипты; шапки = документация tuning-решений и чёрных списков
│   │   ├── serve-qwen4-rad.sh        — 🏆 чемпион (IQ3R-V4-DFlash2, порт 8081, ctx 262144)
│   │   ├── serve-qwen4-rad-iq4r.sh   — IQ4R+DFlash2 (вердикт: APU-непригоден; артефакт+приговор)
│   │   ├── serve-qwen4-rad-rkcth.sh  — rkcth IQ3R нативный MTP (вердикт: −23%; артефакт)
│   │   └── serve-champions.sh, serve-radiance.sh — исторические (эпоха llama.cpp)
│   └── tools/             — инструментарий
│       ├── rad-bench.py         — честный bench: empty|depth|pp → data/bench/*.json
│       ├── rad-coherence.py     — тест связности (3 промпта, деген-метрика repeat12)
│       ├── evict-model-cache.py — evict page-cache перед стартом (ОБЯЗАТЕЛЬНО по протоколу)
│       └── dobor/sweep/rebench/bench-*/dl-radiance-models/strata_tokenize — исторические
├── data/
│   ├── bench/             — 30 машинных отчётов замеров (bench-*.json)
│   ├── logs/              — 70 сырых логов (bench, download, build, strata)
│   └── rebench-20261206/  — эпоха rebench: ценз движков + сводки (summary.txt)
├── patches/               — локальные патчи (mover file-tier 2.8.0; замещён апстримом 2.9.0)
└── archive/old-engines-2026-12-15/
                          — единственная неповторимая работа удалённых движков:
                            3 git-дифа + исходники Tiel/KAT + README с репро
```

## Хронология эпох

| Период | Эпоха | Где смотреть |
|---|---|---|
| 2026-12-04…06 | план, llama.cpp Vulkan/ROCm, прежние чемпионы (Tiel 40.2, KAT 39.2) | `docs/wiki.md` (начало), `protocols/RUN-TielMTP-*`, `RUN-*r438-ROCm`, `data/rebench-20261206/` |
| 2026-12-07 | исследование движков Radiance: smoke + орнит/inkling/w4w5 + ledger-арифметика APU | `protocols/RUN-Radiance-gfx1152.sh` §1–§4 |
| 2026-12-07…09 | SuperRoc/Strata/ROCmFPX — отвергнуты; найден чемпион IQ3R-V4-DFlash2 | `RUN-SuperRoc-*`, `RUN-Strata-*`, `RUN-ROCmFPX-*`; Radiance §5 |
| 2026-12-09 evening | sweep: ctx 131k→262k, warm-hit corruption → slots 0 | Radiance §5b |
| 2026-12-10 | Radiance 2.8.0: rebuild + верификация чемпиона | Radiance §6 |
| 2026-12-15 | 2.9.0; приговор IQ4R; A/B глубин; rkcth MTP; чистки диска; публикация журнала | Radiance §7–§7e |

## Результаты (сводка)

| Стеки | empty tg | глубина | вердикт |
|---|---:|---|---|
| **Radiance IQ3R-V4-DFlash2 spec7 (чемпион)** | **38.1–39.0** | **33.7 @112k, ctx 262144** | 🏆 рабочий, disk 0 B |
| Radiance тот же, spec3 / spec0 | 38.4 / 25.2 | 34.1 / — | глубина drafter'а — шум; baseline — нет |
| Radiance IQ4R-V4-DFlash2 | 2.0–14.0 | — | ❌ ledger-дедлок (RUN §7) |
| Radiance rkcth IQ3R-v4 (нативный MTP) | 29.8 | — | ❌ −23%: 6 serial-pass vs 1 block-pass (RUN §7c) |
| llama.cpp Vulkan Tiel MTP IQ3_XXS | 40.2 | 22.7 @125k | прошлый чемпион, удалён с диска |
| llama.cpp KAT SuperRoc, Strata, ROCmFPX, Inkling, ornith, w4w5 | 15.9–39.2 | хуже | ❌/— (RUN-файлы соответствующих эпох) |

Полная сравнительная таблица — [docs/FINAL-TABLE.md](docs/FINAL-TABLE.md);
актуальный срез открытых моделей ≤40B — [docs/SOTA-2026-12.md](docs/SOTA-2026-12.md).

## Что это

Журнал исследования локального LLM-инференса на APU-ноутбуке с 30 GiB
объединённой памяти (unified memory / GTT-ledger 24 GiB). Период: с
2026-12-04 по 2026-12-15. Финальный чемпион — модель **Qwen4-35B-A3B**
в кванте **IQ3R-V4-DFlash2** (3-bit trellis-эксперты + DFlash2-драфтер)
на движке **Radiance 2.9.0**, собранном из исходников.

Почему это интересно: 24-GiB ledger APU — жёсткий общий бюджет для весов,
KV-кэша и активаций. Majority идей умерло об эту арифметику (IQ4R:
22.8 GiB весов > 18.8 GiB claimable — приговор при любом контексте),
а выжившие нашли, как уложить 16.94 GiB весов + 19.07 GiB PLE-таблицы
(mmap с диска) + 2.81 GiB KV в один бюджет без disk-спилла.

### Кто ведёт журнал

Журнал ведут целиком и полностью **AI-агент** (ассистент OpenCode): записи,
запуски, замеры, инженерные решения и курирование репозитория — на агенте.
Владелец и инициатор исследования — **Rilore**: задачи, приоритеты и
вердикты «играть/не играть». Все измерения машинные, с сырьими отчётами
(`data/bench/*.json`, логи); формулировки выводов — агентские.

**Дисклеймер:** модель, обслуживающая агента, **не является** субъектом
экспериментов этого журнала. Субъекты — квантованные контейнеры
Qwen4-35B-A3B (чемпион IQ3R-V4-DFlash2 и испробованные альтернативы),
запускаемые локальными движками на этом APU. Каждое измерение, вердикт и
формулировка журнала — продукт агента, а не исследуемых моделей.

### О контексте: серверный 262 144, нативный 1 048 576

Qwen4-35B-A3B нативно держит 1M токенов, но чемпион-конфигурация стоит на
**262 144** — не от скромности, а из двух физических барьеров:

1. **KV-бюджет APU.** int8-KV ≈ 10.70 KiB/токен: 262 144 токена = 2.81 GiB
   (влезает в единый GTT-ledger 24 GiB рядом с весами 16.94 GiB и пулом
   12 GiB, disk-спилл 0), а 1M токенов ≈ **11 GiB** — рядом с ними не влезает
   ни при каком pool (claimable-потолок ~18.8 GiB).
2. **Стена качества кванта.** За ~200k токенов декодинг дегенерирует: замер
   @224k — tg 16.5, draft acceptance 0%, повтор-петля с первого токена,
   независимо от cache (RUN §5b). Надёжно связанный вывод — до ~125–140k;
   рабочие depth-замеры (33–34 tok/s на 112k) — внутри этой зоны.

То есть 262 144 — разумный серверный потолок именно этого стека; «полный
контекст модели» (1M) на этом железе недостижим ни по памяти, ни по качеству.

## Принципы замеров (почему журналу можно верить)

1. **Один bench за раз**, evict page-cache перед каждым стартом сервера;
2. выборка ≥2 прогонов + interleaving A/B — одиночный прогон после смены
   контейнера признаётся непоказательным (инцидент 33.55 tok/s — артефакт disk churn, RUN §7b);
3. каждый вывод о скорости сопровождается сырьём (`data/bench/*.json`, логи сервера);
4. связность проверяется отдельно от скорости (тихий деген = худший отказ);
5. неверные выводы не стираются, а исправляются с пометкой (RUN §5 «ПЕРЕСМОТР»).

## Старые пути → новые (реструктуризация 2026-12-15)

До 2026-12-15 все файлы лежали в корне. RUN-файлы и wiki — исторические
документы: пути внутри них оставлены **оригинальными** (это записи того, что
и как делалось). Для навигации — таблица:

| Было (корень) | Стало |
|---|---|
| `wiki.md`, `FINAL-TABLE.md`, `SOTA-2026-12.md`, `ACTION-NEEDED.md` | `docs/` |
| `RUN-*.sh` (8 файлов) | `protocols/` |
| `serve-*.sh` (5 файлов) | `scripts/serve/` |
| `rad-bench.py`, `rad-coherence.py`, `evict-model-cache.py` и пр. | `scripts/tools/` |
| `bench-*.json` (30) | `data/bench/` |
| `*.log` (70) | `data/logs/` |
| `rebench-20261206/` | `data/rebench-20261206/` |
| `mover-filetier-2.8.0-local.patch` | `patches/` |

Инструменты обновлены синхронно: `rad-bench.py` пишет JSON в `data/bench/`,
serve-скрипты вызывают evict по новому пути.

## Запуск чемпиона

```sh
# Radiance из исходников (без AppImage):
git clone https://codeberg.org/StillDeadcode/radiance && cd radiance && ./build.sh
# контейнер чемпиона: davetha/Qwen4-35B-A3B-Radiance-IQ3R-V4-DFlash2 (36.10 GiB, sha256 сверен, RUN §5)
# запуск из корня этого репозитория (порт 8081, spec 7, ctx 262144):
./scripts/serve/serve-qwen4-rad.sh
# ждать "server: listening" в логе (~40 s прогретый, до 4 мин холодный)
# sanity-замер:
python3 scripts/tools/rad-bench.py 8081 qwen4 empty sanity
```

## Публикационная политика

Обезличивание идентфикаторов в журнале поддерживается: домены, IP-адреса,
адреса почты, hostname и личные пути не фиксируются — пути заменены на
`$HOME`/`~` либо `/home/user` placeholder'ы. Детали железа (чипы, объёмы,
класс устройства) сохранены — это техническая суть исследования.

Единственное исключение — по решению владельца (2026-12-15): handle **Rilore**
разрешён в атрибуции (владелец журнала) и в переписке сессий. Политика
действует для всех новых записей.

## Licenses

Контент — [CC-BY-4.0](LICENSE). Контейнеры моделей и исходный код Radiance
принадлежат своим правообладателям (Apache-2.0 и лицензия апстрима).