#!/usr/bin/env python3
"""rad-bench.py — честный bench Radiance: tg (decode), pp (prefill), ttft.

Usage: rad-bench.py <port> <model> <empty|depth|pp> <tag> [depth_tokens]

empty : короткий промпт, max_tokens=256, stream → tg = (n-1)/(t_last-t_first)
depth : длинный промпт (~depth_tokens), max_tokens=1 → pp = prompt_tokens/ttft
pp    : то же, что depth, но промпт фиксированный 741 токен (сверка с RUN §5b)

Метрики печатаются одной строкой + сохраняется JSON в data/bench/bench-<tag>.json
"""
import json, os, sys, time, urllib.request

port = sys.argv[1] if len(sys.argv) > 1 else "8081"
model = sys.argv[2] if len(sys.argv) > 2 else "qwen4"
mode = sys.argv[3] if len(sys.argv) > 3 else "empty"
tag = sys.argv[4] if len(sys.argv) > 4 else "run"
depth = int(sys.argv[5]) if len(sys.argv) > 5 else 112000

BASE = f"http://127.0.0.1:{port}"


def post(path, body, stream=False, timeout=1800):
    req = urllib.request.Request(BASE + path, data=json.dumps(body).encode(),
                                 headers={"Content-Type": "application/json"})
    return urllib.request.urlopen(req, timeout=timeout)


def chat_stream(prompt, max_tokens, temperature=0.0):
    body = {"model": model, "messages": [{"role": "user", "content": prompt}],
            "max_tokens": max_tokens, "temperature": temperature, "stream": True,
            "stream_options": {"include_usage": True}}
    t0 = time.time()
    first = None
    last = None
    n = 0
    with post("/v1/chat/completions", body, stream=True) as r:
        for raw in r:
            line = raw.decode("utf-8", "replace").strip()
            if not line.startswith("data:"):
                continue
            payload = line[5:].strip()
            if payload == "[DONE]":
                break
            try:
                d = json.loads(payload)
            except json.JSONDecodeError:
                continue
            if d.get("usage"):
                n = d["usage"].get("completion_tokens", n)
            ch = (d.get("choices") or [{}])[0]
            delta = ch.get("delta") or {}
            if delta.get("content") or delta.get("reasoning_content"):
                now = time.time()
                if first is None:
                    first = now
                last = now
    t_end = time.time()
    return {"ttft": (first - t0) if first else None,
            "tg": ((n - 1) / (last - first)) if (first and last and n > 1) else None,
            "tokens": n, "wall": t_end - t0}


def chat_once(prompt, max_tokens, temperature=0.0):
    body = {"model": model, "messages": [{"role": "user", "content": prompt}],
            "max_tokens": max_tokens, "temperature": temperature, "stream": False}
    t0 = time.time()
    with post("/v1/chat/completions", body) as r:
        d = json.loads(r.read())
    dt = time.time() - t0
    u = d.get("usage", {})
    return {"ttft": dt, "prompt_tokens": u.get("prompt_tokens"),
            "completion_tokens": u.get("completion_tokens"), "finish": d["choices"][0].get("finish_reason")}


def filler_tokens(target):
    """Промпт из ~target токенов: повторы осмысленного текста (детокенизатор не важен)."""
    unit = ("The quick brown fox jumps over the lazy dog. "
            "Radiance serves Qwen4 on a Ryzen AI 7 350 with the 860M gfx1152. ")
    approx = max(1, target // 39)   # ~39 токенов на unit (замерено: 52 units → 2051 tok)
    return unit * approx


out = {"tag": tag, "mode": mode, "model": model, "port": port}

if mode == "empty":
    # Промпт, который гарантированно выбивает max_tokens=256 (иначе 20-25 токенов и tg шумит).
    r = chat_stream("Write an essay of at least 500 words about why the sky is blue. "
                    "Do not stop early.", 256)
    out.update(r)
    print(f"tg={r['tg']:.2f} tok/s  ttft={r['ttft']:.2f}s  tokens={r['tokens']}  wall={r['wall']:.1f}s")
elif mode == "depth":
    # tg при глубоком контексте: длинный промпт + стрим 256 токенов.
    prompt = filler_tokens(depth)
    r = chat_stream(prompt, 256)
    out.update(r)
    if r.get("tg"):
        print(f"tg@{depth//1000}k={r['tg']:.2f} tok/s  ttft={r['ttft']:.2f}s  tokens={r['tokens']}  wall={r['wall']:.1f}s")
    else:
        print("bad run:", r)
elif mode == "pp":
    prompt = filler_tokens(741)
    r = chat_once(prompt, 1)
    out.update(r)
    if r.get("prompt_tokens"):
        out["pp"] = r["prompt_tokens"] / r["ttft"] if r["ttft"] else None
        print(f"pp={out['pp']:.1f} tok/s  prompt={r['prompt_tokens']}  ttft={r['ttft']:.2f}s  finish={r['finish']}")
    else:
        print("no usage:", r)

with urllib.request.urlopen(BASE + "/stats", timeout=10) as r:
    st = json.loads(r.read())
out["stats"] = {k: st.get(k) for k in ("tps", "kv_tokens_used", "kv_tokens_cached", "age_s")
                if k in st}
link = st.get("link") or {}
out["ssd_reads"] = link.get("ssd_reads")
print("stats:", json.dumps(out["stats"]), "ssd_reads:", out["ssd_reads"])

repo_root = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
path = os.path.join(repo_root, "data", "bench", f"bench-{tag}.json")
with open(path, "w") as f:
    json.dump(out, f, indent=1, ensure_ascii=False)
print("saved:", path)
