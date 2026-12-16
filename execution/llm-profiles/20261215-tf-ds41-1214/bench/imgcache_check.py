#!/usr/bin/env python3
"""Image-aware prompt-cache check (upstream PR #189 / 0081). usage: imgcache_check.py URL MODEL"""
import base64, json, random, struct, sys, time, urllib.request, zlib
URL, MODEL = sys.argv[1].rstrip("/"), sys.argv[2]
OP = urllib.request.build_opener(urllib.request.ProxyHandler({}))
def png(rgb, w=224, h=224):
    raw = b"".join(b"\x00" + bytes(rgb) * w for _ in range(h))
    ch = lambda t, d: struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d) & 0xffffffff)
    p = b"\x89PNG\r\n\x1a\n" + ch(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0)) + ch(b"IDAT", zlib.compress(raw)) + ch(b"IEND", b"")
    return {"type": "image_url", "image_url": {"url": "data:image/png;base64," + base64.b64encode(p).decode()}}
RED, BLUE, GREEN = png((220, 20, 20)), png((20, 40, 220)), png((20, 200, 40))
salt = str(int(time.time()))
rnd = random.Random(salt)
code = "".join(rnd.choice("ABCDEFGHJKLMNPQRSTUVWXYZ23456789") for _ in range(8))
rows = [f"| {i:05d} | item-{rnd.randrange(10**6):06d} | {rnd.random():.6f} | {'x' * rnd.randrange(3, 12)} |" for i in range(2600)]
rows.insert(1700, f"| 01700 | SECRET-CODE | {code} | marked row |")
table = f"run {salt}\n| id | name | value | note |\n|---|---|---|---|\n" + "\n".join(rows)
def ask(messages, label):
    body = json.dumps({"model": MODEL, "messages": messages, "max_tokens": 64, "temperature": 0,
                       "chat_template_kwargs": {"thinking": False, "enable_thinking": False}}).encode()
    t = time.time()
    r = json.load(OP.open(urllib.request.Request(URL + "/v1/chat/completions", body, {"content-type": "application/json"}), timeout=900))
    dt = time.time() - t; u = r.get("usage", {}); c = (u.get("prompt_tokens_details") or {}).get("cached_tokens")
    ans = r["choices"][0]["message"].get("content", "").strip().replace("\n", " ")
    print(f"{label:<34} prompt={u.get('prompt_tokens'):>6} cached={c!s:>6} {dt:6.1f}s  -> {ans[:90]}", flush=True)
    return ans, u.get("prompt_tokens"), c, dt
Q1 = "第一张图和第二张图分别是什么颜色？表格里 SECRET-CODE 那一行的 value 是什么？只回答：颜色1,颜色2,code"
Q2 = "再确认一次：第二张图是什么颜色？只回答颜色。"
def conv(img1, img2):
    return [{"role": "system", "content": "You are a precise assistant."},
            {"role": "user", "content": [img1, img2, {"type": "text", "text": "下面是一份数据表。\n" + table + "\n\n" + Q1}]}]
res = {}
m = conv(RED, BLUE)
a1 = ask(m, "T1 红+蓝 冷启动")
m2 = m + [{"role": "assistant", "content": a1[0]}, {"role": "user", "content": Q2}]
res["t2"] = ask(m2, "T2 追加一问（应近全量命中）")
res["t2b"] = ask(m2, "T2 原样重发")
mb = conv(RED, GREEN)
res["neg"] = ask(mb, "反例：第二张换绿（不应跨图命中）")
txt = [{"role": "system", "content": "You are a precise assistant."}, {"role": "user", "content": "下面是一份数据表。\n" + table + "\n\n只回答 SECRET-CODE 的 value。"}]
ask(txt, "纯文本 T1"); res["txt"] = ask(txt + [{"role": "assistant", "content": code}, {"role": "user", "content": "再说一次。"}], "纯文本 T2")
print("expected code:", code)
ok = (res["t2"][2] or 0) > 0.9 * a1[1] and "蓝" in res["t2"][0] and (res["neg"][2] or 0) < 0.5 * a1[1] and "绿" in res["neg"][0]
print("RESULT", "PASS" if ok else "CHECK", json.dumps({k: v[1:] for k, v in res.items()}))
