#!/usr/bin/env bash
# Build WdtArm.efi with plain gcc + GNU ld + objcopy (no gnu-efi needed: no relocations, no libs).
#   efi/wdtarm/build.sh [SECONDS]      -> efi/wdtarm/WdtArm.efi
set -euo pipefail
cd "$(dirname "$0")"
secs=${1:-600}
gcc -DWDT_SECONDS="$secs" -O2 -ffreestanding -fno-stack-protector -fno-stack-check -fpic -fshort-wchar \
    -mno-red-zone -maccumulate-outgoing-args -c WdtArm.c -o WdtArm.o
ld -nostdlib -shared -Bsymbolic -znocombreloc -e efi_main WdtArm.o -o WdtArm.so
objcopy -I elf64-x86-64 -O efi-app-x86_64 --subsystem=10 -j .text -j .rodata -j .data -j .reloc WdtArm.so WdtArm.efi
rm -f WdtArm.o WdtArm.so
echo "built efi/wdtarm/WdtArm.efi (WDT_SECONDS=$secs)"
# objcopy marks the image IMAGE_FILE_RELOCS_STRIPPED (bit 0 of COFF Characteristics); EDK2's PE/COFF
# loader then refuses to load it anywhere but ImageBase (0). The code has no absolute references to
# itself (only MMIO constants), so it needs no relocations: clear the flag.
python3 -I - WdtArm.efi <<'PY'
import struct, sys
p = sys.argv[1]; b = bytearray(open(p, "rb").read())
pe = struct.unpack_from("<I", b, 0x3C)[0]
assert b[pe:pe + 4] == b"PE\0\0", "not a PE image"
off = pe + 4 + 18
ch = struct.unpack_from("<H", b, off)[0]
struct.pack_into("<H", b, off, ch & ~0x0001)
open(p, "wb").write(b)
print(f"COFF Characteristics 0x{ch:04X} -> 0x{ch & ~1:04X}")
PY
