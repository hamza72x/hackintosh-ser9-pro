#!/usr/bin/env bash
# Boot-time helpers for the 890M stack ON THE MAC (sudo). Nothing here needs a login or the network.
#
#   gpu/boot-helpers.sh install     installs the default set: ws-sandbox-dri gpu-oneshot wdt-pet nmx-flip gpu-default
#                                   (HX_DAEMONS="a b ..." picks others). ws-sandbox-dri reboots the Mac once.
#   gpu/boot-helpers.sh uninstall
#
# local.hx370.ws-sandbox-dri (one shot, RunAtLoad): adds one rule to WindowServer's sandbox profile so RADV in
#   WindowServer can open /dev/dri (without it CoreDisplay logs "Failed to create MetalDevice"; GA403WM fresh-install
#   lessons 2026-11-07), compiles the patched profile against the original first, blesses a new boot snapshot (needs
#   SIP 0x800, part of 0x0A43), re-arms NMXAccel for the next boot and reboots once. Adapted from GA403WM's
#   scripts/ws-sandbox/ws-sandbox-dri.sh (BSD-3-Clause-Clear). Undo: boot the previous sealed snapshot
#   (sudo bless --mount / --last-sealed-snapshot) or reinstall macOS.
# local.hx370.gpu-oneshot (every boot, at once): removes a one-shot "nmxamd=1" from NVRAM boot-args, so a GPU test boot
#   that freezes is followed by a normal boot (needs OpenCore variant AUTO-TEST: boot-args owned by NVRAM).
# local.hx370.nmxaccel-rearm (every boot, after 180 s of uptime): NMXAccel starts only when NVRAM nmxaccel-arm=1 and
#   consumes the flag (gpu/patches/0002); this puts it back after a boot that stayed up, so a boot that crashes during
#   the GPU takeover is followed by one without NMXAccel instead of another crash.
# local.hx370.wdt-pet (GPU test boots only): keeps the chipset watchdog from firing while the network answers (see
#   gpu/wdtstop/HX370WdtStop.cpp), so a healthy test boot stays up for live userland work over SSH.
# local.hx370.nmx-flip (GPU boots only): turns on NMXAccel's zero-copy page flips (TRIED #64).
# local.hx370.gpu-default (every boot): GPU desktop by default; stops the watchdog once a GPU boot is healthy, re-arms
#   the GPU for the next boot, and gives up after 3 failed GPU boots in a row (TRIED #65).
# local.hx370.ws-after-pipe (GPU boots only, DO NOT INSTALL: TRIED #61): restarts WindowServer once after NMXAccel's
#   display pipe is armed. At the login window this leaves loginwindow half-connected and looping through fast logouts;
#   since NMXGPU owns the external display (TRIED #59-60) WindowServer binds to the pipe without it.
set -euo pipefail
D=/Library/HX370; LD=/Library/LaunchDaemons

