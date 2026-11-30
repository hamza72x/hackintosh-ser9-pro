#!/usr/bin/env python3
"""Recover macOS kernel log text from RAM after a watchdog reset (run as root ON THE DEVICE, in Fedora).

    ramscan.py OUTDIR

When a macOS test boot hangs, the AMD FCH watchdog resets the SER9 and Fedora boots. DRAM is
not necessarily cleared by that reset, so XNU's message buffer (the verbose boot log) may still
be in physical memory. This reads every System RAM segment through /proc/kcore (the kernel's
direct map, so not limited by STRICT_DEVMEM), finds regions dense with strings that only a
macOS boot log contains, and writes the printable text around each region to OUTDIR.

Our own needles live in this process's memory too; those hits are isolated, so only regions
with several *different* markers close together are reported.
"""
import os
import re
import struct
import sys

# Built reversed so the literal marker bytes are not sitting in this script's own memory twice.
MARKERS = [m[::-1].encode() for m in (
    "reganaMlaitnederCelppA", "ecivreSlenreKedoMnwodkcoLMCA", "MRTMCA", "erotSyeKelppA",
    "buHscitylanAeroC", "UPCIPCAelppA", "noisreV lenreK niwraD", ":eICP[", "(cinap",
    "CMSlautriV", ":CIPAOI", "  :tihcrA"
)] + [b"ACPI: SSDT 0x"]
WINDOW = 256 * 1024
CHUNK = 64 * 1024 * 1024


def ram_segments():
    with open("/proc/kcore", "rb") as f:
        eh = f.read(64)
        phoff, = struct.unpack_from("<Q", eh, 0x20)
        phentsize, phnum = struct.unpack_from("<HH", eh, 0x36)
        f.seek(phoff)
        for _ in range(phnum):
            ph = f.read(phentsize)
            p_type, _, p_offset, p_vaddr, p_paddr, p_filesz = struct.unpack_from("<IIQQQQ", ph)
            # PT_LOAD segments of the direct map carry a real physical address
            if p_type == 1 and p_paddr not in (0, 0xFFFFFFFFFFFFFFFF) and p_filesz >= 0x100000:
                yield p_offset, p_paddr, p_filesz


def main() -> None:
    out = sys.argv[1] if len(sys.argv) > 1 else "/tmp/ramscan"
    os.makedirs(out, exist_ok=True)
    hits = []  # (paddr, marker index)
    with open("/proc/kcore", "rb", buffering=0) as f:
        for off, paddr, size in ram_segments():
            pos = 0
            while pos < size:
                n = min(CHUNK, size - pos)
                f.seek(off + pos)
                try:
                    buf = f.read(n)
                except OSError:
                    pos += n
                    continue
                for mi, m in enumerate(MARKERS):
                    i = buf.find(m)
                    while i != -1:
                        hits.append((paddr + pos + i, mi))
                        i = buf.find(m, i + 1)
                pos += n
    hits.sort()
    # cluster hits into windows; keep clusters with >= 3 distinct markers
    clusters, cur = [], []
    for h in hits:
        if cur and h[0] - cur[0][0] > WINDOW:
            clusters.append(cur); cur = []
        cur.append(h)
    if cur:
        clusters.append(cur)
    good = [c for c in clusters if len({m for _, m in c}) >= 3]
    print(f"{len(hits)} marker hits, {len(clusters)} clusters, {len(good)} with >= 3 distinct markers")
    # read the text around each good cluster back through /proc/kcore
    segs = list(ram_segments())
    with open("/proc/kcore", "rb", buffering=0) as f:
        for n, c in enumerate(good):
            start, end = c[0][0] - WINDOW // 4, c[-1][0] + WINDOW // 4
            for off, paddr, size in segs:
                if paddr <= start < paddr + size:
                    f.seek(off + (start - paddr))
                    raw = f.read(min(end, paddr + size) - start)
                    text = re.sub(rb"[^\x09\x0a\x20-\x7e]+", b"\n", raw)
                    text = b"\n".join(l for l in text.split(b"\n") if len(l) >= 8)
                    path = os.path.join(out, f"cluster{n:02d}-0x{start:011X}.txt")
                    with open(path, "wb") as o:
                        o.write(text)
                    print(f"  0x{start:011X}-0x{end:011X}: {len(c)} hits, "
                          f"{len({m for _, m in c})} markers -> {path}")
                    break


if __name__ == "__main__":
    main()
