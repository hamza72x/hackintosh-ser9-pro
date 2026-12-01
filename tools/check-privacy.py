#!/usr/bin/env python3
"""Refuse to publish anything that identifies the machine or its owner.

    tools/check-privacy.py                 # check every commit reachable from HEAD
    tools/check-privacy.py A..B            # check the commits in a range
    .githooks/pre-push                     # runs it on every push (git config core.hooksPath .githooks)

Fails (exit 1) on:
  * this machine's identity values, as text or raw bytes: the Apple serial, MLB, UUID, ROM and the
    Ethernet MAC (local/smbios.json, local/en0-mac.txt) and the board's real DMI serials/UUID
    (local/dmi-secrets.txt, one per line); all three files are git-ignored and optional;
  * files that must never be published: SMBIOS dumps, MSDM (Windows product key), VFCT (AMD video
    BIOS), BGRT (vendor logo), anything under local/;
  * e-mail addresses other than GitHub noreply ones, private LAN addresses, home-directory paths;
  * JPEG files that still carry EXIF/XMP metadata (camera model, time, possibly location);
  * commit author/committer e-mails other than GitHub noreply ones.
"""
from __future__ import annotations

import json
import re
import subprocess
import sys
import uuid
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
BAD_PATH = re.compile(r"(^|/)(SMBIOS/|local/)|(^|/)(MSDM|VFCT|BGRT)([-.][^/]*)?$")
EMAIL = re.compile(rb"(?<![A-Za-z0-9._%+-])[A-Za-z0-9_%+-](?:[A-Za-z0-9._%+-]*[A-Za-z0-9_%+-])?@[A-Za-z0-9-]+(\.[A-Za-z0-9-]+)*\.[A-Za-z]{2,}")
EMAIL_OK = re.compile(rb"@users\.noreply\.github\.com$|^git@(github|gitlab)\.com$|@example\.(com|org)$")
LAN = re.compile(rb"\b(192\.168\.\d{1,3}\.\d{1,3}|10\.\d{1,3}\.\d{1,3}\.\d{1,3}|172\.(1[6-9]|2\d|3[01])\.\d{1,3}\.\d{1,3})\b")
HOME = re.compile(rb"/home/[a-z_][a-z0-9_-]+|/Users/(?!ConsoleUser\b|Shared\b)[A-Za-z][A-Za-z0-9_-]+")


def git(*args: str, text: bool = True):
    return subprocess.run(["git", "-C", str(ROOT), *args], capture_output=True, text=text, check=True).stdout


def identity() -> dict[str, bytes]:
    pats: dict[str, bytes] = {}
    loc = ROOT / "local"
    vals: dict[str, str] = {}
    if (loc / "smbios.json").exists():
        s = json.loads((loc / "smbios.json").read_text())
        for k in ("SystemSerialNumber", "MLB", "SystemUUID", "ROM"):
            if s.get(k):
                vals[k] = s[k]
    if (loc / "en0-mac.txt").exists():
        vals["MAC"] = (loc / "en0-mac.txt").read_text().strip()
    if (loc / "dmi-secrets.txt").exists():
        for i, v in enumerate((loc / "dmi-secrets.txt").read_text().split("\n")):
            if len(v.strip()) >= 6:
                vals[f"DMI{i}"] = v.strip()
    for k, v in vals.items():
        pats[k] = v.encode()
        pats[k + "-lower"] = v.lower().encode()
        h = re.sub(r"[:\-]", "", v)
        if re.fullmatch(r"[0-9A-Fa-f]{12}", h):
            pats[k + "-hex"] = h.lower().encode()
            pats[k + "-HEX"] = h.upper().encode()
            pats[k + "-raw"] = bytes.fromhex(h)
            pats[k + "-dash"] = "-".join(h[i:i + 2] for i in range(0, 12, 2)).lower().encode()
        if re.fullmatch(r"[0-9A-Fa-f]{32}", h):
            u = uuid.UUID(h)
            pats[k + "-raw"], pats[k + "-rawle"] = u.bytes, u.bytes_le
    return pats


def jpeg_has_metadata(data: bytes) -> bool:
    i = 2
    while i + 4 <= len(data) and data[i] == 0xFF:
        marker, ln = data[i + 1], int.from_bytes(data[i + 2:i + 4], "big")
        if marker == 0xE1:
            return True
        if marker == 0xDA:
            return False
        i += 2 + ln
    return False


def main() -> int:
    rng = sys.argv[1] if len(sys.argv) > 1 else "HEAD"
    commits = git("rev-list", rng).split()
    pats = identity()
    problems: list[str] = []
    seen: set[str] = set()
    for c in commits:
        who = git("show", "-s", "--format=%ae%n%ce", c).split()
        for e in who:
            if not EMAIL_OK.search(e.encode()):
                problems.append(f"{c[:8]}: commit e-mail {e!r} is not a GitHub noreply address")
        for line in git("ls-tree", "-r", c).splitlines():
            meta, path = line.split("\t", 1)
            sha = meta.split()[2]
            if BAD_PATH.search(path):
                problems.append(f"{c[:8]}: {path}: must never be published")
            if sha in seen:
                continue
            seen.add(sha)
            data = git("cat-file", "blob", sha, text=False)
            for k, p in pats.items():
                if p in data:
                    problems.append(f"{c[:8]}: {path}: contains the machine's {k.split('-')[0]}")
            if data[:2] == b"\xff\xd8" and jpeg_has_metadata(data):
                problems.append(f"{c[:8]}: {path}: JPEG still has EXIF/XMP metadata")
            if b"\0" in data[:8000]:
                continue
            for m in EMAIL.finditer(data):
                if not EMAIL_OK.search(m.group(0)):
                    problems.append(f"{c[:8]}: {path}: e-mail address {m.group(0).decode(errors='replace')}")
            for rx, what in ((LAN, "LAN address"), (HOME, "home directory path")):
                m = rx.search(data)
                if m:
                    problems.append(f"{c[:8]}: {path}: {what} {m.group(0).decode(errors='replace')}")
    for p in dict.fromkeys(problems):
        print("privacy:", p)
    print(f"privacy check: {len(commits)} commits, {len(seen)} files, {len(set(problems))} problems")
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
