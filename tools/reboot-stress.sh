#!/usr/bin/env bash
# Unattended reboot stress test of the GPU desktop: N reboots, one result line per boot.
#   tools/reboot-stress.sh [N] [ssh-host]       results in logs/STRESS/<date>.txt
# Each boot: wait until gpu-default has written its verdict (healthy / failed / normal), then record the GPU stages,
# auto-login, WindowServer crashes, flips and the chipset's reset reason. A boot that never answers within 12 min is
# recorded as "no answer" and the next reboot is attempted when it comes back.
set -u
N=${1:-10}; H=${2:-local-hx370}; OUT=logs/STRESS/$(TZ=Asia/Dhaka date +%Y%m%d-%H%M).txt
S="/usr/bin/ssh -o BatchMode=yes -o ConnectTimeout=4 $H"
echo "# reboot stress test, $N boots, started $(TZ=Asia/Dhaka date '+%F %H:%M UTC+6')" | tee "$OUT"
for i in $(seq 1 "$N"); do
  T0=$(date +%s)
  $S 'sudo -n shutdown -r now' >/dev/null 2>&1
  sleep 45; ok=0
  for j in $(seq 1 140); do
    if $S "b=\$(sysctl -n kern.boottime | sed -E 's/^.*sec = ([0-9]+),.*\$/\1/'); test \$b -gt $T0 && test \$(stat -f %m /Library/HX370/gpu-default.log) -gt \$b" 2>/dev/null; then ok=1; break; fi
    sleep 5
  done
  if [ $ok = 0 ]; then echo "$i $(TZ=Asia/Dhaka date +%H:%M) NO ANSWER after 12 min" | tee -a "$OUT"; continue; fi
  sleep 60   # cpu-perf finishes ~2 min after boot
  line=$($S 'B=$(sysctl -n kern.boottime | sed -E "s/^.*sec = ([0-9]+),.*$/\1/"); BT=$(date -r $B "+%Y-%m-%d %H:%M:%S")
    gpu=$(sysctl -n kern.bootargs | grep -c nmxamd=1)
    verdict=$(tail -1 /Library/HX370/gpu-default.log | sed -E "s/^[0-9-]+ [0-9:]+ //" | cut -c1-40)
    st=$(nvram nmxaccel-stage 2>/dev/null | grep -o -E "fb-gated|dup-pipe-dropped|regfb-dup|PIPE-ARMED" | tr "\n" ",")
    hz=$(/usr/bin/log show --start "$BT" --style compact --predicate "sender == \"NMXGPU\"" 2>/dev/null | grep -o -E "framebuffer [0-9]+x[0-9]+ at [0-9.]+ Hz" | tail -1 | sed -E "s/framebuffer //")
    cpu=$(tail -1 /Library/HX370/cpu-perf.log 2>/dev/null | grep -c "CC6 idle rc 0, core preference rc 0")
    disp=$(sudo -n launchctl asuser $(id -u) ~/develop/displays 2>/dev/null | tail -1 | grep -o -E "bounds [0-9]+x[0-9]+|px [0-9]+x[0-9]+ [0-9]+Hz" | tr "\n" " ")
    ws=$(find /Library/Logs/DiagnosticReports -name "WindowServer*" -newermt "$BT" | wc -l | tr -d " ")
    al=$(/usr/bin/log show --start "$BT" --style compact 2>/dev/null | grep -c "Autologin proceeding")
    fl=$(sysctl -n debug.nmxaccel_flip_latched 2>/dev/null || echo -)
    rr=$(ioreg -w0 -r -c HX370WdtStop -l -d 1 | sed -n "s/.*\"S5ResetReason\" = \"\(.*\)\"/\1/p")
    echo "gpu=$gpu verdict=[$verdict] stages=$st mode=[$hz] desktop=[$disp] cpu_perf=$cpu ws_crashes=$ws autologin=$al flips=$fl reset=[$rr] dock=$(pgrep -x Dock >/dev/null && echo up || echo down)"' 2>/dev/null)
  echo "$i $(TZ=Asia/Dhaka date +%H:%M) $line" | tee -a "$OUT"
done
echo "# done $(TZ=Asia/Dhaka date '+%H:%M UTC+6')" | tee -a "$OUT"
