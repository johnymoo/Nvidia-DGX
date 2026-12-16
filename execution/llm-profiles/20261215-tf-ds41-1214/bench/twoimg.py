import sys, json, urllib.request
sys.argv += []
URL, MODEL = sys.argv[1], sys.argv[2]
OP = urllib.request.build_opener(urllib.request.ProxyHandler({}))
import base64, struct, zlib
def png(rgb, w=224, h=224):
    raw = b"".join(b"\x00" + bytes(rgb) * w for _ in range(h))
    ch = lambda t, d: struct.pack(">I", len(d)) + t + d + struct.pack(">I", zlib.crc32(t + d) & 0xffffffff)
    p = b"\x89PNG\r\n\x1a\n" + ch(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0)) + ch(b"IDAT", zlib.compress(raw)) + ch(b"IEND", b"")
    return {"type": "image_url", "image_url": {"url": "data:image/png;base64," + base64.b64encode(p).decode()}}
R, B, G = png((220,20,20)), png((20,40,220)), png((20,200,40))
for name, imgs in [("红,蓝", [R, B]), ("蓝,红", [B, R]), ("红,绿", [R, G]), ("单张红", [R])]:
    for q in ["依次说出每张图的颜色，用逗号分隔。", "第一张图是什么颜色？只回答颜色。"]:
        body = json.dumps({"model": MODEL, "max_tokens": 32, "temperature": 0, "chat_template_kwargs": {"thinking": False, "enable_thinking": False},
            "messages": [{"role": "user", "content": imgs + [{"type": "text", "text": q}]}]}).encode()
        r = json.load(OP.open(urllib.request.Request(URL + "/v1/chat/completions", body, {"content-type": "application/json"}), timeout=300))
        print(f"{name:<6} {q[:12]:<14} -> {r['choices'][0]['message']['content'].strip()[:60]}", flush=True)
