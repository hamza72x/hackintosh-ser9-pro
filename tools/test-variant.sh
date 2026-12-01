#!/usr/bin/env bash
# Boot one stick partition on the SER9 unattended, then collect everything when Fedora is back.
#   tools/test-variant.sh <LABEL> [ssh-host]        e.g. tools/test-variant.sh N-CPUR-WL
#   WDT=600 tools/test-variant.sh <LABEL>            also arm the chipset watchdog (seconds)
#   COLLECT_ONLY=1 tools/test-variant.sh <LABEL>     skip the boot; wait for Linux and collect
#
# 1. On the device (Fedora): find the stick partition with that label, find or create its UEFI
#    boot entry, set BootNext to it (one boot only; BootOrder is left as it was).
#    With WDT set: unload sp5100_tco (it stops the timer on reboot) and arm the AMD FCH watchdog
#    directly (tools/wdt.py), so a hung macOS is reset by the chipset. Then reboot.
# 2. OpenCore on that partition auto-boots its default entry (the macOS installer) after the
#    5 s picker timeout. No keyboard needed.
# 3. The SER9 has no Ethernet cable, so success is judged from macOS's own log, recovered from
#    RAM after the reset (tools/ramscan.py): a Recovery UI process -> logs/<LABEL>/SUCCESS.
# 4. Hang -> watchdog (or a person) resets; panic -> reboots itself. BootNext is used up, so
#    Fedora comes back; sp5100_tco's probe stops the watchdog. Then collect NVRAM + OpenCore logs.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
label=${1:?usage: [WDT=seconds] $0 <LABEL> [ssh-host]}
. "$root/tools/env.sh"
host=${2:-$SER9_HOST}
wdt=${WDT:-0}
ssh=(/usr/bin/ssh -o BatchMode=yes -o ConnectTimeout=5 "$host")
now() { TZ=Asia/Dhaka date '+%Y-%m-%d %H:%M:%S UTC+6'; }

remote_boot=$(cat <<'EOF'
set -e
label=$1; wdt=$2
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
if [ "$wdt" -gt 0 ]; then
  s modprobe -r sp5100_tco
  s python3 -I ~/hackintosh-usb/wdt.py arm "$wdt"
fi
s systemd-run --on-active=2 systemctl reboot >/dev/null
EOF
)

if [[ -n ${COLLECT_ONLY:-} ]]; then
  # The boot was already started (or this script was interrupted after it): only wait and collect.
  echo "[$(now)] $label: COLLECT_ONLY, waiting for $host"
  start=$(date +%s)
  boot_t=${BOOT_EPOCH:-$(( start - 900 ))}   # when the boot began (epoch); default: 15 min ago
else
boot_t=$(date +%s)
if (( wdt > 0 )); then /usr/bin/scp -q "$root/tools/wdt.py" "$host:hackintosh-usb/wdt.py"; fi
echo "[$(now)] $label: setting BootNext$( (( wdt > 0 )) && echo " + watchdog ${wdt}s") and rebooting $host"
"${ssh[@]}" "bash -s -- '$label' '$wdt'" <<<"$RS"$'\n'"$remote_boot"
mkdir -p "$root/logs/$label"
echo "$(now)  started test of $label (watchdog ${wdt}s)" >> "$root/logs/$label/TESTS.txt"

echo "[$(now)] waiting for $host to go down"
for _ in $(seq 60); do "${ssh[@]}" true 2>/dev/null || break; sleep 2; done
start=$(date +%s)
echo "[$(now)] down; waiting for Fedora (the watchdog resets a hung macOS)"
fi
# The SER9 has no Ethernet cable (Fedora is on Wi-Fi), so macOS can't be seen on the LAN; success
# is judged afterwards from the macOS log recovered from RAM. Poll SSH often: every second Fedora
# runs before the RAM scan is a second of RAM being reused.
until "${ssh[@]}" true 2>/dev/null; do sleep 5; done
echo "[$(now)] Fedora is back ($(( $(date +%s) - start ))s after reboot)"