install() {
  sudo mkdir -p "$D"
  sudo tee "$D/ws-sandbox-dri.sh" >/dev/null <<'EOS'
#!/bin/bash
set -u
LABEL=local.hx370.ws-sandbox-dri; ROOT=/Library/HX370
MARK=';; hx370: RADV in WindowServer reaches the Radeon 890M through the DRM nodes'
RULE='(allow file-read* file-write* file-ioctl (subpath "/dev/dri"))'
REL=System/Library/Sandbox/Profiles/com.apple.WindowServer.sb
MNT=/System/Volumes/Update/mnt1
exec >>"$ROOT/ws-sandbox-dri.log" 2>&1
echo "== $(date '+%F %T')"; set -x; cd /
finish() { echo "$1" | tee "$ROOT/ws-sandbox-dri.status"; /bin/launchctl disable "system/$LABEL" 2>/dev/null; /bin/rm -f "/Library/LaunchDaemons/$LABEL.plist"; }
if grep -qF "$MARK" "/$REL"; then finish "PATCHED (in the booted snapshot)"; exit 0; fi
sleep 5; csrutil status; csrutil authenticated-root status
SNAP=$(mount | awk '$3 == "/" {print $1; exit}'); VOL=$(echo "$SNAP" | sed -E 's/(disk[0-9]+s[0-9]+)s[0-9]+$/\1/')
[ -b "$VOL" ] || { finish "FAILED: no system volume device ($SNAP)"; exit 0; }
mkdir -p "$MNT"; mount | grep -q " on $MNT " || /sbin/mount -o nobrowse -t apfs "$VOL" "$MNT" || { finish "FAILED: mount $VOL"; exit 0; }
P="$MNT/$REL"; [ -f "$P" ] || { finish "FAILED: no $P"; exit 0; }
BK="$ROOT/ws-sandbox-backup-$(date -u +%Y%m%dT%H%M%SZ)"; mkdir -p "$BK"; cp -p "$P" "$BK/"
if ! grep -qF "$MARK" "$P"; then
  T=$(mktemp /private/tmp/ws.sb.XXXX); { cat "$P"; printf '\n%s\n%s\n' "$MARK" "$RULE"; } >"$T"
  A="-D HOME=/var/empty -D TMPDIR=/private/tmp -D DARWIN_CACHE_DIR=/private/tmp"
  /usr/bin/sandbox-exec $A -f "$P" /usr/bin/true; r0=$?; /usr/bin/sandbox-exec $A -f "$T" /usr/bin/true; r1=$?
  [ "$r0" = "$r1" ] || { rm -f "$T"; /sbin/umount "$MNT"; finish "FAILED: patched profile compiles differently ($r0/$r1)"; exit 0; }
  cat "$T" >"$P"; rm -f "$T"
fi
/usr/sbin/bless --folder "$MNT/System/Library/CoreServices" --bootefi --create-snapshot; rb=$?
[ $rb = 0 ] || { finish "FAILED: bless --create-snapshot $rb"; exit 0; }
/usr/sbin/nvram nmxaccel-arm=1
finish "SNAPSHOT MADE; NMXAccel re-armed; rebooting"
sync; /sbin/shutdown -r now
EOS
  sudo tee "$D/nmxaccel-rearm.sh" >/dev/null <<'EOS'
#!/bin/bash
# re-arm NMXAccel for the next boot once this boot has stayed up 180 s (a crash during takeover never gets here)
sleep 180
/usr/sbin/nvram nmxaccel-arm=1 && echo "$(date '+%F %T') re-armed" >> /Library/HX370/nmxaccel-rearm.log
EOS
  sudo tee "$D/gpu-oneshot.sh" >/dev/null <<'EOS'
#!/bin/bash
# One-shot GPU test boots: boot-args live in NVRAM (OpenCore variant AUTO-TEST leaves them alone). A test sets
# "nmxamd=1"; this runs at every boot and takes it out again, so a test boot that freezes (and is reset by the
# watchdog) is followed by a normal boot.
BA=$(/usr/sbin/nvram boot-args 2>/dev/null | cut -f2-)
case " $BA " in *" hxtest=1 "*)
  NEW=$(echo " $BA " | sed -e 's/ nmxamd=1 / /' -e 's/ hxtest=1 / /' -e 's/^ *//' -e 's/ *$//')
  /usr/sbin/nvram boot-args="$NEW"
  echo "$(date '+%F %T') GPU test boot: consumed nmxamd=1 hxtest=1 (boot-args now: $NEW)" >> /Library/HX370/gpu-oneshot.log ;;
esac
EOS
  sudo tee "$D/wdt-pet.sh" >/dev/null <<'EOS'
#!/bin/bash
# GPU test boots only: restart the chipset watchdog (HX370WdtStop's sysctl) every 20 s while the default gateway
# answers. A healthy, reachable test boot stays up for live work; a frozen or unreachable one is reset within 300 s.
/usr/sbin/sysctl -n kern.bootargs | grep -q 'hxtest=1' || exit 0
while true; do
  GW=$(/sbin/route -n get default 2>/dev/null | awk '/gateway:/{print $2}')
  if [ -n "$GW" ] && /sbin/ping -c1 -t2 "$GW" >/dev/null 2>&1; then
    /usr/sbin/sysctl -w debug.hx370_wdt_pet=1 >/dev/null 2>&1 && date +%s > /Library/HX370/wdt-pet.last
  fi
  sleep 20
done
EOS
  sudo tee "$D/ws-after-pipe.sh" >/dev/null <<'EOS'
#!/bin/bash
# GPU boots only (nmxamd=1): WindowServer starts before NMXGPU publishes its framebuffer (~37 s) and builds its display
# list without NMXAccel's display pipe, so it renders on the GPU but never presents. Once the pipe is armed, restart
# WindowServer once so CoreDisplay binds the desktop to it. Runs before the login in practice (the pipe arms ~38 s).
/usr/sbin/sysctl -n kern.bootargs | grep -q 'nmxamd=1' || exit 0
L=/Library/HX370/ws-after-pipe.log
for i in $(seq 1 240); do /usr/sbin/nvram nmxaccel-stage 2>/dev/null | grep -q PIPE-ARMED && break; sleep 1; done
/usr/sbin/nvram nmxaccel-stage 2>/dev/null | grep -q PIPE-ARMED || { echo "$(date '+%F %T') pipe never armed" >> $L; exit 0; }
sleep 3
echo "$(date '+%F %T') pipe armed; WindowServer pid $(pgrep -x WindowServer) started $(ps -o lstart= -p $(pgrep -x WindowServer)); restarting it once" >> $L
/usr/bin/killall -HUP WindowServer
EOS
  sudo tee "$D/nmx-flip.sh" >/dev/null <<'EOS'
