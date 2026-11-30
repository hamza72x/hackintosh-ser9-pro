#!/usr/bin/env python3
"""Remove this machine's Apple identity from collected boot logs before they are committed.

    tools/redact.py PATH...          # redact files/dirs in place
    tools/redact.py --check PATH...  # only report; exit 1 if anything is found

Replaces the serial, MLB, system UUID, ROM and the RTL8125 MAC (from the git-ignored
local/smbios.json and local/en0-mac.txt) with <SERIAL>, <MLB>, <UUID>, <ROM>, <MAC>,
in every spelling OpenCore uses (case-insensitive; MAC with ':', '-' or no separator).
OpenCore logs print them when it writes SMBIOS/NVRAM ("Setting SSN ...", "Setting ROM ...").
"""
from __future__ import annotations

import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent


def secrets() -> dict[str, bytes]:
    s = json.loads((ROOT / "local" / "smbios.json").read_text())
    out = {"SERIAL": s["SystemSerialNumber"], "MLB": s["MLB"], "UUID": s["SystemUUID"]}
    mac_file = ROOT / "local" / "en0-mac.txt"
    mac = mac_file.read_text().strip() if mac_file.exists() else ""
    rom = s["ROM"].upper()
    pats = {k: re.compile(re.escape(v).encode(), re.I) for k, v in out.items() if v}
    hexes = {rom}
    if mac:
        hexes.add(mac.replace(":", "").upper())
    for h in hexes:
        name = "MAC" if mac and h == mac.replace(":", "").upper() else "ROM"
        pairs = [h[i:i + 2] for i in range(0, 12, 2)]
        # aa:bb:cc:dd:ee:ff, aa-bb-..., aabbccddeeff (also as 'aa bb ...' hex dumps)
        pats[name] = re.compile(r"[:\- ]?".join(pairs).encode(), re.I)
    return pats


def files(paths: list[str]):
    for p in map(Path, paths):
        if p.is_dir():
            yield from (f for f in p.rglob("*") if f.is_file())
        elif p.is_file():
            yield p


def main() -> None:
    args = sys.argv[1:]
    check = bool(args) and args[0] == "--check"
    if check:
        args = args[1:]
    if not args:
        sys.exit(__doc__)
    pats = secrets()
    found = 0
    for f in files(args):
        data = f.read_bytes()
        new = data
        for name, pat in pats.items():
            new = pat.sub(f"<{name}>".encode(), new)
        if new != data:
            found += 1
            if check:
                print(f"identity found: {f}")
            else:
                f.write_bytes(new)
                print(f"redacted: {f}")
    if check and found:
        sys.exit(1)


if __name__ == "__main__":
    main()
