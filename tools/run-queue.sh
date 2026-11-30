#!/usr/bin/env bash
# Test several stick partitions back to back, unattended: tools/run-queue.sh LABEL...
# Each one: tools/test-variant.sh (BootNext, watchdog-reset recovery, RAM log scan, logs).
# Prints one summary line per label at the end; logs/<LABEL>/SUCCESS exists if the Recovery UI ran.
set -uo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
for label in "$@"; do
  "$root/tools/test-variant.sh" "$label" || echo "[$label] test-variant failed (exit $?)"
done
echo "=== queue done $(TZ=Asia/Dhaka date '+%H:%M UTC+6')"
for label in "$@"; do
  if [[ -f $root/logs/$label/SUCCESS ]]; then echo "SUCCESS  $label: $(tail -1 "$root/logs/$label/SUCCESS" | cut -c1-150)"
  else echo "no UI   $label: $(tail -1 "$root/logs/$label/TESTS.txt" 2>/dev/null | cut -c1-120)"; fi
done
