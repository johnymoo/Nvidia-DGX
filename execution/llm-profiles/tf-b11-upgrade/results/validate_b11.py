#!/usr/bin/env python3
"""b11 upgrade functional validation against 127.0.0.1:8890 (run on gb10)."""
import base64
import io
import json
import time
import urllib.request

BASE = "http://127.0.0.1:8890"
MODEL = "GLM-5.3-Flash-EXL3"
results = []


def call(payload, timeout=180):
    req = urllib.request.Request(
        BASE + "/v1/chat/completions",
        data=json.dumps(payload).encode(),
        headers={"Content-Type": "application/json"},
    )
    t0 = time.time()
    with urllib.request.urlopen(req, timeout=timeout) as r:
        body = json.loads(r.read())
    return body, time.time() - t0


def check(name, ok, detail=""):
    results.append((name, ok, detail))
    print(("PASS " if ok else "FAIL ") + name + (" | " + detail if detail else ""))


# 1. json_schema structured output (thinking off for speed)
schema = {
    "type": "object",
    "properties": {"name": {"type": "string"}, "age": {"type": "integer"},
                    "city": {"type": "string"}},
    "required": ["name", "age", "city"],
    "additionalProperties": False,
}
try:
    body, dt = call({
        "model": MODEL, "max_tokens": 200, "reasoning_effort": "none",
        "messages": [{"role": "user", "content": "Introduce the fictional detective Vera Lane: name, age, city."}],
        "response_format": {"type": "json_schema", "json_schema": {"name": "person", "schema": schema}},
    })
    text = body["choices"][0]["message"]["content"]
    obj = json.loads(text)
    ok = (isinstance(obj, dict) and isinstance(obj.get("age"), int)
          and all(k in obj for k in ("name", "age", "city")) and set(obj) <= {"name", "age", "city"})
    check("structured json_schema", ok, f"{dt:.1f}s {text[:120]}")
except Exception as e:
    check("structured json_schema", False, repr(e)[:200])

# 2. json_object
try:
    body, dt = call({
        "model": MODEL, "max_tokens": 150, "reasoning_effort": "none",
        "messages": [{"role": "user", "content": 'Return a JSON object {"ok": true, "n": 3}.'}],
        "response_format": {"type": "json_object"},
    })
    obj = json.loads(body["choices"][0]["message"]["content"])
    check("structured json_object", isinstance(obj, dict), json.dumps(obj)[:120])
except Exception as e:
    check("structured json_object", False, repr(e)[:200])

# 3. unconstrained request unchanged (no response_format)
try:
    body, dt = call({
        "model": MODEL, "max_tokens": 60, "reasoning_effort": "none",
        "messages": [{"role": "user", "content": "Say hello in one short sentence."}],
    })
    txt = body["choices"][0]["message"]["content"]
    check("unconstrained plain", bool(txt.strip()), f"{dt:.1f}s {txt[:80]}")
except Exception as e:
    check("unconstrained plain", False, repr(e)[:200])

TOOLS = [{
    "type": "function",
    "function": {
        "name": "get_weather",
        "description": "Get current weather for a city",
        "parameters": {"type": "object",
                        "properties": {"city": {"type": "string"}},
                        "required": ["city"]},
    },
}]

# 4. normal tool call round
try:
    body, dt = call({
        "model": MODEL, "max_tokens": 400, "reasoning_effort": "low",
        "messages": [{"role": "user", "content": "What is the weather in Tokyo right now? Use the tool."}],
        "tools": TOOLS,
    })
    msg = body["choices"][0]["message"]
    calls = msg.get("tool_calls") or []
    ok = len(calls) >= 1 and calls[0]["function"]["name"] == "get_weather"
    args = json.loads(calls[0]["function"]["arguments"]) if ok else {}
    ok = ok and args.get("city", "").lower() == "tokyo"
    check("tool normal call", ok, json.dumps(args))
    # follow-up: echo assistant message back exactly (content null + reasoning per D1/D3), then tool result
    follow = [
        {"role": "user", "content": "What is the weather in Tokyo right now? Use the tool."},
        {"role": "assistant", "content": msg.get("content"),
         "tool_calls": calls, "reasoning_content": msg.get("reasoning")},
        {"role": "tool", "tool_call_id": calls[0]["id"], "content": '{"temp_c": 21, "cond": "sunny"}'},
    ]
    body2, dt2 = call({"model": MODEL, "max_tokens": 300, "reasoning_effort": "low",
                        "messages": follow, "tools": TOOLS})
    ans = body2["choices"][0]["message"]["content"] or ""
    ok2 = (body2["choices"][0]["message"].get("tool_calls") is None
           and "21" in ans and "None" not in ans.split("<think>")[0])
    check("tool chain w/ null-content echo", ok2, f"{dt2:.1f}s {ans[:100]}")
except Exception as e:
    check("tool normal call", False, repr(e)[:200])

# 5. tool_choice "none" must not call
try:
    body, dt = call({
        "model": MODEL, "max_tokens": 120, "reasoning_effort": "none",
        "messages": [{"role": "user", "content": "What is the weather in Tokyo?"}],
        "tools": TOOLS, "tool_choice": "none",
    })
    check("tool_choice none", not (body["choices"][0]["message"].get("tool_calls")),
          (body["choices"][0]["message"]["content"] or "")[:80])
except Exception as e:
    check("tool_choice none", False, repr(e)[:200])

# 6. effort: high produces reasoning field
try:
    body, dt = call({
        "model": MODEL, "max_tokens": 500, "reasoning_effort": "high",
        "messages": [{"role": "user", "content": "A bat and ball cost $1.10 total. The bat costs $1.00 more than the ball. How much is the ball?"}],
    })
    msg = body["choices"][0]["message"]
    check("effort high reasoning", bool(msg.get("reasoning")), f"{dt:.1f}s ans={msg['content'][:60]}")
except Exception as e:
    check("effort high reasoning", False, repr(e)[:200])

# 7. vision: 64x64 red PNG
try:
    png = base64.b64decode(
        "iVBORw0KGgoAAAANSUhEUgAAAEAAAABACAYAAACqaXHeAAAAKklEQVR4nO3BAQ0AAADCoPdMbQ8H"
        "FAAAAAAAAAAAAAAAAAAAAAAAAADgtxxQAAGGfF9hAAAAAElFTkSuQmCC")
    b64 = base64.b64encode(png).decode()
    body, dt = call({
        "model": MODEL, "max_tokens": 40, "reasoning_effort": "none",
        "messages": [{"role": "user", "content": [
            {"type": "text", "text": "What single color fills this image? One word."},
            {"type": "image_url", "image_url": {"url": "data:image/png;base64," + b64}},
        ]}],
    })
    ans = (body["choices"][0]["message"]["content"] or "").lower()
    check("vision red png", "red" in ans, f"{dt:.1f}s {ans[:60]}")
except Exception as e:
    check("vision red png", False, repr(e)[:200])

n_fail = sum(1 for _, ok, _ in results if not ok)
print(f"\n{len(results) - n_fail}/{len(results)} passed")