#!/bin/bash
# GPU boots: turn on NMXAccel's zero-copy page flips (debug.nmxaccel_flip=1: the display scans WindowServer's surface
# directly). The default 0 copies every 4K frame with the CPU, ~3.6 s a frame on this machine (black, frozen desktop).
# NMXAccel's sysctls appear when its kext loads, which can be after launchd starts this: wait up to 240 s.
# Adapted from GA403WM's scripts/nmx-flip/boot/nmx-flip-default.sh (BSD-3-Clause-Clear), which defaults to mode 2.
/usr/sbin/sysctl -n kern.bootargs | grep -q 'nmxamd=1' || exit 0
MODE=1
for i in $(seq 1 480); do
  if /usr/sbin/sysctl -n debug.nmxaccel_flip >/dev/null 2>&1; then
    /usr/sbin/sysctl -w debug.nmxaccel_flip=$MODE >/dev/null
    echo "$(date '+%F %T') flips mode $MODE after $((i / 2)) s" >> /Library/HX370/nmx-flip.log; exit 0
  fi
  /usr/bin/perl -e 'select(undef,undef,undef,0.5)'
done
echo "$(date '+%F %T') debug.nmxaccel_flip never appeared" >> /Library/HX370/nmx-flip.log
EOS
  sudo tee "$D/gpu-default.sh" >/dev/null <<'EOS'
#!/bin/bash
# Every boot: the GPU desktop is the default, with a way back.
# - GPU boot (nmxamd=1): once it is healthy (180 s up, NMXAccel's pipe armed, flips latching, WindowServer running) stop
#   the chipset watchdog for this boot (HX370WdtStop's debug.hx370_wdt_stop) and arm the GPU again for the next boot.
#   A GPU boot that freezes never gets here: the watchdog resets it, and gpu-oneshot already took the flags out.
# - Normal boot: if a GPU boot was pending, it failed: count it. Below 3 failures in a row arm the GPU for the next
#   boot (the takeover freeze is intermittent), else stay on the normal desktop until `sudo nvram -d hx-gpu-fails`.
# Off switch: touch /Library/HX370/gpu-default.off
L=/Library/HX370/gpu-default.log; NV=/usr/sbin/nvram; SC=/usr/sbin/sysctl
log() { echo "$(date '+%F %T') $*" >> $L; }
[ -e /Library/HX370/gpu-default.off ] && { log "off (gpu-default.off)"; exit 0; }
arm_next() {
  cur=$($NV boot-args 2>/dev/null | cut -f2-)
  case " $cur " in *" nmxamd=1 "*) ;; *) $NV boot-args="$(echo "$cur nmxamd=1 hxtest=1" | sed 's/^ *//')";; esac
  $NV nmxaccel-arm=1; $NV hx-gpu-pending=1
}
up() { echo $(( $(date +%s) - $($SC -n kern.boottime | sed -E 's/^.*sec = ([0-9]+),.*$/\1/') )); }
fails=$($NV hx-gpu-fails 2>/dev/null | cut -f2); fails=${fails:-0}
case " $($SC -n kern.bootargs) " in
*" nmxamd=1 "*)
  for i in $(seq 1 600); do
    if [ "$(up)" -ge 180 ] && $NV nmxaccel-stage 2>/dev/null | grep -q PIPE-ARMED &&
       [ "$($SC -n debug.nmxaccel_flip_latched 2>/dev/null || echo 0)" -gt 0 ] && /usr/bin/pgrep -x WindowServer >/dev/null &&
       # TRIED #98: WindowServer can start before NMXGPU's framebuffer and settle on a virtual 1280x1024 display
       # (pipe armed, flips latched, but no real screen); then System Information lists no display resolution
       /usr/sbin/system_profiler SPDisplaysDataType 2>/dev/null | grep -q -E "Resolution: [0-9]+ x [0-9]+"; then
      $SC -w debug.hx370_wdt_stop=1 >/dev/null 2>&1; w=$?
      $NV hx-gpu-fails=0; arm_next
      log "GPU boot healthy at $(up) s: watchdog stop rc $w, GPU armed for the next boot"; exit 0
    fi
    # Not healthy at 330 s: the machine is up but has no desktop (TRIED #93: NMXAccel's pipe registration and Apple's
    # GPUWrangler deadlocked while WindowServer started). The kernel already stopped the watchdog at 150 s and the network
    # still answers, so nothing else would ever recover it. Restart without waiting for processes; the chipset watchdog
    # (armed through HX370Idle) resets the machine if the restart itself hangs on the deadlocked driver. The flags are
    # gone already (gpu-oneshot) and hx-gpu-pending stays 1, so the next boot is normal and counts this failure.
    if [ "$(up)" -ge 330 ]; then
      st=$($NV nmxaccel-stage 2>/dev/null | cut -f2 | tr '|' '\n' | tail -1)
      $SC -w debug.hx370_idle_wdt=90 >/dev/null 2>&1; w=$?
      log "GPU boot not healthy at $(up) s (last NMXAccel stage: $st): restarting into a normal boot (watchdog arm rc $w)"
      sync; /sbin/reboot -q; sleep 600; exit 1
    fi
    sleep 5
  done ;;
