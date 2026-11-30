#!/usr/bin/env bash
# Save Apple's NVRAM variables from the SER9 (running Fedora) into logs/<LABEL>/nvram-<time>/,
# decode a macOS panic report (aapl,panic-info) if one is there, then delete that one variable
# so a later run can't attribute it to the wrong test.
#   tools/collect-nvram.sh <LABEL> [ssh-host]
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
label=${1:?usage: $0 <LABEL> [ssh-host]}
host=${2:-local-hx370}
stamp=$(TZ=Asia/Dhaka date '+%Y-%m-%d-%H%M%S')
out="$root/logs/$label/nvram-$stamp"
mkdir -p "$out"

remote=$(cat <<'EOF'
set -e
s(){ if [ -s ~/.sudopass ]; then sudo -S -p "" "$@" < ~/.sudopass; else sudo "$@"; fi; }
cd /sys/firmware/efi/efivars
tmp=$(mktemp -d)
for f in *-7c436110-ab2a-4bbb-a880-fe41995c9f82; do [ -e "$f" ] && s cat "$f" > "$tmp/$f"; done
tar -C "$tmp" -cf - .
rm -rf "$tmp"
EOF
)
/usr/bin/ssh -o BatchMode=yes "$host" "bash -s" <<<"$remote" | tar --warning=no-timestamp -C "$out" -xf -

{
  echo "# Apple NVRAM (7C436110-AB2A-4BBB-A880-FE41995C9F82) at $stamp UTC+6"
  for f in "$out"/*-7c436110-*; do
    [[ -f $f ]] || continue
    name=$(basename "$f" | sed 's/-7c436110-ab2a-4bbb-a880-fe41995c9f82$//')
    printf '\n## %s (%s bytes)\n' "$name" "$(($(stat -c %s "$f") - 4))"
    tail -c +5 "$f" | strings -n 3 | head -20 || true
  done
} > "$out/README.txt"

panic=$(ls "$out"/aapl,panic-info-* 2>/dev/null | head -1 || true)
if [[ -n $panic ]]; then
  python3 -I "$root/tools/decode-panic.py" "$panic" > "$root/logs/$label/panic-nvram-$stamp.txt"
  echo "panic report: logs/$label/panic-nvram-$stamp.txt"
  /usr/bin/ssh -o BatchMode=yes "$host" 'f=/sys/firmware/efi/efivars/aapl,panic-info-7c436110-ab2a-4bbb-a880-fe41995c9f82; if [ -s ~/.sudopass ]; then p(){ sudo -S -p "" "$@" < ~/.sudopass; }; else p(){ sudo "$@"; }; fi; p chattr -i "$f" && p rm -f "$f"'
fi
python3 -I "$root/tools/redact.py" "$out" "$root/logs/$label" >/dev/null
echo "nvram: logs/$label/nvram-$stamp/ ($(ls "$out" | grep -c 7c436110) variables)"
