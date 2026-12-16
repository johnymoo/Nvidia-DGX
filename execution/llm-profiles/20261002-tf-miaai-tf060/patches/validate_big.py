import json, time, urllib.request, base64, zlib, struct

def png(rgb):
    w = h = 64
    raw = b"".join(b"\x00" + bytes(rgb) * w for _ in range(h))
    def chunk(t, d):
        c = struct.pack(">I", len(d)) + t + d
        return c + struct.pack(">I", zlib.crc32(t + d) & 0xFFFFFFFF)
    ihdr = struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0)
    return ("data:image/png;base64," + base64.b64encode(
        b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) + chunk(b"IDAT", zlib.compress(raw, 9)) + chunk(b"IEND", b"")).decode())

RED = png((255, 0, 0))
para = "The quick brown fox jumps over the lazy dog. Pack my box with five dozen liquor jugs. "
sysmsg = {"role": "system", "content": para * 100}
filler = para * 2950   # ~59k total with system

def shot(label, messages, max_tokens=16):
    payload = {"model": "GLM-5.3-Flash-EXL3", "messages": messages, "stream": True,
               "stream_options": {"include_usage": True}, "temperature": 0, "max_tokens": max_tokens}
    req = urllib.request.Request("http://127.0.0.1:8890/v1/chat/completions", data=json.dumps(payload).encode(),
                                 headers={"Content-Type": "application/json"})
    t0 = time.time(); usage = None
    with urllib.request.urlopen(req, timeout=600) as r:
        for line in r:
            line = line.strip()
            if line.startswith(b"data: ") and line[6:] != b"[DONE]":
                j = json.loads(line[6:])
                if j.get("usage"): usage = j["usage"]
    print("%-34s %6.2fs pt=%-6s cached=%s" % (label, time.time()-t0, usage and usage["prompt_tokens"],
          usage["prompt_tokens_details"]["cached_tokens"]), flush=True)

m1 = [sysmsg, {"role": "user", "content": [
    {"type": "image_url", "image_url": {"url": RED}},
    {"type": "text", "text": filler + "\n\nWhat color is this image? One word."}]}]
m2 = m1 + [{"role": "assistant", "content": "Red."},
           {"role": "user", "content": para * 50 + "\n\nNow reply with exactly: DONE"}]
shot("B1 60k+image turn1 (cold)", m1, 300)
shot("B2 60k+image turn2 (append)", m2, 300)
shot("B3 60k+image turn2 again", m2, 300)
