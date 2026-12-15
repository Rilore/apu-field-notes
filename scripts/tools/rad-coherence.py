#!/usr/bin/env python3
"""rad-coherence.py — живой тест связности: реальная генерация, не «ок».

Usage: rad-coherence.py [port] [model] [max_tokens] [effort]
  effort: none|minimal|low|high|xhigh (по умолчанию none — без thinking)

Три реальных промпта (русский объяснение, haiku, Python-функция). Печатает
tps, finish_reason, слова, деген-метрику (повтор 12-грамм) и текст.
SUSPECT, если finish не stop, слов < 10, repeat12 > 0.5 или tps < 3.
"""
import json, sys, time, urllib.request
from collections import Counter

port = sys.argv[1] if len(sys.argv) > 1 else "8081"
model = sys.argv[2] if len(sys.argv) > 2 else "qwen4"
max_tokens = int(sys.argv[3]) if len(sys.argv) > 3 else 1024
effort = sys.argv[4] if len(sys.argv) > 4 else "none"

PROMPTS = [
    "Объясни по-русски в 3-4 предложениях, почему небо голубое.",
    "Write a short haiku about winter in English.",
    "Напиши функцию на Python, которая считает факториал итеративно, с комментарием.",
]


def chat(prompt):
    body = {"model": model, "messages": [{"role": "user", "content": prompt}],
            "max_tokens": max_tokens, "temperature": 0.7, "stream": False}
    if effort != "none":
        body["reasoning_effort"] = effort
    req = urllib.request.Request(f"http://127.0.0.1:{port}/v1/chat/completions",
                                 data=json.dumps(body).encode(),
                                 headers={"Content-Type": "application/json"})
    t0 = time.time()
    with urllib.request.urlopen(req, timeout=600) as r:
        d = json.loads(r.read())
    return d, time.time() - t0


def repeat_score(text, n=12):
    words = text.split()
    if len(words) <= n:
        return 0.0
    grams = [tuple(words[i:i + n]) for i in range(len(words) - n + 1)]
    c = Counter(grams)
    dup = sum(v - 1 for v in c.values() if v > 1)
    return dup / max(1, len(grams))


ok_all = True
for p in PROMPTS:
    d, dt = chat(p)
    ch = d["choices"][0]
    m = ch["message"]
    text = m.get("content") or ""
    fr = ch.get("finish_reason")
    u = d.get("usage", {})
    ct = u.get("completion_tokens", 0)
    rt = (u.get("completion_tokens_details") or {}).get("reasoning_tokens", 0)
    tps = ct / dt if dt > 0 else 0
    rs = repeat_score(text)
    words = len(text.split())
    verdict = "OK"
    if fr != "stop" or words < 10 or rs > 0.5 or tps < 3:
        verdict = "SUSPECT"
        ok_all = False
    print(f"[{verdict}] tps={tps:.1f} finish={fr} words={words} tok={ct} reasoning={rt} repeat12={rs:.2f}")
    print(f"  prompt: {p}")
    print("  answer: " + (text[:400].replace("\n", " ") if text else "(EMPTY)"))
    print()

print("ALL OK" if ok_all else "SOME SUSPECT")
sys.exit(0 if ok_all else 1)
