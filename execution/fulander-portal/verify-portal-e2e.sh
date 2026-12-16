#!/usr/bin/env bash
# End-to-end verification of FA-DeepSeek-V4.1-Flash-1214 through vps-tencent-tokyo LLM-Portal.
# Runs on vps-tencent-tokyo; reads LITELLM_MASTER_KEY from ~/docker/LLM-Portal/.env in-memory only.
# Never prints credentials. Sends small bounded requests only.
set -euo pipefail

MODEL="FA-DeepSeek-V4.1-Flash-1214"
UPSTREAM_MODEL="${FULANDER_UPSTREAM_MODEL:-DeepSeek-V4.1-Flash-1214-DERISKED}"
WG_IP="${FULANDER_WG_IP:-10.77.0.17}"

set -a; . "$HOME/docker/LLM-Portal/.env"; set +a
: "${LITELLM_MASTER_KEY:?missing LITELLM_MASTER_KEY}"

pass=0; fail=0
ok()   { echo "PASS: $*"; pass=$((pass+1)); }
bad()  { echo "FAIL: $*"; fail=$((fail+1)); }

echo "== 1. WireGuard tunnel & direct upstream =="
if ping -c 2 -W 3 "$WG_IP" >/dev/null 2>&1; then ok "ping $WG_IP"; else bad "ping $WG_IP"; fi
upstream_id=$(curl -fsS -m 5 "http://$WG_IP:8890/v1/models" | python3 -c 'import json,sys; print(json.load(sys.stdin)["data"][0]["id"])' 2>/dev/null || true)
[[ "$upstream_id" == "$UPSTREAM_MODEL" ]] && ok "upstream /v1/models id=$upstream_id" || bad "upstream /v1/models id=$upstream_id"

echo "== 2. LiteLLM deterministic OpenAI completion (direct :4000) =="
body=$(python3 - "$MODEL" <<'PY'
import json, sys
print(json.dumps({
    "model": sys.argv[1],
    "messages": [{"role": "user", "content": "Reply with exactly: FULANDER_PORTAL_OK"}],
    "temperature": 0,
    "max_tokens": 512,
    "thinking_budget": 128,
}))
PY
)
resp=$(curl -fsS -m 90 -X POST http://127.0.0.1:4000/v1/chat/completions \
  -H "Authorization: Bearer $LITELLM_MASTER_KEY" -H 'content-type: application/json' -d "$body" || true)
echo "$resp" | python3 -c '
import json, sys
try:
    d = json.load(sys.stdin)
    ch = d["choices"][0]
    msg = ch["message"]
    content = (msg.get("content") or "") + (msg.get("reasoning_content") or "")
    u = d.get("usage", {})
    print("  model=%s finish=%s usage=%s" % (d.get("model"), ch.get("finish_reason"), u))
    assert d.get("model") == "'"$MODEL"'", d.get("model")
    assert "FULANDER_PORTAL_OK" in content, content[:200]
except Exception as e:
    print("  parse error:", e); sys.exit(1)
' && ok "LiteLLM direct deterministic completion" || bad "LiteLLM direct completion: $resp"

echo "== 3. Compat OpenAI output guards (:8400 max_tokens=131072 -> cap 65536 + thinking_budget=16384) =="
hdr=$(mktemp); trap 'rm -f "$hdr"' EXIT
body=$(python3 - "$MODEL" <<'PY'
import json, sys
print(json.dumps({
    "model": sys.argv[1],
    "messages": [{"role": "user", "content": "What is 17 + 25? Answer with just the number."}],
    "temperature": 0,
    "max_tokens": 131072,
}))
PY
)
resp=$(curl -fsS -m 90 -D "$hdr" -X POST http://127.0.0.1:8400/v1/chat/completions \
  -H "Authorization: Bearer $LITELLM_MASTER_KEY" -H 'content-type: application/json' -d "$body" || true)
