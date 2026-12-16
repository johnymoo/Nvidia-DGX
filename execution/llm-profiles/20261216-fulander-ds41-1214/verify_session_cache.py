#!/usr/bin/env python3
"""Validate multi-turn prefix-cache resume on fulander's DS 1214 stack (SESSION_SLOTS=1).

Runs against the head's OpenAI endpoint (default http://127.0.0.1:8890/v1).
Sends 3 sequential turns over a stable ~6-8K-token document prefix, then a
4-way concurrent batch, and checks cached_tokens / TTFT from the engine's own
usage + tensorfold telemetry. Never prints credentials.
"""
import concurrent.futures
import json
import sys
import time
import urllib.request

BASE = sys.argv[1] if len(sys.argv) > 1 else "http://127.0.0.1:8890/v1"
MODEL = "DeepSeek-V4.1-Flash-1214"


def chat(messages, max_tokens=256, thinking_budget=64):
    body = {
        "model": MODEL,
        "messages": messages,
        "temperature": 0,
        "max_tokens": max_tokens,
        "thinking_budget": thinking_budget,
    }
    req = urllib.request.Request(
        BASE + "/chat/completions",
        data=json.dumps(body).encode(),
        headers={"content-type": "application/json"},
    )
    t0 = time.monotonic()
    with urllib.request.urlopen(req, timeout=300) as r:
        d = json.loads(r.read())
    wall = time.monotonic() - t0
    u = d.get("usage", {})
    tf = d.get("tensorfold", {})
    cached = (u.get("prompt_tokens_details") or {}).get("cached_tokens", 0)
    return {
        "content": (d["choices"][0]["message"].get("content") or "").strip(),
        "finish": d["choices"][0].get("finish_reason"),
        "prompt": u.get("prompt_tokens", 0),
        "cached": cached,
        "completion": u.get("completion_tokens", 0),
        "ttft": tf.get("ttft_s", tf.get("time_to_first_token")),
        "tok_s": tf.get("tokens_per_second"),
        "wall": round(wall, 2),
    }


# ~7K-token deterministic document with unique anchors near the beginning, middle, and end.
para = (
    "Distributed inference note {i}: tensor parallelism splits matrix multiplications across ranks; "
    "the KV cache stores compressed latent vectors; RDMA transfers use queue pairs and memory regions; "
    "prefix caching reuses previously computed prompt states when the token sequence matches exactly; "
    "speculative decoding verifies drafted tokens in a single target-model pass. "
)
doc = "\n".join(para.format(i=i) for i in range(1, 260))
sys_msg = {"role": "system", "content": "You are a concise assistant. Answer each question in one short sentence."}
q1 = {"role": "user", "content": doc + "\n\nQuestion 1: What does RDMA use to transfer data? Answer briefly."}
r1 = chat([sys_msg, q1])
print("TURN 1 (cold):", json.dumps(r1, ensure_ascii=False))

a1 = {"role": "assistant", "content": r1["content"]}
q2 = {"role": "user", "content": "Question 2: What does prefix caching reuse? Answer briefly."}
r2 = chat([sys_msg, q1, a1, q2])
print("TURN 2 (resume):", json.dumps(r2, ensure_ascii=False))

a2 = {"role": "assistant", "content": r2["content"]}
q3 = {"role": "user", "content": "Question 3: How are drafted tokens checked? Answer briefly."}
r3 = chat([sys_msg, q1, a1, q2, a2, q3])
print("TURN 3 (resume):", json.dumps(r3, ensure_ascii=False))

failures = []
if r1["cached"] != 0:
    print("WARN: turn 1 reported cached>0 (document may have matched an earlier identical run)")
if r2["cached"] < int(r1["prompt"] * 0.5):
    failures.append(f"turn 2 cached={r2['cached']} < 50% of turn 1 prompt={r1['prompt']}")
if r3["cached"] <= r2["cached"]:
    failures.append(f"turn 3 cached={r3['cached']} did not grow beyond turn 2 cached={r2['cached']}")
if r1["ttft"] and r2["ttft"] and r2["cached"] > 1000 and r2["ttft"] >= r1["ttft"]:
    failures.append(f"turn 2 ttft={r2['ttft']} not faster than cold ttft={r1['ttft']}")


def worker(i):
    m = [{"role": "user", "content": f"Count from {i*5+1} to {i*5+5}, comma separated."}]
    return i, chat(m, max_tokens=128, thinking_budget=32)


t0 = time.monotonic()
with concurrent.futures.ThreadPoolExecutor(max_workers=4) as ex:
    rows = sorted(ex.map(worker, range(4)))
for i, r in rows:
    print(f"CONC {i}:", json.dumps({k: r[k] for k in ("finish", "prompt", "cached", "completion", "ttft", "wall")}))
    if r["finish"] != "stop":
        failures.append(f"concurrent stream {i} finish={r['finish']}")
print(f"CONC wall={time.monotonic()-t0:.2f}s")

if failures:
    print("FAIL:", "; ".join(failures))
    sys.exit(1)
print("PASS: multi-turn prefix cache resumed across slots and 4-way concurrency passed")
