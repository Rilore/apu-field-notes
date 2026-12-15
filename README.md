# apu-field-notes

**[Русская версия →](README.ru.md)**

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

## Where to start (reading guide)

- **30 seconds** — [docs/FINAL-TABLE.md](docs/FINAL-TABLE.md): one table with every
  stack, its numbers and its verdict. See who the champion is and what is dead.
- **5 minutes** — this README ("Results", "About context", "Structure").
- **Deep dive** — [docs/wiki.md](docs/wiki.md): the dated diary; read it **from the
  end** (2026-12-15 — the latest verdicts), then backwards through the chronology.
  Per-measurement details live in
  [protocols/RUN-Radiance-gfx1152.sh](protocols/RUN-Radiance-gfx1152.sh) (§1–§7e:
  §7 — the IQ4R verdict, §7b — the depth A/B, §7c — the MTP candidate,
  §7d/§7e — the disk cleanups).
- **Reproduce** — [scripts/serve/serve-qwen4-rad.sh](scripts/serve/serve-qwen4-rad.sh)
  (champion launch) + [scripts/tools/rad-bench.py](scripts/tools/rad-bench.py) (bench);
  raw reports in [data/bench/](data/bench/).
- **Earlier eras** (llama.cpp Vulkan/ROCm, Strata, SuperRoc) — RUN files in
  [protocols/](protocols/) and [data/rebench-20261206/](data/rebench-20261206/).

## Repository structure

```
.
├── README.md              — this file (English, main): table of contents & guide
├── README.ru.md           — Russian version
├── LICENSE                — CC-BY-4.0
├── docs/                  — narrative documents
│   ├── wiki.md            — dated diary (2026-12-04…2026-12-15), read from the end
│   ├── FINAL-TABLE.md     — the main table: model × quant × engine × verdict
│   ├── SOTA-2026-12.md    — SOTA slice of open models ≤40B (December 2026)
│   └── ACTION-NEEDED.md   — system-settings guide (memlock etc.)
├── protocols/             — measurement protocols: RUN files, commands reproducible verbatim
│   ├── RUN-Radiance-gfx1152.sh        — the champion era (Radiance, §1–§7e) ← the main one
│   ├── RUN-TielMTP-Vulkan-CHAMPION.sh — the Vulkan era (Tiel MTP 40.2 tok/s — former champion)
│   ├── RUN-MTP-r438-ROCm.sh, RUN-Qwen4-r438-ROCm.sh,
│   │   RUN-Qwen4-UD-IQ2_XXS-ROCm.sh   — the llama.cpp ROCm era
│   └── RUN-SuperRoc-gfx1152.sh, RUN-Strata-Qwen4-gfx1152.sh,
│       RUN-ROCmFPX-Tiel-gfx1152.sh    — engines tried and rejected
├── scripts/
│   ├── serve/             — launch scripts; headers = tuning-decision docs and blacklists
│   │   ├── serve-qwen4-rad.sh        — 🏆 champion (IQ3R-V4-DFlash2, port 8081, ctx 262144)
│   │   ├── serve-qwen4-rad-iq4r.sh   — IQ4R+DFlash2 (verdict: unfit for this APU; artifact + verdict)
│   │   ├── serve-qwen4-rad-rkcth.sh  — rkcth IQ3R native MTP (verdict: −23%; artifact)
│   │   └── serve-champions.sh, serve-radiance.sh — historical (llama.cpp era)
│   └── tools/             — tooling
│       ├── rad-bench.py         — honest bench: empty|depth|pp → data/bench/*.json
│       ├── rad-coherence.py     — coherence test (3 prompts, repeat12 degeneracy metric)
│       ├── evict-model-cache.py — page-cache evict before launch (MANDATORY per protocol)
│       └── dobor/sweep/rebench/bench-*/dl-radiance-models/strata_tokenize — historical
├── data/
│   ├── bench/             — 30 machine-readable bench reports (bench-*.json)
│   ├── logs/              — 70 raw logs (bench, download, build, strata)
│   └── rebench-20261206/  — the rebench era: engine census + summaries (summary.txt)
├── patches/               — local patches (mover file-tier 2.8.0; superseded upstream in 2.9.0)
└── archive/old-engines-2026-12-15/
                          — the only non-reproducible work of the deleted engines:
                            3 git diffs + Tiel/KAT sources + repro README
```

