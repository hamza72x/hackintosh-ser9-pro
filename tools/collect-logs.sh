#!/usr/bin/env bash
# Copy boot logs off the USB stick in the SER9 (while it runs Fedora) into logs/<partition label>/,
# then summarise each new OpenCore log and rebuild logs/INDEX.md.
#   tools/collect-logs.sh [ssh-host] [device]      defaults: $SER9_HOST (tools/env.sh), the first USB disk
#
# Copies from every partition: opencore-*.txt (OpenCore + boot.efi log, one per boot),
# panic-*.txt (kernel panics saved by OpenCore at the next boot), VARIANT.txt, SysReport/.
# Mounts read-only; nothing on the stick is changed. SysReport is copied without SMBIOS (board
# serials), MSDM (Windows product key), VFCT (AMD video BIOS) and BGRT (vendor logo).
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
. "$root/tools/env.sh"
host=${1:-$SER9_HOST}
dev=${2:-}
ssh=(/usr/bin/ssh -o BatchMode=yes "$host")

remote=$(cat <<'EOF'
set -e
dev=$1
[ -n "$dev" ] || dev=$(lsblk -dnpo NAME,TRAN | awk '$2=="usb"{print $1; exit}')
[ -n "$dev" ] || { echo "no USB disk found" >&2; exit 1; }
out=$(mktemp -d); m=$(mktemp -d)
for p in $(lsblk -lnpo NAME,FSTYPE "$dev" | awk '$2=="vfat"{print $1}'); do
  label=$(lsblk -no LABEL "$p" | tr -c 'A-Za-z0-9_.\n-' '_'); [ -n "$label" ] || label=$(basename "$p")
  s mount -o ro "$p" "$m"
  mkdir -p "$out/$label"
  s sh -c "cd '$m' && cp -r opencore-*.txt panic-*.txt VARIANT.txt SysReport '$out/$label/' 2>/dev/null || true"
  s umount "$m"
  s rm -rf "$out/$label/SysReport/SMBIOS" "$out/$label"/SysReport/ACPI/MSDM* "$out/$label"/SysReport/ACPI/VFCT* "$out/$label"/SysReport/ACPI/BGRT*
done
s chown -R "$(id -u):$(id -g)" "$out"
tar -C "$out" -cf - .
rm -rf "$out"; rmdir "$m"
EOF
)

tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
"${ssh[@]}" "bash -s -- '$dev'" <<<"$RS"$'\n'"$remote" | tar --warning=no-timestamp -C "$tmp" -xf -

new=()
for d in "$tmp"/*/; do
  label=$(basename "$d")
  mkdir -p "$root/logs/$label"
  [[ -f $d/VARIANT.txt ]] && cp "$d/VARIANT.txt" "$root/logs/$label/"
  [[ -d $d/SysReport ]] && { rm -rf "$root/logs/$label/SysReport"; cp -r "$d/SysReport" "$root/logs/$label/"; }
  for f in "$d"/opencore-*.txt "$d"/panic-*.txt; do
    [[ -f $f ]] || continue
    dest="$root/logs/$label/$(basename "$f")"
    [[ -f $dest ]] && continue           # already collected
    tr -d '\000' < "$f" > "$dest"         # OpenCore pads its log file with NULs
    [[ $f == */opencore-* ]] && new+=("$dest")
    echo "new: logs/$label/$(basename "$f")"
  done
done
# Logs and SysReport contain the serial, MLB, ROM and MAC: strip them before anything else
# reads or commits these files, then refuse to continue if any survived.
python3 -I "$root/tools/redact.py" "$root/logs" >/dev/null
python3 -I "$root/tools/redact.py" --check "$root/logs" || { echo "error: identity still present in logs/"; exit 1; }
if (( ${#new[@]} )); then
  python3 -I "$root/tools/summarize-oclog.py" "${new[@]}"
else
  python3 -I "$root/tools/summarize-oclog.py" --index
  echo "no new OpenCore logs"
fi
echo "index: logs/INDEX.md"
