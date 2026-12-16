#!/usr/bin/env python3
"""Long-context memory-headroom + cache-resume + worker-vision probe for fulander DS 1214.

Runs on fulander-gb10-header against http://127.0.0.1:8890/v1.
1. Samples host MemAvailable every 1s in a background thread.
2. Sends a long (~150K-token) document cold, then resumes it on turn 2.
3. Sends a tiny 64x64 red PNG to verify the worker-hosted vision sidecar.
"""
import base64
import json
import struct
import sys
import threading
import time
import urllib.request
import zlib

BASE = sys.argv[1] if len(sys.argv) > 1 else "http://127.0.0.1:8890/v1"
MODEL = "DeepSeek-V4.1-Flash-1214"
PARAS = int(sys.argv[2]) if len(sys.argv) > 2 else 2400  # ~150K tokens

min_avail = [1e9]
stop_flag = threading.Event()


def mem_sampler():
    while not stop_flag.is_set():
        with open("/proc/meminfo") as f:
            for line in f:
                if line.startswith("MemAvailable:"):
                    gib = int(line.split()[1]) / 1048576.0
                    if gib < min_avail[0]:
                        min_avail[0] = gib
                    break
        stop_flag.wait(1.0)


def chat(messages, max_tokens=256, thinking_budget=96, timeout=600):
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
    with urllib.request.urlopen(req, timeout=timeout) as r:
        d = json.loads(r.read())
    wall = time.monotonic() - t0
    u = d.get("usage", {})
    tf = d.get("tensorfold", {})
    return {
        "content": (d["choices"][0]["message"].get("content") or "").strip(),
        "finish": d["choices"][0].get("finish_reason"),
        "prompt": u.get("prompt_tokens", 0),
        "cached": (u.get("prompt_tokens_details") or {}).get("cached_tokens", 0),
        "completion": u.get("completion_tokens", 0),
        "ttft": tf.get("ttft_s", tf.get("time_to_first_token")),
        "tok_s": tf.get("tokens_per_second"),
        "wall": round(wall, 2),
    }


def red_png_b64(size=64):
    def chunk(tag, data):
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data) & 0xFFFFFFFF)
    raw = b"".join(b"\x00" + b"\xff\x00\x00" * size for _ in range(size))
    png = (
        b"\x89PNG\r\n\x1a\n"
        + chunk(b"IHDR", struct.pack(">IIBBBBB", size, size, 8, 2, 0, 0, 0))
        + chunk(b"IDAT", zlib.compress(raw, 9))
        + chunk(b"IEND", b"")
    )
    return base64.b64encode(png).decode()


th = threading.Thread(target=mem_sampler, daemon=True)
th.start()

para = (
    "Engineering log entry {i}: unified memory on DGX Spark is shared between CPU and GPU allocations; "
    "keeping resident session buffers bounded prevents host memory exhaustion during long-context prefill; "
    "evicted conversation states are written to local NVMe and restored on demand without recomputing tokens. "
)
doc = "\n".join(para.format(i=i) for i in range(1, PARAS + 1))
sys_msg = {"role": "system", "content": "Answer each question in one short sentence."}
q1 = {"role": "user", "content": doc + "\n\nQuestion 1: Where are evicted conversation states written? Answer briefly."}
r1 = chat([sys_msg, q1], thinking_budget=128)
print("LONG TURN 1 (cold):", json.dumps(r1, ensure_ascii=False), f"min_MemAvailable={min_avail[0]:.2f} GiB", flush=True)

a1 = {"role": "assistant", "content": r1["content"]}
q2 = {"role": "user", "content": "Question 2: What shared resource do CPU and GPU use on DGX Spark? Answer briefly."}
r2 = chat([sys_msg, q1, a1, q2], thinking_budget=128)
print("LONG TURN 2 (resume):", json.dumps(r2, ensure_ascii=False), f"min_MemAvailable={min_avail[0]:.2f} GiB", flush=True)

rv = chat([{
    "role": "user",
    "content": [
        {"type": "text", "text": "What solid color fills this image? Answer with one word."},
        {"type": "image_url", "image_url": {"url": "data:image/png;base64," + red_png_b64()}},
    ],
}], max_tokens=128, thinking_budget=64)
print("VISION (worker sidecar):", json.dumps(rv, ensure_ascii=False), flush=True)

stop_flag.set()
th.join(timeout=2)
print(f"SUMMARY: min_MemAvailable={min_avail[0]:.2f} GiB", flush=True)

errors = []
if r1["prompt"] < 100000:
    errors.append(f"long prompt too small: {r1['prompt']}")
if r2["cached"] < int(r1["prompt"] * 0.8):
    errors.append(f"long resume cached={r2['cached']} < 80% of {r1['prompt']}")
if min_avail[0] < 2.8:
    errors.append(f"min_MemAvailable={min_avail[0]:.2f} GiB too close to 2.0 GiB memguard floor")
if "red" not in rv["content"].lower():
    errors.append(f"vision answer unexpected: {rv['content']!r}")
if errors:
    print("FAIL:", "; ".join(errors))
    sys.exit(1)
print("PASS: long-context memory headroom, prefix resume, and worker vision all healthy")
