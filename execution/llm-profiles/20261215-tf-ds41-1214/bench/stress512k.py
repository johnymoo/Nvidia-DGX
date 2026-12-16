#!/usr/bin/env python3
"""N concurrent long-context streams (default 4 x ~500K tokens, unique prompts, no cache reuse) against an
OpenAI-compatible TensorFold endpoint; samples MemAvailable on both Sparks every second over ssh.
usage: stress512k.py --url http://192.168.88.181:8890 --label X [--streams 4] [--tokens 500000] [--max-tokens 512]
       [--head gb10] [--worker-via 'gb10 ssh -o BatchMode=yes admin@192.168.192.198'] [--stagger 0]
"""
import argparse, json, os, subprocess, sys, threading, time, urllib.request
sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "tools-v1214"))
import bench  # prose(), TOK_PER_SIZE
MARKERS = ("<\uff5cbegin\u2581of\u2581sentence\uff5c>", "<\uff5cend\u2581of\u2581sentence\uff5c>", "begin\u2581of\u2581sentence",
           "end\u2581of\u2581sentence", "begin_of_sentence", "end_of_sentence")

def scan(text):
    """Control-marker counts and a repetition score (share of repeated 40-char windows, step 20)."""
    marks = {m: text.count(m) for m in MARKERS if text.count(m)}
    w = [text[i:i + 40] for i in range(0, max(len(text) - 40, 0), 20)]
    rep = round(1 - len(set(w)) / len(w), 3) if len(w) >= 20 else 0.0
    return {"chars": len(text), "markers": marks, "repeat_ratio": rep}
OPENER = urllib.request.build_opener(urllib.request.ProxyHandler({}))

def sampler(cmd, out, stop):
    # remote loop prints "epoch MemAvailable_kB" every second; we stop it by killing the ssh
    loop = "while :; do echo $(date +%s.%N) $(awk '/^MemAvailable:/{print $2}' /proc/meminfo); sleep 1; done"
    if len(cmd) > 4:  # nested ssh (head -> worker): quote the loop once more for the inner shell
        loop = "'" + loop.replace("'", "'\\''") + "'"
    p = subprocess.Popen(cmd + [loop], stdout=subprocess.PIPE, text=True)
    for line in p.stdout:
        t, kb = line.split()
        out.append((float(t), int(kb) / 1048576))
        if stop.is_set(): break
    p.kill()

def stream(i, a, res, t_start):
    words = int(a.tokens / bench.TOK_PER_SIZE)
    text = bench.prose(words, f"stress-{a.label}-{i}-{a.salt}") + ("\n\n" + a.suffix if a.suffix else "\n\nSummarize the text above in three sentences.")
    extra = {"reasoning_effort": a.effort} if a.thinking and a.effort else {}
    body = json.dumps({"model": a.model, "stream": True, "max_tokens": a.max_tokens, "temperature": a.temperature,
                       "chat_template_kwargs": {"enable_thinking": bool(a.thinking)}, **extra,
                       "stream_options": {"include_usage": True},
                       "messages": [{"role": "user", "content": text}]}).encode()
    time.sleep(i * a.stagger)
    r = {"stream": i, "sent": time.time() - t_start}
    try:
        req = urllib.request.Request(a.url + "/v1/chat/completions", body, {"Content-Type": "application/json"})
        with OPENER.open(req, timeout=7200) as f:
            first = None; n = 0; usage = None; content = []; reasoning = []
            for raw in f:
                line = raw.decode().strip()
                if not line.startswith("data:") or line == "data: [DONE]": continue
                d = json.loads(line[5:])
                if d.get("usage"): usage = d["usage"]
                for c in d.get("choices", []):
                    if c.get("delta", {}).get("content"): content.append(c["delta"]["content"])
                    if c.get("delta", {}).get("reasoning_content"): reasoning.append(c["delta"]["reasoning_content"])
                    if c.get("finish_reason"): r["finish"] = c["finish_reason"]
                    if c.get("delta", {}).get("content") or c.get("delta", {}).get("reasoning_content"):
                        if first is None: first = time.time()
                        n += 1
            end = time.time()
        r.update(status=200, ttft_s=round(first - t_start - r["sent"], 2) if first else None,
                 decode_tok_s=round((usage or {}).get("completion_tokens", n) / (end - first), 2) if first and end > first else None,
                 prompt_tokens=(usage or {}).get("prompt_tokens"), completion_tokens=(usage or {}).get("completion_tokens"),
                 cached=((usage or {}).get("prompt_tokens_details") or {}).get("cached_tokens"),
                 first_at=round(first - t_start, 2) if first else None, end_at=round(end - t_start, 2),
                 content_scan=scan("".join(content)), reasoning_scan=scan("".join(reasoning)))
        r["output_ok"] = not r["content_scan"]["markers"] and not r["reasoning_scan"]["markers"] and r["content_scan"]["repeat_ratio"] < 0.5
    except urllib.error.HTTPError as e:
        r.update(status=e.code, error=e.read().decode()[:300], end_at=round(time.time() - t_start, 2))
    except Exception as e:
        r.update(status="EXC", error=repr(e)[:300], end_at=round(time.time() - t_start, 2))
    res[i] = r

