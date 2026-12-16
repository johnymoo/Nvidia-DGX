import json, urllib.request

def post(pl):
    return urllib.request.urlopen(urllib.request.Request(
        "http://127.0.0.1:8890/v1/chat/completions",
        data=json.dumps(pl).encode(), headers={"Content-Type": "application/json"}), timeout=180)

msgs = [{"role": "user", "content": "Reply with exactly: OK. Context: " + ("alpha bravo charlie delta echo foxtrot golf hotel " * 40)}]
pl = {"model": "x", "messages": msgs, "max_tokens": 300, "stream": True,
      "stream_options": {"include_usage": True}}
results = []
for attempt in ("first", "replay"):
    with post(pl) as r:
        for raw in r:
            line = raw.decode().strip()
            if not line.startswith("data:"):
                continue
            body = line[5:].strip()
            if body == "[DONE]":
                break
            j = json.loads(body)
            if j.get("choices") == [] and "usage" in j:
                u = j["usage"]
                c = u["prompt_tokens_details"]["cached_tokens"]
                results.append(c)
                print("  %s: choices=[] usage chunk, pt=%d, cached=%d" % (attempt, u["prompt_tokens"], c))
print("P1-LONG", "PASS" if len(results) == 2 and results[1] > 0 else "FAIL")
