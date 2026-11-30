#!/usr/bin/env bash
# Write the OpenCore EFI + macOS recovery onto a USB stick. ERASES THE STICK.
#   sudo tools/make-usb.sh /dev/sdX
# Needs: build/EFI (tools/build.py) and build/com.apple.recovery.boot (tools/fetch-recovery.sh).
# Refuses anything that is not a USB-attached whole disk, and asks you to type the path back.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
dev=${1:-}
[[ $EUID -eq 0 ]] || { echo "run as root: sudo $0 /dev/sdX"; exit 1; }
[[ -b $dev ]] || { echo "usage: sudo $0 /dev/sdX   (see: lsblk -d -o NAME,SIZE,TRAN,MODEL)"; exit 1; }
[[ -d $root/build/EFI/OC ]] || { echo "missing build/EFI: run tools/build.py"; exit 1; }
[[ -f $root/build/com.apple.recovery.boot/BaseSystem.dmg ]] || { echo "missing recovery: run tools/fetch-recovery.sh"; exit 1; }

[[ $(lsblk -dno TYPE "$dev") == disk ]] || { echo "$dev is not a whole disk"; exit 1; }
[[ $(lsblk -dno TRAN "$dev") == usb ]] || { echo "$dev is not USB-attached; refusing"; exit 1; }
if lsblk -no MOUNTPOINT "$dev" | grep -qE '^/(boot|$)|^/$|^\[SWAP\]'; then echo "$dev holds a system mount; refusing"; exit 1; fi

lsblk -o NAME,SIZE,TRAN,MODEL,FSTYPE,LABEL,MOUNTPOINT "$dev"
read -r -p "ALL DATA on $dev will be erased. Type the device path to continue: " answer
[[ $answer == "$dev" ]] || { echo "aborted"; exit 1; }

for p in $(lsblk -lnpo NAME "$dev" | tail -n +2); do umount "$p" 2>/dev/null || true; done
wipefs -a "$dev" >/dev/null
echo 'label: gpt
type=C12A7328-F81F-11D2-BA4B-00A0C93EC93B, name="OPENCORE"' | sfdisk -q "$dev"
udevadm settle
part=$(lsblk -lnpo NAME "$dev" | sed -n 2p)
mkfs.fat -F 32 -n OPENCORE "$part" >/dev/null
mnt=$(mktemp -d)
mount "$part" "$mnt"
cp -r "$root/build/EFI" "$mnt/"
cp -r "$root/build/com.apple.recovery.boot" "$mnt/"
# Wi-Fi app for after the install (itlwm needs it); harmless to OpenCore.
[[ -f $root/build/HeliPort.dmg ]] && cp "$root/build/HeliPort.dmg" "$mnt/"
sync
umount "$mnt"; rmdir "$mnt"
echo "done: $dev is a bootable OpenCore + macOS $(cat "$root/build/com.apple.recovery.boot/.version" 2>/dev/null) recovery stick"
