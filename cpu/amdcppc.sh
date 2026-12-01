#!/usr/bin/env bash
# AmdCppc (thanhnndev/rog-control-macos, BSD-3-Clause-Clear): CPU performance control for Strix Point, which macOS has
# no driver for (the CPU sits near its base clock). Build ON THE MAC:
#
#   cpu/amdcppc.sh build     -> ~/develop/rog-control-macos/build/AmdCppc.kext (copy to .cache/local-kexts/ for build.py)
#
# Reviewed 2026-12-01 at bbc6d53: at load it only reads MSRs (HWCR, P-state, CPPC caps/enable/request, APERF/MPERF) and
# publishes them; it writes only when root sets a sysctl (debug.amdcppc.cppc=1, .epp=0..255, .boost, .pstate), each
# with capability checks and a readback, and refuses any CPU other than AMD family 1Ah model 24h (Strix Point). The
# same registers Linux amd-pstate uses. CPPC, once enabled, stays on until the next reset.
# Live checks: sysctl debug.amdcppc.report / .freq (per-core clock from APERF/MPERF) / .sensors (Tctl, package power).
set -euo pipefail
D=${NMX_DEVELOP:-$HOME/develop}; REV=bbc6d53
build() {
  [ -d "$D/rog-control-macos" ] || git clone -q https://github.com/thanhnndev/rog-control-macos.git "$D/rog-control-macos"
  git -C "$D/rog-control-macos" fetch -q origin && git -C "$D/rog-control-macos" checkout -q -f "$REV"
  (cd "$D/rog-control-macos" && export PATH=/Library/Developer/CommandLineTools/usr/bin:$PATH SDKROOT=$(xcrun --sdk macosx --show-sdk-path) && bash scripts/build.sh AmdCppc)
  shasum -a 256 "$D/rog-control-macos/build/AmdCppc.kext/Contents/MacOS/AmdCppc"
}
"${1:?usage: $0 build}"
