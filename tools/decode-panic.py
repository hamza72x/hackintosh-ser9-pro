#!/usr/bin/env python3
"""Decode a macOS panic report saved in NVRAM (aapl,panic-info).

    tools/decode-panic.py <raw-variable-file>  > panic.txt

XNU stores the panic log in NVRAM 7-bit packed (packA: eight 7-bit ASCII
characters in seven bytes, least significant bit first). The file may be
either the raw efivarfs file (4-byte attribute header first) or just the data.
OpenCore's ApplePanic does the same decoding when it saves panic-*.txt.
"""
import sys
from pathlib import Path


def unpack7(data: bytes) -> str:
    out, acc, nbits = bytearray(), 0, 0
    for b in data:
        acc |= b << nbits
        nbits += 8
        while nbits >= 7:
            out.append(acc & 0x7F)
            acc >>= 7
            nbits -= 7
    return out.split(b"\x00", 1)[0].decode("ascii", "replace")


def main() -> None:
    if len(sys.argv) != 2:
        sys.exit(__doc__)
    data = Path(sys.argv[1]).read_bytes()
    # efivarfs files start with a 4-byte attribute word (0x07 = NV|BS|RT for this variable)
    if len(data) > 4 and data[1:4] == b"\x00\x00\x00" and data[0] in (0x03, 0x07, 0x27, 0x47):
        data = data[4:]
    text = unpack7(data)
    printable = sum(c.isprintable() or c in "\n\t" for c in text) / max(len(text), 1)
    if printable < 0.9:
        print(f"warning: only {printable:.0%} printable after 7-bit unpack; raw bytes may use another format",
              file=sys.stderr)
    print(text)


if __name__ == "__main__":
    main()
