import json, sys
raw = open(sys.argv[1]).read(); body = json.loads(raw[raw.index("\n") + 1:])
print("termination:", json.dumps(body.get("termination"))[:600])
ss = body["stackshot"]; imgs = ss.get("binaryImages", [])
def name(i):
    try: im = imgs[i]; return (im[-1] if isinstance(im, list) else im.get("name") or im.get("path", "?")).split("/")[-1]
    except Exception: return "?"
p = ss["processByPid"][str(body["pid"])]
for tid, t in list(p["threadById"].items()):
    fr = t.get("userFrames") or []
    nm = t.get("name", ""); dq = t.get("dispatchQueueLabel", "")
    stack = [f"{name(f[0])}+0x{f[1]:x}" for f in fr[:14]]
    k = [f"{name(f[0])}+0x{f[1]:x}" for f in (t.get("kernelFrames") or [])[:6]]
    interesting = any(x in " ".join(stack) for x in ("NVMTL", "radeon", "vulkan", "drm", "Metal", "SkyLight", "CoreDisplay")) or nm or "main" in dq
    if interesting:
        print(f"-- thread {tid} {nm} {dq} state {t.get('state')} wait {t.get('waitEvent')}")
        print("   K:", " | ".join(k)); print("   U:", " | ".join(stack))