## Era timeline

| Period | Era | Where to look |
|---|---|---|
| 2026-12-04…06 | planning, llama.cpp Vulkan/ROCm, former champions (Tiel 40.2, KAT 39.2) | `docs/wiki.md` (start), `protocols/RUN-TielMTP-*`, `RUN-*r438-ROCm`, `data/rebench-20261206/` |
| 2026-12-07 | Radiance engine exploration: smoke + ornith/inkling/w4w5 + APU ledger arithmetic | `protocols/RUN-Radiance-gfx1152.sh` §1–§4 |
| 2026-12-07…09 | SuperRoc/Strata/ROCmFPX — rejected; champion IQ3R-V4-DFlash2 found | `RUN-SuperRoc-*`, `RUN-Strata-*`, `RUN-ROCmFPX-*`; Radiance §5 |
| 2026-12-09 evening | sweep: ctx 131k→262k, warm-hit corruption → slots 0 | Radiance §5b |
| 2026-12-10 | Radiance 2.8.0: rebuild + champion verification | Radiance §6 |
| 2026-12-15 | 2.9.0; the IQ4R verdict; depth A/B; rkcth MTP; disk cleanups; journal publication | Radiance §7–§7e |

## Results (summary)

| Stack | empty tg | depth | verdict |
|---|---:|---|---|
| **Radiance IQ3R-V4-DFlash2 spec7 (champion)** | **38.1–39.0** | **33.7 @112k, ctx 262144** | 🏆 working, disk 0 B |
| Radiance same, spec3 / spec0 | 38.4 / 25.2 | 34.1 / — | drafter depth is noise; the baseline is not |
| Radiance IQ4R-V4-DFlash2 | 2.0–14.0 | — | ❌ ledger dead-end (RUN §7) |
| Radiance rkcth IQ3R-v4 (native MTP) | 29.8 | — | ❌ −23%: 6 serial passes vs 1 block pass (RUN §7c) |
| llama.cpp Vulkan Tiel MTP IQ3_XXS | 40.2 | 22.7 @125k | former champion, deleted from disk |
| llama.cpp KAT SuperRoc, Strata, ROCmFPX, Inkling, ornith, w4w5 | 15.9–39.2 | worse | ❌/— (era RUN files) |

Full comparison table — [docs/FINAL-TABLE.md](docs/FINAL-TABLE.md);
the December 2026 SOTA slice of open models ≤40B — [docs/SOTA-2026-12.md](docs/SOTA-2026-12.md).

## What this is

A research journal of local LLM inference on a 30 GiB unified-memory APU laptop
(GTT ledger 24 GiB). Period: 2026-12-04 through 2026-12-15. Final champion:
the model **Qwen4-35B-A3B** in the **IQ3R-V4-DFlash2** quant (3-bit trellis
experts + DFlash2 drafter) on the **Radiance 2.9.0** engine, built from source.

Why it matters: the 24-GiB APU ledger is a hard shared budget for weights,
KV cache and activations. Most ideas died on this arithmetic (IQ4R: 22.8 GiB
of weights > 18.8 GiB claimable — a verdict at any context length), while the
survivors learned to fit 16.94 GiB of weights + a 19.07 GiB PLE table (mmap'd
from disk) + 2.81 GiB of KV into one budget with zero disk spill.

### Who curates this journal

The journal is curated end-to-end by an **AI coding agent** (the OpenCode
assistant): entries, launches, measurements, engineering decisions and
repository curation are all the agent's. The owner and initiator of the
research is **Rilore**: tasks, priorities and play/not-play verdicts. All
measurements are machine-made with raw reports (`data/bench/*.json`, logs);
the wording of conclusions is the agent's.

