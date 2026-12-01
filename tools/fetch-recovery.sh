#!/usr/bin/env bash
# Download the macOS recovery image from Apple into build/com.apple.recovery.boot
# using OpenCore's macrecovery.py (from the pinned OpenCore zip, run tools/build.py first).
#   tools/fetch-recovery.sh            # macOS 15 Sequoia (recommended)
#   tools/fetch-recovery.sh tahoe      # macOS 26 Tahoe (needed for the 890M Metal driver)
#   tools/fetch-recovery.sh sonoma     # macOS 14 Sonoma
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
mr="$root/.cache/x/OpenCore-DEBUG/Utilities/macrecovery/macrecovery.py"
[[ -f $mr ]] || { echo "run tools/build.py first (it unpacks OpenCore)"; exit 1; }
out="${RECOVERY_OUT:-$root/build/com.apple.recovery.boot}"  # RECOVERY_OUT: download elsewhere while the stick is in use
case "${1:-sequoia}" in
  sequoia) args=(-b Mac-7BA5B2D9E42DDD94 -m 00000000000000000 -os latest) ;;  # iMacPro1,1 board: latest = newest 15.x
  tahoe)   args=(-b Mac-CFF7D910A743CAAF -m 00000000000000000 -os latest) ;;
  sonoma)  args=(-b Mac-827FAC58A8FDFA22 -m 00000000000000000) ;;
  *) echo "unknown version: $1 (sequoia|tahoe|sonoma)"; exit 1 ;;
esac
rm -rf "$out"; mkdir -p "$out"
# Apple's server sometimes answers 403 for a while; retry a few times.
for try in 1 2 3 4 5; do
  if python3 -I "$mr" "${args[@]}" -o "$out" download && [[ -s $out/BaseSystem.dmg ]]; then break; fi
  [[ $try == 5 ]] && { echo "error: recovery download failed 5 times"; exit 1; }
  echo "retrying in 30s ($try/5)"; sleep 30
done
echo "${1:-sequoia}" > "$out/.version"
ls -lh "$out"
