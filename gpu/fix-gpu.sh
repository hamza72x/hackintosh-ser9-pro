#!/bin/bash
# Bring the GPU desktop back after an NVRAM reset (or anything that leaves macOS on the 1080p fallback).
#   sudo /Library/HX370/fix-gpu.sh
# An NVRAM reset (stuck boots, a firmware reset, "Reset NVRAM" in the picker) clears three things the GPU setup needs:
#   1. the boot-args: AMFI off (the Metal plugin needs it), nmxmode=maxhz (4K 120 Hz), and the GPU boot flags;
#   2. the approval of the GPU drivers: macOS then rebuilds its driver collection without NMXGPU/NMXAccel/NMXAGDC,
#      and every boot falls back to the 1080p screen (or a frozen low-res one) whatever the boot-args say;
#   3. the safety net's failure counter state.
# This puts 1 and 3 back, asks macOS to load the drivers (which brings up the Allow button for 2) and says what to do.
set -u
[ "$(id -u)" = 0 ] || { echo "run with sudo: sudo $0"; exit 1; }
ARGS="keepsyms=1 debug=0x100 amfi_get_out_of_my_way=0x1 amfi=0x80 ipc_control_port_options=0 shda-lang=en nmxmode=maxhz"
nvram boot-args="$ARGS nmxamd=1 hxtest=1"
nvram nmxaccel-arm=1
nvram hx-gpu-fails=0
nvram -d hx-idle-try 2>/dev/null
rm -f /Library/HX370/gpu-default.off
echo "boot-args: $(nvram boot-args | cut -f2-)"
need=0
for k in NMXGPU NMXAccel NMXAGDC; do
  r=$(kmutil load -p /Library/Extensions/$k.kext 2>&1 | tail -1)
  case "$r" in
    *"not approved"*) need=1; echo "$k: needs approval" ;;
    *"requires a reboot"*|*"already loaded"*|"") echo "$k: approved" ;;
    *) echo "$k: $r" ;;
  esac
done
if [ $need = 1 ]; then
  echo
  echo "Now: System Settings -> Privacy & Security -> scroll down -> Allow (choose 'Not Now' if it asks to restart)."
  echo "Then run this again; when all three say 'approved', restart."
else
  echo
  echo "All set. Restart: the GPU desktop (4K 120 Hz, HiDPI, CPU boost) comes back on the next boot."
fi