ap = argparse.ArgumentParser()
ap.add_argument("--url", required=True); ap.add_argument("--label", required=True)
ap.add_argument("--model", default="DeepSeek-V4.1-Flash-1214"); ap.add_argument("--streams", type=int, default=4)
ap.add_argument("--tokens", type=int, default=500000); ap.add_argument("--max-tokens", type=int, default=512)
ap.add_argument("--stagger", type=float, default=0); ap.add_argument("--salt", default=str(int(time.time())))
ap.add_argument("--thinking", action="store_true"); ap.add_argument("--effort", default="")
ap.add_argument("--temperature", type=float, default=0.7); ap.add_argument("--suffix", default="")
ap.add_argument("--head", default="gb10"); ap.add_argument("--worker-via", default="gb10 ssh -o BatchMode=yes admin@192.168.192.198")
a = ap.parse_args()
stop = threading.Event(); mh, mw = [], []
ths = [threading.Thread(target=sampler, args=(["ssh", "-o", "BatchMode=yes", a.head], mh, stop), daemon=True),
       threading.Thread(target=sampler, args=(["ssh", "-o", "BatchMode=yes"] + a.worker_via.split(), mw, stop), daemon=True)]
for t in ths: t.start()
time.sleep(3)
t0 = time.time(); res = [None] * a.streams
ws = [threading.Thread(target=stream, args=(i, a, res, t0)) for i in range(a.streams)]
for w in ws: w.start()
for w in ws: w.join()
time.sleep(3); stop.set()
dur = time.time() - t0
def mn(xs): return round(min(v for _, v in xs), 2) if xs else None
ok = [r for r in res if r.get("status") == 200]
doc = {"label": a.label, "url": a.url, "streams": a.streams, "tokens": a.tokens, "max_tokens": a.max_tokens,
       "duration_s": round(dur, 1), "ok": len(ok), "output_ok": sum(1 for r in ok if r.get("output_ok")), "results": res,
       "min_mem_avail_gib": {"head": mn(mh), "worker": mn(mw)},
       "start_mem_avail_gib": {"head": round(mh[0][1], 2) if mh else None, "worker": round(mw[0][1], 2) if mw else None},
       "mem_trace": {"head": [(round(t - t0, 1), round(v, 2)) for t, v in mh], "worker": [(round(t - t0, 1), round(v, 2)) for t, v in mw]}}
json.dump(doc, open(f"{os.path.dirname(os.path.abspath(__file__))}/stress-{a.label}.json", "w"))
print(json.dumps({k: doc[k] for k in ("label", "streams", "duration_s", "ok", "output_ok", "min_mem_avail_gib", "start_mem_avail_gib")}))
for r in res: print(" ", json.dumps(r))
