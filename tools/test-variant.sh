#!/usr/bin/env bash
# Boot one stick partition on the SER9 unattended, then collect everything when Fedora is back.
#   tools/test-variant.sh <LABEL> [ssh-host]        e.g. tools/test-variant.sh J-WL-FW
#
# 1. On the device (Fedora): find the stick partition with that label, find or create its UEFI
#    boot entry, set BootNext to it (one boot only; BootOrder is left as it was) and reboot.
# 2. OpenCore on that partition auto-boots its default entry (the macOS installer) after the
#    picker timeout. No keyboard needed.
# 3. If macOS hangs, someone holds the power button and powers on again: BootNext is used up, so
#    the machine boots Fedora by itself. A panic reboots by itself (no debug=0x100 in the variants).
# 4. This script waits for SSH, then runs collect-logs.sh (OpenCore logs) and collects Apple's
#    NVRAM variables, decoding a panic report if there is one, into logs/<LABEL>/.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
label=${1:?usage: $0 <LABEL> [ssh-host]}
host=${2:-local-hx370}
ssh=(/usr/bin/ssh -o BatchMode=yes -o ConnectTimeout=5 "$host")
now() { TZ=Asia/Dhaka date '+%Y-%m-%d %H:%M:%S UTC+6'; }

remote_boot=$(cat <<'EOF'
set -e
label=$1
s(){ if [ -s ~/.sudopass ]; then sudo -S -p "" "$@" < ~/.sudopass; else sudo "$@"; fi; }
part=""
for d in $(lsblk -dnpo NAME,TRAN | awk '$2=="usb"{print $1}'); do   # USB disks only
  p=$(lsblk -lnpo NAME,LABEL "$d" | awk -v l="$label" '$2==l{print $1; exit}')
  if [ -n "$p" ]; then part=$p; break; fi
done
[ -n "$part" ] || { echo "no USB partition labelled $label" >&2; exit 1; }
disk=/dev/$(lsblk -no PKNAME "$part"); num=$(cat /sys/class/block/$(basename "$part")/partition)
uuid=$(lsblk -no PARTUUID "$part")
entry=$(s efibootmgr -v | grep -i "$uuid" | head -1 | sed -E 's/^Boot([0-9A-Fa-f]{4}).*/\1/')
if [ -z "$entry" ]; then
  order=$(s efibootmgr | sed -n 's/^BootOrder: //p')
  s efibootmgr -q -c -d "$disk" -p "$num" -L "OpenCore $label" -l '\EFI\BOOT\BOOTx64.efi'
  s efibootmgr -q -o "$order"            # keep Fedora first: the new entry must not become the default
  entry=$(s efibootmgr -v | grep -i "$uuid" | head -1 | sed -E 's/^Boot([0-9A-Fa-f]{4}).*/\1/')
fi
s efibootmgr -q -n "$entry"
echo "BootNext=$entry -> $part ($label); BootOrder unchanged: $(s efibootmgr | sed -n 's/^BootOrder: //p')"
s systemd-run --on-active=2 systemctl reboot >/dev/null
EOF
)

echo "[$(now)] $label: setting BootNext and rebooting $host"
"${ssh[@]}" "bash -s -- '$label'" <<<"$remote_boot"
mkdir -p "$root/logs/$label"
echo "$(now)  started test of $label" >> "$root/logs/$label/TESTS.txt"

echo "[$(now)] waiting for $host to go down"
for _ in $(seq 60); do "${ssh[@]}" true 2>/dev/null || break; sleep 2; done
echo "[$(now)] down; waiting for Fedora to come back (power-cycle the machine if macOS hangs)"
until "${ssh[@]}" true 2>/dev/null; do sleep 10; done
echo "[$(now)] Fedora is back"
sleep 5

"$root/tools/collect-nvram.sh" "$label" "$host" || echo "warning: NVRAM collection failed"
"$root/tools/collect-logs.sh" "$host"
echo "$(now)  Fedora back, logs collected" >> "$root/logs/$label/TESTS.txt"
echo "[$(now)] done: logs/$label/ and logs/INDEX.md"
