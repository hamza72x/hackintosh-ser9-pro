#!/usr/bin/env python3
"""Decode a monitor's EDID into the modes it supports (resolution and refresh rate).

    tools/edid.py FILE        # raw EDID bytes, e.g. a copy of /sys/class/drm/card1-HDMI-A-1/edid
    tools/edid.py --b64 FILE  # the same, base64-encoded

Prints the vendor/model and every mode found: detailed timings (base block, CTA-861 extension,
DisplayID type I/VII timings), standard timings and CTA VICs. Never prints the monitor's serial
number, so the output is safe to commit.
"""
from __future__ import annotations

import base64
import sys

# CTA-861 VIC -> (width, height, refresh) for the codes monitors commonly list
VIC = {1: (640, 480, 60), 2: (720, 480, 60), 3: (720, 480, 60), 4: (1280, 720, 60), 5: (1920, 1080, 60),
       16: (1920, 1080, 60), 17: (720, 576, 50), 18: (720, 576, 50), 19: (1280, 720, 50), 20: (1920, 1080, 50),
       31: (1920, 1080, 50), 32: (1920, 1080, 24), 33: (1920, 1080, 25), 34: (1920, 1080, 30),
       47: (1280, 720, 120), 63: (1920, 1080, 120), 64: (1920, 1080, 100),
       93: (3840, 2160, 24), 94: (3840, 2160, 25), 95: (3840, 2160, 30), 96: (3840, 2160, 50), 97: (3840, 2160, 60),
       98: (4096, 2160, 24), 99: (4096, 2160, 25), 100: (4096, 2160, 30), 101: (4096, 2160, 50), 102: (4096, 2160, 60),
       117: (3840, 2160, 100), 118: (3840, 2160, 120)}


def dtd(d: bytes):
    clk = int.from_bytes(d[0:2], "little") * 10000
    if not clk:
        return None
    ha, hb = d[2] | (d[4] & 0xF0) << 4, d[3] | (d[4] & 0x0F) << 8
    va, vb = d[5] | (d[7] & 0xF0) << 4, d[6] | (d[7] & 0x0F) << 8
    return ha, va, clk / ((ha + hb) * (va + vb)), "detailed"


def decode(e: bytes):
    mfg = e[8] << 8 | e[9]
    vendor = "".join(chr(((mfg >> s) & 31) + 64) for s in (10, 5, 0))
    product = int.from_bytes(e[10:12], "little")
    name, modes, notes = "", [], []
    for i in range(54, 126, 18):
        d = e[i:i + 18]
        if d[0:2] == b"\0\0":
            if d[3] == 0xFC:
                name = d[5:18].split(b"\n")[0].decode("latin1").strip()
            elif d[3] == 0xFD:
                notes.append(f"range limits: V {d[5]}-{d[6]} Hz, H {d[7]}-{d[8]} kHz, max pixel clock {d[9] * 10} MHz")
        else:
            modes.append(dtd(d))
    for i in range(38, 54, 2):
        if e[i] in (0, 1):
            continue
        h = (e[i] + 31) * 8
        v = {0: h * 10 // 16, 1: h * 3 // 4, 2: h * 4 // 5, 3: h * 9 // 16}[e[i + 1] >> 6]
        modes.append((h, v, (e[i + 1] & 63) + 60, "standard"))
    for blk in range(128, len(e), 128):
        b = e[blk:blk + 128]
        if b[0] == 0x02:  # CTA-861
            dt, i = b[2], 4
            while i < dt:
                tag, ln = b[i] >> 5, b[i] & 31
                body = b[i + 1:i + 1 + ln]
                if tag == 2:
                    for x in body:
                        code = x & 0x7F if x & 0x7F <= 64 else x
                        if code in VIC:
                            modes.append((*VIC[code], f"CTA VIC {code}"))
                        else:
                            notes.append(f"CTA VIC {code} (not in table)")
                elif tag == 3 and body[:3] == bytes([0xD8, 0x5D, 0xC4]) and len(body) > 4:
                    notes.append(f"HDMI Forum: max TMDS {body[4] * 5} MHz")
                elif tag == 3 and body[:3] == bytes([0x03, 0x0C, 0x00]) and len(body) > 6:
                    notes.append(f"HDMI 1.4 VSDB: max TMDS {body[6] * 5} MHz")
                elif tag == 7 and ln and body[0] == 0x0E:
                    for x in body[1:]:
                        if x in VIC:
                            modes.append((*VIC[x], f"CTA VIC {x} (4:2:0 only)"))
                i += 1 + ln
            for i in range(dt, 128 - 18, 18):
                m = dtd(b[i:i + 18])
                if m:
                    modes.append(m)
        elif b[0] == 0x70:  # DisplayID: walk data blocks for detailed timings (type I 0x03, type VII 0x22)
            i, end = 5, 5 + b[2]
            while i + 3 <= end and i < 127:
                tag, ln = b[i], b[i + 2]
                body = b[i + 3:i + 3 + ln]
                if tag in (0x03, 0x22):
                    for j in range(0, len(body) - 19, 20):
                        t = body[j:j + 20]
                        clk = int.from_bytes(t[0:3], "little") + 1
                        clk *= 10000 if tag == 0x03 else 1000
                        ha = int.from_bytes(t[4:6], "little") + 1
                        hb = int.from_bytes(t[6:8], "little") + 1
                        va = int.from_bytes(t[12:14], "little") + 1
                        vb = int.from_bytes(t[14:16], "little") + 1
                        modes.append((ha, va, clk / ((ha + hb) * (va + vb)), "DisplayID"))
                i += 3 + ln
    return vendor, product, name, [m for m in modes if m], notes


def main() -> None:
    args = sys.argv[1:]
    b64 = bool(args) and args[0] == "--b64"
    data = open(args[-1], "rb").read()
    e = base64.b64decode(data) if b64 else data
    vendor, product, name, modes, notes = decode(e)
    print(f"monitor: {vendor} product 0x{product:04X} {name!r}, EDID {len(e)} bytes")
    for n in notes:
        print("  " + n)
    seen = set()
    for w, h, r, src in sorted(modes, key=lambda m: (-m[0] * m[1], -m[2])):
        key = (w, h, round(r))
        if key in seen:
            continue
        seen.add(key)
        print(f"  {w}x{h} @ {r:.2f} Hz  ({src})")


if __name__ == "__main__":
    main()