**Disclaimer:** the model serving the agent is **not** the subject of this
journal's experiments. The subjects are the quantized Qwen4-35B-A3B containers
(champion IQ3R-V4-DFlash2 and the tried alternatives) served by local engines
on this APU; every measurement, verdict and sentence is the agent's product,
not the studied models'.

### About context: 262 144 server-side, 1 048 576 native

Qwen4-35B-A3B natively holds 1M tokens, but the champion configuration sits at
**262 144** — not out of modesty, because of two physical barriers:

1. **The APU KV budget.** int8 KV ≈ 10.70 KiB/token: 262 144 tokens = 2.81 GiB
   (fits the 24-GiB GTT ledger next to 16.94 GiB of weights and a 12-GiB pool,
   zero disk spill), while 1M tokens ≈ **11 GiB** — impossible next to them at
   any pool size (claimable ceiling ~18.8 GiB).
2. **The quant's quality wall.** Beyond ~200k tokens decode degenerates: the
   @224k measurement — tg 16.5, draft acceptance 0%, a repetition loop from the
   first token, independent of cache (RUN §5b). Coherent output is reliable up
   to ~125–140k; the working depth measurements (33–34 tok/s at 112k) live
   inside that zone.

So 262 144 is the sane server-side ceiling of exactly this stack; the model's
"full context" (1M) is unreachable on this hardware — by memory and by quality
alike.

## Measurement principles (why the journal can be trusted)

1. **One bench at a time**, page-cache evict before every server start;
2. samples ≥2 runs + interleaved A/B — a single run after a container swap is
   treated as non-representative (the 33.55 tok/s incident — a disk-churn
   artifact, RUN §7b);
3. every speed claim ships with raw evidence (`data/bench/*.json`, server logs);
4. coherence is verified separately from speed (silent degeneration is the
   worst failure mode);
5. wrong conclusions are not erased but corrected with a marker (RUN §5
   «ПЕРЕСМОТР» / "REVISION").

## Old paths → new (restructuring 2026-12-15)

Before 2026-12-15 everything sat in the repository root. RUN files and the
wiki are historical records: the paths inside them are kept **as they were**.
For navigation — the table:

| Was (root) | Now |
|---|---|
| `wiki.md`, `FINAL-TABLE.md`, `SOTA-2026-12.md`, `ACTION-NEEDED.md` | `docs/` |
| `RUN-*.sh` (8 files) | `protocols/` |
| `serve-*.sh` (5 files) | `scripts/serve/` |
| `rad-bench.py`, `rad-coherence.py`, `evict-model-cache.py` etc. | `scripts/tools/` |
| `bench-*.json` (30) | `data/bench/` |
| `*.log` (70) | `data/logs/` |
| `rebench-20261206/` | `data/rebench-20261206/` |
| `mover-filetier-2.8.0-local.patch` | `patches/` |

Tools were updated in sync: `rad-bench.py` writes JSON to `data/bench/`,
serve scripts call evict at the new path.

## Launching the champion

```sh
# Radiance from source (no AppImage):
git clone https://codeberg.org/StillDeadcode/radiance && cd radiance && ./build.sh
# champion container: davetha/Qwen4-35B-A3B-Radiance-IQ3R-V4-DFlash2 (36.10 GiB, sha256 verified, RUN §5)
# launch from this repository's root (port 8081, spec 7, ctx 262144):
./scripts/serve/serve-qwen4-rad.sh
# wait for "server: listening" in the log (~40 s warm, up to 4 min cold)
# sanity measurement:
python3 scripts/tools/rad-bench.py 8081 qwen4 empty sanity
```

## Publication policy

Identifier anonymization is upheld: no domains, IP addresses, email addresses,
hostnames or personal paths are recorded — paths use `$HOME`/`~` or
`/home/user` placeholders. Hardware details (chips, capacities, device class)
are kept — they are the technical substance of the research.

One exception, by the owner's decision (2026-12-15): the handle **Rilore** is
allowed in attribution (journal owner) and in session correspondence. The
policy applies to all new entries.

## License

Content — [CC-BY-4.0](LICENSE). Model containers and the Radiance source code
belong to their respective rights holders (Apache-2.0 and the upstream
license).