# First, before RAM gets reused: look for the hung macOS boot's kernel log in physical memory.
rs="$root/logs/$label/ramscan-$(TZ=Asia/Dhaka date '+%Y-%m-%d-%H%M%S')"
mkdir -p "$rs"
/usr/bin/scp -q "$root/tools/ramscan.py" "$host:hackintosh-usb/ramscan.py" || true
"${ssh[@]}" "$RS; "'d=$(mktemp -d); s python3 -I ~/hackintosh-usb/ramscan.py "$d" >&2; s tar -C "$d" -cf - . ; s rm -rf "$d"' \
  2> "$rs/scan.txt" | tar --warning=no-timestamp -C "$rs" -xf - || true
cat "$rs/scan.txt"
reason=$("${ssh[@]}" 'journalctl -k -b --no-pager | grep -m1 "Previous system reset reason"' 2>/dev/null | sed 's/.*kernel: //')
echo "[$(now)] ${reason:-no reset reason logged}"
echo "$(now)  ${reason:-no reset reason logged}" >> "$root/logs/$label/TESTS.txt"
python3 -I "$root/tools/redact.py" "$rs" >/dev/null || true
# The recovered text holds macOS's own syslog ("Mon DD HH:MM:SS host proc[pid]: ...") and kernel
# lines; keep them as one sorted timeline (deduplicated) next to the raw clusters.
grep -h -E '^(Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec) +[0-9]+ [0-9:]{8} ' "$rs"/cluster*.txt 2>/dev/null \
  | sort -u > "$rs/TIMELINE.txt" || true
# RAM keeps text from earlier boots too: keep only lines stamped after this boot began (macOS logs
# in UTC), the rest goes to TIMELINE-older.txt, so an old run can't count as this run's success.
python3 -I - "$rs/TIMELINE.txt" "$boot_t" <<'PY' || true
import sys, time, calendar
path, t0 = sys.argv[1], int(sys.argv[2]) - 60
year = time.gmtime().tm_year
new, old = [], []
for line in open(path, errors="replace"):
    try:
        t = calendar.timegm(time.strptime(f"{year} {line[:15]}", "%Y %b %d %H:%M:%S"))
    except ValueError:
        old.append(line); continue
    (new if t >= t0 else old).append(line)
open(path, "w").writelines(new)
open(path.replace("TIMELINE.txt", "TIMELINE-older.txt"), "w").writelines(old)
print(f"timeline: {len(new)} lines from this boot, {len(old)} older lines set aside", file=sys.stderr)
PY
echo "[$(now)] recovered $(wc -l < "$rs/TIMELINE.txt") syslog lines; last: $(tail -1 "$rs/TIMELINE.txt" | cut -c1-120)"
# Success = the macOS Recovery UI ran (the SER9 has no Ethernet cable, so the LAN check can't see it).
if grep -q -E ' (Language Chooser|Installer Progress|Recovery|macOS Utilities)\[[0-9]+\]' "$rs/TIMELINE.txt"; then
  ui=$(grep -m1 -E ' (Language Chooser|Installer Progress|Recovery|macOS Utilities)\[[0-9]+\]' "$rs/TIMELINE.txt" | cut -c1-160)
  echo "$(now)  SUCCESS (RAM log): macOS Recovery UI ran: $ui" | tee -a "$root/logs/$label/SUCCESS" >> "$root/logs/$label/TESTS.txt"
  echo "[$(now)] SUCCESS: $ui"
fi
sleep 2

# Make sure the watchdog is stopped again under Fedora (sp5100_tco's probe stops it; load it if needed).
"${ssh[@]}" "$RS; "'lsmod | grep -q sp5100_tco || s modprobe sp5100_tco; s python3 -I ~/hackintosh-usb/wdt.py status 2>/dev/null' || true
"$root/tools/collect-nvram.sh" "$label" "$host" || echo "warning: NVRAM collection failed"
"$root/tools/collect-logs.sh" "$host"
echo "$(now)  Fedora back after $(( $(date +%s) - start ))s, logs collected" >> "$root/logs/$label/TESTS.txt"
echo "[$(now)] done: logs/$label/ and logs/INDEX.md"
