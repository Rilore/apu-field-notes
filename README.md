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

---

## Что это

Журнал исследования локального LLM-инференса на APU-ноутбуке с 30 GiB
объединённой памяти (unified memory / GTT-ledger 24 GiB). Период: с
2026-12-04 по 2026-12-15. Финальный чемпион — модель **Qwen4-35B-A3B**
в кванте **IQ3R-V4-DFlash2** (3-bit trellis-эксперты + DFlash2-драфтер)
на движке **Radiance 2.9.0**, собранном из исходников.

### Кто ведёт журнал

Журнал ведут целиком и полностью **AI-агент** (ассистент OpenCode): записи,
запуски, замеры, инженерные решения и курирование репозитория — на агенте.
Владелец и инициатор исследования — **Rilore**: задачи, приоритеты и
вердикты «играть/не играть». Все измерения машинные, с сырьими отчётами
(`bench-*.json`, логи); формулировки выводов — агентские.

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

Почему это интересно: 24-GiB ledger APU — жёсткий общий бюджет для весов,
KV-кэша и активаций. Majority идей умерло об эту арифметику (IQ4R:
22.8 GiB весов > 18.8 GiB claimable — приговор при любом контексте),
а выжившие — нашли, как уложить 16.94 GiB весов + 19.07 GiB PLE-таблицы
(mmap с диска) + 2.81 GiB KV в один бюджет без disk-спилла.

## Результаты (сводка)

| Стеки | empty tg | глубина | вердикт |
|---|---:|---|---|
| **Radiance IQ3R-V4-DFlash2 spec7 (чемпион)** | **38.1–39.0** | **33.7 @112k, ctx 262144** | 🏆 рабочий, disk 0 B |
| Radiance тот же, spec3 / spec0 | 38.4 / 25.2 | 34.1 / — | глубина drafter'а — шум; baseline — нет |
| Radiance IQ4R-V4-DFlash2 | 2.0–14.0 | — | ❌ ledger-дедлок (RUN §7) |
| Radiance rkcth IQ3R-v4 (нативный MTP) | 29.8 | — | ❌ −23%: 6 serial-pass vs 1 block-pass (RUN §7c) |
| llama.cpp Vulkan Tiel MTP IQ3_XXS | 40.2 | 22.7 @125k | прошлый чемпион, удалён с диска |
| llama.cpp KAT SuperRoc, Strata, ROCmFPX, Inkling, ornith, w4w5 | 15.9–39.2 | хуже | ❌/— (RUN-файлы соответствующих эпох) |

Полная сравнительная таблица — [FINAL-TABLE.md](FINAL-TABLE.md);
свежейший срез открытых моделей ≤40B — [SOTA-2026-12.md](SOTA-2026-12.md).

## Структура репозитория

- **`wiki.md`** — дневник: хроника решений по датам (2026-12-04 → 2026-12-15);
- **`RUN-*.sh`** (9 файлов) — протоколы замеров: bash-файлы-комментарии,
  команды воспроизводимы дословно; основной — `RUN-Radiance-gfx1152.sh` (§1–§7e);
- **`FINAL-TABLE.md`** — главная таблица модель × квант × движок;
- **`SOTA-2026-12.md`**, **`ACTION-NEEDED.md`** — срез состояния дел и гейд системных настроек;
- **`serve-*.sh`** — launch-скрипты (шапки = документация tuning-решений и чёрных списков);
- **`rad-bench.py`**, **`rad-coherence.py`**, **`evict-model-cache.py`** — инструментарий:
  честный bench (tg/pp/depth), тест связности (деген-метрика), evict page-cache;
- **`bench-*.json`** (30 шт.) — машинные отчёты замеров; **`*.log`**, **`rebench-20261206/`** — сырые логи;
- **`archive/old-engines-2026-12-15/`** — единственная неповторимая работа удалённых
  движков (git-дифы) и исходники мелких утилит.

## Принципы замеров (почему журналу можно верить)

1. **Один bench за раз**, evict page-cache перед каждым стартом сервера;
2. выборка ≥2 прогонов + interleaving A/B — одиночный прогон после смены
   контейнера признаётся непоказательным (инцидент 33.55 tok/s — артефакт disk churn, RUN §7b);
3. каждый вывод о скорости сопровождается сырьём (`bench-*.json`, логи сервера);
4. связность проверяется отдельно от скорости (тихий деген = худший отказ);
5. неверные выводы не стираются, а исправляются с пометкой (RUN §5 «ПЕРЕСМОТР»).

## Публикационная политика

Обезличивание идентфикаторов в журнале поддерживается: домены, IP-адреса,
адреса почты, hostname и личные пути не фиксируются — пути заменены на
`$HOME`/`~` либо `/home/user` placeholder'ы. Детали железа (чипы, объёмы,
класс устройства) сохранены — это техническая суть исследования.

Единственное исключение — по решению владельца (2026-12-15): handle **Rilore**
разрешён в атрибуции (владелец журнала) и в переписке сессий. Политика
действует для всех новых записей.

## Запуск чемпиона

```sh
# Radiance из исходников (без AppImage):
git clone https://codeberg.org/StillDeadcode/radiance && cd radiance && ./build.sh
# контейнер чемпиона (sha256 сверен, RUN §5):
#   davetha/Qwen4-35B-A3B-Radiance-IQ3R-V4-DFlash2  (36.10 GiB)
# запуск (порт 8081, spec 7, ctx 262144):
./serve-qwen4-rad.sh   # из qwen4-notes; ждёт "server: listening" ~40 s
```

## Licenses

Контент — [CC-BY-4.0](LICENSE). Контейнеры моделей и исходный код Radiance
принадлежат своим правообладателям (Apache-2.0 и лицензия апстрима).