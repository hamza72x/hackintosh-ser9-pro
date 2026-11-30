#!/usr/bin/env bash
# Write OpenCore + macOS recovery onto a USB stick. ERASES THE STICK.
#   sudo tools/make-usb.sh /dev/sdX              # one partition: build/EFI + recovery
#   sudo tools/make-usb.sh --variants /dev/sdX   # one partition per build/variants/<KEY>/EFI
#
# --variants: partition 1 holds the first variant plus the recovery image and HeliPort;
# the others hold only their EFI. Every OpenCore scans the whole stick, so any variant can
# boot the recovery on partition 1: the variant you start with F7 decides the config.
# Each partition keeps its own opencore-*.txt logs (tools/collect-logs.sh reads them all).
#
# Needs: tools/build.py [--variants] and tools/fetch-recovery.sh.
# Refuses anything that is not a USB-attached whole disk, and asks you to type the path back.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
variants=0
if [[ ${1:-} == --variants ]]; then variants=1; shift; fi
dev=${1:-}
[[ $EUID -eq 0 ]] || { echo "run as root: sudo $0 [--variants] /dev/sdX"; exit 1; }
[[ -b $dev ]] || { echo "usage: sudo $0 [--variants] /dev/sdX   (see: lsblk -d -o NAME,SIZE,TRAN,MODEL)"; exit 1; }
[[ -f $root/build/com.apple.recovery.boot/BaseSystem.dmg ]] || { echo "missing recovery: run tools/fetch-recovery.sh"; exit 1; }

# (label, EFI dir) per partition
labels=(); efis=()
if (( variants )); then
  for d in "$root"/build/variants/*/; do
    [[ -d $d/EFI/OC && -f $d/VARIANT.txt ]] || continue
    labels+=("$(head -1 "$d/VARIANT.txt" | cut -d: -f1)"); efis+=("$d/EFI")
  done
  (( ${#labels[@]} > 0 )) || { echo "no variants: run tools/build.py --variants"; exit 1; }
else
  [[ -d $root/build/EFI/OC ]] || { echo "missing build/EFI: run tools/build.py"; exit 1; }
  labels=(OPENCORE); efis=("$root/build/EFI")
fi

[[ $(lsblk -dno TYPE "$dev") == disk ]] || { echo "$dev is not a whole disk"; exit 1; }
[[ $(lsblk -dno TRAN "$dev") == usb ]] || { echo "$dev is not USB-attached; refusing"; exit 1; }
if lsblk -no MOUNTPOINT "$dev" | grep -qE '^/(boot|$)|^/$|^\[SWAP\]'; then echo "$dev holds a system mount; refusing"; exit 1; fi

lsblk -o NAME,SIZE,TRAN,MODEL,FSTYPE,LABEL,MOUNTPOINT "$dev"
echo "will write: ${labels[*]}"
read -r -p "ALL DATA on $dev will be erased. Type the device path to continue: " answer
[[ $answer == "$dev" ]] || { echo "aborted"; exit 1; }

for p in $(lsblk -lnpo NAME "$dev" | tail -n +2); do umount "$p" 2>/dev/null || true; done
wipefs -a "$dev" >/dev/null
{
  echo 'label: gpt'
  for i in "${!labels[@]}"; do
    # partition 1 carries the ~850 MB recovery; the others only an EFI (+ logs, SysReport)
    if (( ${#labels[@]} == 1 )); then size=""; elif (( i == 0 )); then size="size=2GiB, "; else size="size=512MiB, "; fi
    echo "${size}type=C12A7328-F81F-11D2-BA4B-00A0C93EC93B, name=\"${labels[$i]}\""
  done
} | sfdisk -q "$dev"
udevadm settle

mapfile -t parts < <(lsblk -lnpo NAME,TYPE "$dev" | awk '$2=="part"{print $1}')
(( ${#parts[@]} == ${#labels[@]} )) || { echo "expected ${#labels[@]} partitions, found ${#parts[@]}"; exit 1; }
mnt=$(mktemp -d)
for i in "${!labels[@]}"; do
  mkfs.fat -F 32 -n "${labels[$i]}" "${parts[$i]}" >/dev/null
  mount "${parts[$i]}" "$mnt"
  cp -r "${efis[$i]}" "$mnt/"
  [[ -f ${efis[$i]}/../VARIANT.txt ]] && cp "${efis[$i]}/../VARIANT.txt" "$mnt/"
  if (( i == 0 )); then
    cp -r "$root/build/com.apple.recovery.boot" "$mnt/"
    # Wi-Fi app for after the install (itlwm needs it); harmless to OpenCore.
    [[ -f $root/build/HeliPort.dmg ]] && cp "$root/build/HeliPort.dmg" "$mnt/"
  fi
  sync
  umount "$mnt"
  echo "  ${parts[$i]}  ${labels[$i]}"
done
rmdir "$mnt"
echo "done: $dev holds ${#labels[@]} OpenCore partition(s) + macOS $(cat "$root/build/com.apple.recovery.boot/.version" 2>/dev/null) recovery"
