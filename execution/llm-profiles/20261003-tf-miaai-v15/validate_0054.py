"""0054 patch validation battery: vision prefix reuse + anti-false-hit + correctness."""
import json, time, urllib.request, base64, zlib, struct, sys

BASE = sys.argv[1] if len(sys.argv) > 1 else "http://127.0.0.1:8890"
PASS, FAIL = [], []

def png(rgb):
    w = h = 64
    raw = b"".join(b"\x00" + bytes(rgb) * w for _ in range(h))
    def chunk(t, d):
        c = struct.pack(">I", len(d)) + t + d
        return c + struct.pack(">I", zlib.crc32(t + d) & 0xFFFFFFFF)
    ihdr = struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0)
    return ("data:image/png;base64," + base64.b64encode(
        b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) + chunk(b"IDAT", zlib.compress(raw, 9)) + chunk(b"IEND", b"")).decode())

RED, BLUE = png((255, 0, 0)), png((0, 64, 255))
para = "The quick brown fox jumps over the lazy dog. Pack my box with five dozen liquor jugs. "
sysmsg = {"role": "system", "content": para * 100}
filler = para * 100

def shot(label, messages, max_tokens=16, want=None):
    payload = {"model": "GLM-5.3-Flash-EXL3", "messages": messages, "stream": True,
               "stream_options": {"include_usage": True}, "temperature": 0, "max_tokens": max_tokens}
    req = urllib.request.Request(BASE + "/v1/chat/completions", data=json.dumps(payload).encode(),
                                 headers={"Content-Type": "application/json"})
    t0 = time.time(); usage = None; text = []
    with urllib.request.urlopen(req, timeout=600) as r:
        for line in r:
            line = line.strip()
            if not line.startswith(b"data: "):
                continue
            body = line[6:]
            if body == b"[DONE]":
                break
            j = json.loads(body)
            if j.get("usage"):
                usage = j["usage"]
            for ch in j.get("choices", []):
                d = ch.get("delta") or {}
                if d.get("content"):
                    text.append(d["content"])
    dt = time.time() - t0
    cached = usage["prompt_tokens_details"]["cached_tokens"] if usage else -1
    out = "".join(text)
    print("%-40s %6.2fs pt=%-6s cached=%-6s out=%r" % (label, dt, usage and usage["prompt_tokens"], cached, out[:40]), flush=True)
    if want is not None:
        ok = want(cached, out)
        (PASS if ok else FAIL).append(label)
        print("   -> %s" % ("PASS" if ok else "FAIL"), flush=True)
    return cached, out

# --- 1. text control: still healthy
txt = [sysmsg, {"role": "user", "content": filler + "\n\nReply with exactly: OK"}]
shot("T1 text cold", txt)
shot("T2 text warm", txt, want=lambda c, o: c > 3000)

# --- 2. vision reuse: identical resend and appended turn
img_msgs = [sysmsg, {"role": "user", "content": [
    {"type": "image_url", "image_url": {"url": RED}},
    {"type": "text", "text": filler + "\n\nWhat color is this image? One word."}]}]
shot("V1 image cold", img_msgs, max_tokens=200)
shot("V2 image identical resend", img_msgs, max_tokens=200,
     want=lambda c, o: c > 3000 and "ed" in o.lower())   # hits AND still answers Red
img_turn2 = img_msgs + [{"role": "assistant", "content": "Red."},
                        {"role": "user", "content": filler + "\n\nNow reply with exactly: YES"}]
shot("V3 image turn2 appended", img_turn2, max_tokens=200,
     want=lambda c, o: c > 3000 and "YES" in o)

# --- 3. ANTI-FALSE-HIT: same text, different image must miss AND answer the new color
blue_msgs = [sysmsg, {"role": "user", "content": [
    {"type": "image_url", "image_url": {"url": BLUE}},
    {"type": "text", "text": filler + "\n\nWhat color is this image? One word."}]}]
shot("A1 same text, BLUE image", blue_msgs, max_tokens=200,
     want=lambda c, o: c < 3000 and "lue" in o.lower())   # reuse stops at the system block (1984): no false image hit
shot("A2 blue resend", blue_msgs, max_tokens=200,
     want=lambda c, o: c > 3000 and "lue" in o.lower())

# --- 4. red again: blue's admit evicted red's beyond-system kept states (different image key over the same
# extent, 0054's admit-time eviction); the system-block prefix is still shared and the answer stays correct
shot("A3 red again (system prefix shared; red rows re-filled)", img_msgs, max_tokens=200,
     want=lambda c, o: c < 3000 and "ed" in o.lower())

print("\n==== %d PASS / %d FAIL ====" % (len(PASS), len(FAIL)))
if FAIL:
    print("FAILED:", FAIL)
    sys.exit(1)
