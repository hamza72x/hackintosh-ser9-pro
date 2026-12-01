#!/usr/bin/env bash
# Re-dump the SER9's ACPI tables and NIC MAC over SSH (e.g. after a BIOS update).
#   tools/dump-hw.sh [ssh-host]        default host: $SER9_HOST (tools/env.sh)
# sudo on the SER9: see tools/env.sh. MSDM (Windows key) is skipped; VFCT is kept locally but git-ignored.
# The MSDM table (Windows product key) is never copied.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
. "$root/tools/env.sh"
host=${1:-$SER9_HOST}
rm -rf "$root/hardware/acpi"; mkdir -p "$root/hardware/acpi"
/usr/bin/ssh "$host" "$RS; s tar -C /sys/firmware/acpi/tables -cf - --exclude=MSDM --exclude=dynamic --exclude=data ." \
  | tar -C "$root/hardware/acpi" -xf -
chmod 644 "$root/hardware/acpi"/*
mkdir -p "$root/local"
/usr/bin/ssh "$host" 'cat /sys/bus/pci/devices/0000:c2:00.0/net/*/address' > "$root/local/en0-mac.txt"
chmod 600 "$root/local/en0-mac.txt"
/usr/bin/ssh "$host" 'cat /sys/class/dmi/id/bios_version /sys/class/dmi/id/bios_date' | paste -sd' '
echo "ACPI tables in hardware/acpi ($(ls "$root/hardware/acpi" | wc -l) files); diff them with git to see what the BIOS changed"
