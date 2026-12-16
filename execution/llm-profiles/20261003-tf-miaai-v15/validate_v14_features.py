"""v1.4 feature battery on :8890 — advertised-effect vs measured, one line each."""
import json, time, threading, urllib.request

BASE = "http://127.0.0.1:8890/v1/chat/completions"

def post(payload, stream=False, timeout=600):
    req = urllib.request.Request(BASE, data=json.dumps(payload).encode(),
                                 headers={"Content-Type": "application/json"})
    return urllib.request.urlopen(req, timeout=timeout)

def usage_of(j):
    return j.get("usage", {}).get("prompt_tokens_details", {}).get("cached_tokens", -1), j.get("usage", {})

print("== P1 0069 stream usage chunk (OpenAI choices:[] form) ==")
msgs = [{"role": "user", "content": "Reply with exactly: OK"}]
payload = {"model": "x", "messages": msgs, "max_tokens": 300, "stream": True,
           "stream_options": {"include_usage": True}}
chunks, usage_chunk, done = [], None, False
with post(payload, stream=True) as r:
    for raw in r:
        line = raw.decode().strip()
        if not line.startswith("data:"):
            continue
        body = line[5:].strip()
        if body == "[DONE]":
            done = True
            break
        j = json.loads(body)
        chunks.append(j)
        if j.get("choices") == [] and "usage" in j:
            usage_chunk = j
ok = usage_chunk is not None and done
cached = usage_chunk["usage"].get("prompt_tokens_details", {}).get("cached_tokens", -1) if usage_chunk else -1
print(f"  usage-only chunk present={ok} (choices=[] + usage before [DONE]), cached_tokens={cached}")
# replay for cache
with post(payload, stream=True) as r:
    for raw in r:
        line = raw.decode().strip()
        if not line.startswith("data:"):
            continue
        body = line[5:].strip()
        if body == "[DONE]":
            break
        j = json.loads(body)
        if j.get("choices") == [] and "usage" in j:
            cached2 = j["usage"].get("prompt_tokens_details", {}).get("cached_tokens", -1)
print(f"  replay cached_tokens={cached2}  -> {'PASS' if cached2 and cached2 > 0 else 'CHECK'}")

print("== P2 0060 keep-thinking (earlier turns' reasoning stays) ==")
q = [{"role": "user", "content": "What is 17*23? Think it through, then answer with just the number."}]
def pt(pl):
    with post(pl) as r:
        j = json.loads(r.read())
        return j["usage"]["prompt_tokens"], j
t0, j1 = pt({"model": "x", "messages": q, "max_tokens": 4000})
reason_len = len(j1["choices"][0]["message"].get("reasoning_content") or "")
msgs_keep = q + [{"role": "assistant", "content": j1["choices"][0]["message"].get("content", ""),
                  "reasoning_content": j1["choices"][0]["message"].get("reasoning_content")},
                 {"role": "user", "content": "And half of that?"}]
t_keep, _ = pt({"model": "x", "messages": msgs_keep, "max_tokens": 2000})
t_clear, _ = pt({"model": "x", "messages": msgs_keep, "max_tokens": 2000,
                 "chat_template_kwargs": {"clear_thinking": True}})
print(f"  turn1 pt={t0} reasoning_chars={reason_len}")
print(f"  turn2 prompt_tokens: keep={t_keep} vs clear_thinking={t_clear}")
print(f"  -> {'PASS' if t_keep > t_clear else 'FAIL'}: reasoning retained adds {t_keep - t_clear} tokens to the replayed prompt")

print("== P3 0057 chat_template_kwargs.thinking alias ==")
t_think, j_think = pt({"model": "x", "messages": q, "max_tokens": 4000})
t_off, j_off = pt({"model": "x", "messages": q, "max_tokens": 4000,
                   "chat_template_kwargs": {"thinking": {"type": "disabled"}}})
reason_off = len(j_off["choices"][0]["message"].get("reasoning_content") or "")
print(f"  default pt={t_think}, thinking-disabled pt={t_off}, disabled reasoning_chars={reason_off}")
print(f"  -> {'PASS' if t_off < t_think and reason_off == 0 else 'CHECK'}: alias changes rendering (was ignored pre-v1.4)")

print("== P4 0061/0062 smooth streaming: 4 concurrent replies, gap stats ==")
filler = ("The quick brown fox jumps over the lazy dog. " * 40)  # ~1k tokens each, keep decode busy
def stream_gaps(idx, out):
    pl = {"model": "x", "messages": [{"role": "user", "content": "Count from 1 to 60, one number per line." + filler}],
          "max_tokens": 400, "stream": True}
    ts = []
    with post(pl, stream=True) as r:
        for raw in r:
            line = raw.decode().strip()
            if not line.startswith("data:") or line[5:].strip() == "[DONE]":
                continue
            j = json.loads(line[5:].strip())
            if j.get("choices") and j["choices"][0]["delta"].get("content"):
                ts.append(time.monotonic())
    gaps = [b - a for a, b in zip(ts, ts[1:])]
    gaps.sort()
    out[idx] = (len(ts), gaps[len(gaps)//2] * 1000 if gaps else -1,
                gaps[int(len(gaps)*0.9)] * 1000 if gaps else -1, gaps[-1] * 1000 if gaps else -1)
res = {}
ths = [threading.Thread(target=stream_gaps, args=(i, res)) for i in range(4)]
[t.start() for t in ths]; [t.join() for t in ths]
for i, (n, p50, p90, mx) in sorted(res.items()):
    print(f"  reply{i}: events={n} gaps p50={p50:.0f}ms p90={p90:.0f}ms max={mx:.0f}ms")
print("  advertised (v1.4, 4 replies, no fill): p50 40 / p90 58 ms, one reply 16/20; pre-v1.4: p50 107 / p90 128")

print("== P5 0061 fill interference: big prompt prefills while a reply streams ==")
out = {}
def stream_one(out):
    stream_gaps("fillcase", out)
t = threading.Thread(target=stream_one, args=(out,)); t.start()
time.sleep(2.0)
big = [{"role": "user", "content": "Summarize in one word. " + ("alpha bravo charlie delta echo foxtrot golf hotel india juliet kilo lima mike november oscar papa quebec romeo sierra tango uniform victor whiskey xray yankee zulu " * 1500)}]
tf0 = time.monotonic()
with post({"model": "x", "messages": big, "max_tokens": 8}) as r:
    json.loads(r.read())
fill_s = time.monotonic() - tf0
t.join()
n, p50, p90, mx = out["fillcase"]
print(f"  ~25k-token prompt filled in {fill_s:.1f}s while the reply streamed")
print(f"  reply during fill: events={n} gaps p50={p50:.0f}ms p90={p90:.0f}ms max={mx:.0f}ms")
print("  advertised (v1.4): p50 81 / p90 149-150 / max 230-231 ms; pre-v1.4: p50 630 / max 754-818")
