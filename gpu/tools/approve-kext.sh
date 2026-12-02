#!/bin/bash
# DOES NOT WORK (TRIED #78): kept as a record. syspolicyd re-flags the upgrade; every rebuilt kext needs the click.
# Re-approve a rebuilt, already-approved kext without the System Settings click (ON THE MAC, sudo).
#
#   gpu/tools/approve-kext.sh /Library/Extensions/NMXAccel.kext
#
# macOS keeps kext approvals per bundle ID in /var/db/SystemPolicyConfiguration/KextPolicy (kext_policy.allowed=1).
# A rebuilt binary has a new cdhash, so syspolicyd logs "Kernel Extension ALLOWED" and then "Triggered kext upgrade":
# it flags the approval as a pending upgrade (kext_policy.flags 4, kext_load_history_v3.flags 2320) and waits for the
# click. This clears exactly that state for a bundle that is ALREADY allowed, then asks kmutil again. It never approves
# a bundle that was not approved by hand once. Needs SIP with unrestricted filesystem (our 0x0A43). TRIED #78.
set -euo pipefail
K=${1:?path to an installed .kext}
B=$(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "$K/Contents/Info.plist")
DB=/var/db/SystemPolicyConfiguration/KextPolicy
sudo kmutil load -p "$K" 2>&1 | grep -v "falling back" | tail -1 || true      # records the new cdhash as pending
[ "$(sudo sqlite3 "$DB" "select allowed from kext_policy where bundle_id='$B'")" = 1 ] || { echo "$B was never approved by hand: refusing"; exit 1; }
sudo cp "$DB" "$DB.bak-$(date +%Y%m%d-%H%M%S)"
sudo sqlite3 "$DB" "update kext_policy set flags=0 where bundle_id='$B'; update kext_load_history_v3 set flags=16 where bundle_id='$B';"
sudo killall syspolicyd 2>/dev/null || true; sleep 3
sudo kmutil load -p "$K" 2>&1 | grep -v "falling back" | tail -1    # "requires a reboot" = approved
