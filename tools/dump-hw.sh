#!/usr/bin/env bash
# Re-dump the SER9's ACPI tables and NIC MAC over SSH (e.g. after a BIOS update).
#   tools/dump-hw.sh [ssh-host]        default host: local-hx370
# Reads ~/.sudopass on the device for sudo if it exists, else sudo prompts.
# The MSDM table (Windows product key) is never copied.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
host=${1:-local-hx370}
sudo_cmd='if [ -s ~/.sudopass ]; then sudo -S -p "" "$@" < ~/.sudopass; else sudo "$@"; fi'
rm -rf "$root/hardware/acpi"; mkdir -p "$root/hardware/acpi"
/usr/bin/ssh "$host" "f(){ $sudo_cmd; }; f tar -C /sys/firmware/acpi/tables -cf - --exclude=MSDM --exclude=dynamic --exclude=data ." \
  | tar -C "$root/hardware/acpi" -xf -
chmod 644 "$root/hardware/acpi"/*
mkdir -p "$root/local"
/usr/bin/ssh "$host" 'cat /sys/bus/pci/devices/0000:c2:00.0/net/*/address' > "$root/local/en0-mac.txt"
chmod 600 "$root/local/en0-mac.txt"
/usr/bin/ssh "$host" 'cat /sys/class/dmi/id/bios_version /sys/class/dmi/id/bios_date' | paste -sd' '
echo "ACPI tables in hardware/acpi ($(ls "$root/hardware/acpi" | wc -l) files); diff them with git to see what the BIOS changed"
