#!/usr/bin/env python3
"""Decode-during-prefill overlap stall probe (P1: MNBT A/B).
Each round: fire a ~48k-token prefill-heavy request, and concurrently stream a
small 300-token decode; measure the small request's generated tok/s while the
prefill is in flight. Usage: probe_overlap_stall.py BASE MODEL OUT ROUNDS
"""
import json, sys, time, urllib.request

BASE, MODEL, OUT, ROUNDS = sys.argv[1], sys.argv[2], sys.argv[3], int(sys.argv[4] if len(sys.argv) > 4 else 3)
FILLER = ("telemetry batch adapter backoff checksum envelope flush "
          "ingest notify billing cart item route v7 ") * 4600  # ~120KB ≈ 48k tok

def chat(payload, stream=False, timeout=600):
    req = urllib.request.Request(BASE + "/chat/completions",
                                 data=json.dumps(payload).encode(),
                                 headers={"Content-Type": "application/json"})
    return urllib.request.urlopen(req, timeout=timeout)

results = []
for rnd in range(ROUNDS):
    pre = {"model": MODEL, "messages": [{"role": "user", "content": FILLER + f" salt-{rnd}"}],
           "max_tokens": 2, "chat_template_kwargs": {"enable_thinking": False}}
    dec = {"model": MODEL, "messages": [{"role": "user", "content": "Count from 1 to 200 slowly, one number per line."}],
           "max_tokens": 300, "stream": True, "temperature": 0,
           "chat_template_kwargs": {"enable_thinking": False}}
    t0 = time.time()
    pre_fut = chat(pre)
    chunks = []
    resp = chat(dec, stream=True)
    pre_done = None
    for line in resp:
        if pre_done is None:
            try:
                pre_fut.read(1)
                pre_done = time.time()  # prefill finished (first byte of its body)
            except Exception:
                pass
        if line.startswith(b"data: ") and b"[DONE]" not in line:
            chunks.append(time.time())
    resp.close(); pre_fut.close()
    # decode rate strictly inside the overlap window = from 2nd chunk to last chunk
    if len(chunks) > 3:
        span = chunks[-1] - chunks[1]
        rate_in_window = (len(chunks) - 2) / span if span > 0 else 0
        gaps = [chunks[i+1]-chunks[i] for i in range(1, len(chunks)-1)]
        gaps.sort()
        results.append({"round": rnd, "chunks": len(chunks), "overlap_rate_tok_s": round(rate_in_window, 1),
                        "chunk_gap_p50_s": round(gaps[len(gaps)//2], 3), "chunk_gap_max_s": round(gaps[-1], 2),
                        "prefill_done_s": round(pre_done - t0, 1) if pre_done else None})
    time.sleep(3)

json.dump({"base": BASE, "rounds": results}, open(OUT, "w"), indent=1)
rates = [r["overlap_rate_tok_s"] for r in results]
gaps = sorted(r["chunk_gap_p50_s"] for r in results)
print("overlap decode rate per round:", rates, "| median:", sorted(rates)[len(rates)//2])
print("chunk gap p50 per round:", gaps)