*)
  sleep 60   # gpu-oneshot runs first at boot; arming before it would be undone
  if [ "$($NV hx-gpu-pending 2>/dev/null | cut -f2)" = "1" ]; then
    fails=$((fails + 1)); $NV hx-gpu-fails=$fails; $NV -d hx-gpu-pending; log "previous GPU boot failed ($fails in a row)"
  fi
  if [ "$fails" -lt 3 ]; then arm_next; log "normal boot: GPU armed for the next boot"
  else log "$fails failed GPU boots in a row: staying on the normal desktop (sudo nvram -d hx-gpu-fails to retry)"; fi ;;
esac
EOS
  sudo tee "$D/cpu-perf.sh" >/dev/null <<'EOS'
#!/bin/bash
# Every boot (TRIED #94): CPU boost. AmdCppc's CPPC on with EPP 0 lets the Zen 5 cores reach 5.1 GHz (they sat at their
# 2.0 GHz base); HX370Idle puts idle cores in CC6 and hints the scheduler to idle Zen 5 cores before the 3.3 GHz Zen 5c
# ones. Registering HX370Idle's idle hook is the one step that can panic (a macOS update with another CPU PM interface
# version): hx-idle-try stays set in NVRAM while it is tried, so after a boot that died there only CPPC is turned on.
# Off switch: touch /Library/HX370/cpu-perf.off
L=/Library/HX370/cpu-perf.log; NV=/usr/sbin/nvram; SC=/usr/sbin/sysctl
log() { echo "$(date '+%F %T') $*" >> $L; }
[ -e /Library/HX370/cpu-perf.off ] && { log "off (cpu-perf.off)"; exit 0; }
sleep 30
$SC -w debug.amdcppc.cppc=1 >/dev/null 2>&1; c=$?; $SC -w debug.amdcppc.epp=0 >/dev/null 2>&1; e=$?
if [ "$($NV hx-idle-try 2>/dev/null | cut -f2)" = "1" ]; then
  # a restart during the 90 s below also leaves the flag; only a kernel panic report since the last run means it died
  if [ -n "$(find /Library/Logs/DiagnosticReports -name '*.panic' -newer $L 2>/dev/null | head -1)" ]; then
    log "CPPC rc $c/$e; previous boot panicked while enabling HX370Idle: CC6 idle and core preference stay off (sudo nvram -d hx-idle-try to retry)"
    exit 0
  fi
  log "previous boot was restarted while enabling HX370Idle (no panic report): enabling again"
fi
$NV hx-idle-try=1; sync
$SC -w debug.hx370_idle=1 >/dev/null 2>&1; i=$?
$SC -w debug.hx370_idle_prefer=1 >/dev/null 2>&1; p=$?
sleep 90
$NV -d hx-idle-try
log "CPPC rc $c/$e, CC6 idle rc $i, core preference rc $p: $($SC -n debug.hx370_idle_stats 2>/dev/null)"
EOS
  sudo install -m 755 "$(cd "$(dirname "$0")" && pwd)/fix-gpu.sh" "$D/fix-gpu.sh"   # owner's recovery after an NVRAM reset
  sudo chmod 755 "$D/ws-sandbox-dri.sh" "$D/nmxaccel-rearm.sh" "$D/gpu-oneshot.sh" "$D/wdt-pet.sh" "$D/ws-after-pipe.sh" "$D/nmx-flip.sh" "$D/gpu-default.sh" "$D/cpu-perf.sh"
  for name in ${HX_DAEMONS:-ws-sandbox-dri gpu-oneshot wdt-pet nmx-flip gpu-default cpu-perf}; do
    sudo tee "$LD/local.hx370.$name.plist" >/dev/null <<EOP
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>local.hx370.$name</string>
  <key>ProgramArguments</key><array><string>$D/$name.sh</string></array>
  <key>RunAtLoad</key><true/>
</dict></plist>
EOP
    sudo chown root:wheel "$LD/local.hx370.$name.plist"; sudo chmod 644 "$LD/local.hx370.$name.plist"
  done
  sudo chown -R root:wheel "$D"
  ls -la "$D" "$LD" | grep -i hx370
}

uninstall() { sudo rm -f "$LD"/local.hx370.*.plist; sudo rm -rf "$D"/*.sh; echo removed; }

"${1:?usage: $0 install|uninstall}"