tb=$(awk 'BEGIN{IGNORECASE=1} /^x-portal-thinking-budget:/ {gsub(/\r/,"",$2); print $2}' "$hdr")
echo "  x-portal-thinking-budget=${tb:-<none>}"
[[ "$tb" == "16384" ]] && ok "compat injected thinking_budget=16384" || bad "compat thinking budget header=$tb"
echo "$resp" | python3 -c '
import json, sys
d = json.load(sys.stdin)
txt = (d["choices"][0]["message"].get("content") or "")
assert "42" in txt, txt[:200]
print("  content=%r finish=%s usage=%s" % (txt, d["choices"][0].get("finish_reason"), d.get("usage")))
' && ok "compat OpenAI completion" || bad "compat OpenAI completion: $resp"

echo "== 4. Compat Anthropic /v1/messages (:8400 max_tokens=70000 -> cap 65536 + extra_body.thinking_budget) =="
body=$(python3 - "$MODEL" <<'PY'
import json, sys
print(json.dumps({
    "model": sys.argv[1],
    "messages": [{"role": "user", "content": "What is 9 * 6? Answer with just the number."}],
    "max_tokens": 70000,
}))
PY
)
resp=$(curl -fsS -m 90 -X POST http://127.0.0.1:8400/v1/messages \
  -H "Authorization: Bearer $LITELLM_MASTER_KEY" -H 'anthropic-version: 2023-06-01' \
  -H 'content-type: application/json' -d "$body" || true)
echo "$resp" | python3 -c '
import json, sys
d = json.load(sys.stdin)
txt = "".join(b.get("text","") for b in d.get("content",[]) if b.get("type")=="text")
assert "54" in txt, str(d)[:300]
print("  anthropic text=%r stop=%s usage=%s" % (txt, d.get("stop_reason"), d.get("usage")))
' && ok "compat Anthropic /v1/messages" || bad "compat Anthropic /v1/messages: $resp"

echo "== 5. Public HTTPS edge (https://private-llm.onlyservice.io/v1/chat/completions) =="
body=$(python3 - "$MODEL" <<'PY'
import json, sys
print(json.dumps({
    "model": sys.argv[1],
    "messages": [{"role": "user", "content": "Say OK."}],
    "temperature": 0,
    "max_tokens": 256,
    "chat_template_kwargs": {"enable_thinking": False},
}))
PY
)
code=$(curl -sS -m 60 -o /tmp/fulander-e2e-public.json -w '%{http_code}' -X POST https://private-llm.onlyservice.io/v1/chat/completions \
  -H "Authorization: Bearer $LITELLM_MASTER_KEY" -H 'content-type: application/json' -d "$body" || true)
if [[ "$code" == "200" ]]; then
  python3 -c 'import json; d=json.load(open("/tmp/fulander-e2e-public.json")); print("  public model=", d.get("model"), "usage=", d.get("usage"))'
  ok "public HTTPS edge completion (HTTP 200)"
else
  bad "public HTTPS edge HTTP $code: $(head -c 200 /tmp/fulander-e2e-public.json)"
fi
rm -f /tmp/fulander-e2e-public.json

echo "== 6. Bounded concurrency (4 parallel streams via compat, PARALLEL=4) =="
python3 - "$MODEL" "$LITELLM_MASTER_KEY" <<'PY'
import concurrent.futures, json, time, urllib.request, sys
model, key = sys.argv[1], sys.argv[2]
def one(i):
    t0 = time.monotonic()
    req = urllib.request.Request(
        "http://127.0.0.1:8400/v1/chat/completions",
        data=json.dumps({
            "model": model,
            "messages": [{"role": "user", "content": f"Count from {i*10+1} to {i*10+5}, comma separated."}],
            "temperature": 0, "max_tokens": 1024,
        }).encode(),
        headers={"Authorization": f"Bearer {key}", "content-type": "application/json"},
    )
    with urllib.request.urlopen(req, timeout=120) as r:
        d = json.loads(r.read())
    return i, round(time.monotonic()-t0, 2), d["choices"][0]["finish_reason"], d["usage"]["completion_tokens"]
t0 = time.monotonic()
with concurrent.futures.ThreadPoolExecutor(max_workers=4) as ex:
    for row in sorted(ex.map(one, range(4))):
        print("  stream", row)
print(f"  wall={time.monotonic()-t0:.2f}s")
PY
ok "4-way concurrent requests via compat"

echo "== SUMMARY: pass=$pass fail=$fail =="
(( fail == 0 ))
