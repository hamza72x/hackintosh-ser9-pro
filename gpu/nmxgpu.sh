#!/usr/bin/env bash
# Build and install NMXGPU (the Radeon 890M driver: Linux amdgpu on xnu through FreeBSD drm-kmod + LinuxKPI) ON THE MAC.
#
#   gpu/nmxgpu.sh sources              clone the fork and the two FreeBSD trees at the pinned revisions, apply
#                                      gpu/patches/fork/*.patch, set up the tree
#   gpu/nmxgpu.sh build                compile the driver (~900 sources), the runtime, and link NMXGPU.kext (AMD only)
#   gpu/nmxgpu.sh accel                build NMXAccel.kext (IOAccelerator + display pipe) and NMXAGDC.kext from the same fork
#   gpu/nmxgpu.sh install <fw-dir>     firmware -> /Library/NullMoth/firmware; NMXGPU, NMXAccel, NMXAGDC -> /Library/Extensions,
#                                      then ask macOS to load them (sudo; approve once in System Settings -> Privacy &
#                                      Security, "Not Now", reboot). Firmware: gpu/firmware.sh
#   gpu/nmxgpu.sh uninstall            remove the three kexts (sudo; gone after the next reboot)
#
# Pins (found 2026-12-01; the fork does not record the two FreeBSD revisions it was built against):
#   fork      thanhnndev/nvidia-macos-driver tag ga403wm-890m-out53 (bdcef38, 2026-11-27)
#   drm-kmod  7a1918c2fe (2026-10-17): the 45 patches replay with --fuzz=0; master after 2026-11-04 changes linux/fb.h
#   LinuxKPI  freebsd-src 59642e07f427 (2026-10-17): the next commit adds uuid_t helpers that clash with the port's own
# Our changes to the fork: gpu/patches/fork/*.patch. Needs the Command Line Tools (Kernel.framework, libkmod).
# SIP: csr-active-config 0x0A43 (variant A2), see gpu/README.md.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
D=${NMX_DEVELOP:-$HOME/develop}
export GPU_SRC=$D/gpu-src
export PATH=/Library/Developer/CommandLineTools/usr/bin:$PATH   # the CLT SDK, whatever xcode-select says
FORK_TAG=ga403wm-890m-out53 DRM_KMOD=7a1918c2fe LINUXKPI=59642e07f427

sources() {
  mkdir -p "$D" "$GPU_SRC/kpi"
  [ -d "$D/nmx-fork" ] || git clone -q --filter=blob:none https://github.com/thanhnndev/nvidia-macos-driver.git "$D/nmx-fork"
  git -C "$D/nmx-fork" checkout -q -f "$FORK_TAG"
  for p in "$HERE"/patches/fork/*.patch; do git -C "$D/nmx-fork" apply "$p"; done
  ln -sfn "$D/nmx-fork/gpu-port/xkpi" "$GPU_SRC/xkpi"
  [ -d "$GPU_SRC/kpi/drm-kmod" ] || git clone -q --filter=blob:none https://github.com/freebsd/drm-kmod.git "$GPU_SRC/kpi/drm-kmod"
  git -C "$GPU_SRC/kpi/drm-kmod" checkout -q -f "$DRM_KMOD"
  if [ ! -d "$GPU_SRC/kpi/freebsd-src" ]; then
    git clone -q --filter=blob:none --sparse https://github.com/freebsd/freebsd-src.git "$GPU_SRC/kpi/freebsd-src"
    git -C "$GPU_SRC/kpi/freebsd-src" sparse-checkout set sys/compat sys/contrib/ck sys/contrib/dev/acpica
  fi
  git -C "$GPU_SRC/kpi/freebsd-src" checkout -q "$LINUXKPI" -- sys/compat sys/contrib/ck sys/contrib/dev/acpica
  # The build scripts expect these, which the fork does not create:
  ln -sfn kpi/drm-kmod "$GPU_SRC/drm-kmod"; ln -sfn kpi/freebsd-src "$GPU_SRC/freebsd-src"
  mkdir -p "$GPU_SRC/xkpi/fbroot" "$GPU_SRC/xkpi"/{logs,lklogs,obj,lkobj,srcobj,xnuobj}
  ln -sfn "$GPU_SRC/kpi/freebsd-src/sys/compat" "$GPU_SRC/xkpi/fbroot/compat"
  ln -sfn "$GPU_SRC/kpi/freebsd-src/sys/contrib" "$GPU_SRC/xkpi/fbroot/contrib"
  (cd "$GPU_SRC/xkpi" && python3 gen_flags.py "$GPU_SRC/kpi/drm-kmod" amd.flags)
}

build() {
  cd "$GPU_SRC/xkpi"
  ./all.sh 30
  ./rt.sh
  mkdir -p "$GPU_SRC/out"
  AMD_ONLY=1 ./kext/build.sh "$GPU_SRC/out"
}

# NMXAccel and NMXAGDC build against NVIDIA's open kernel module headers (the fork's NVRM layer); pinned tarball.
OGKM_TAG=610.57.04 OGKM_SHA=619d7b5ce1f79c3211afdbf87d02b2174d268b10d005c5b8f994be22299be681
accel() {
  if [ ! -d "$D/ogkm610/src/nvidia/generated" ]; then
    curl -fsSL -o /tmp/ogkm.tar.gz "https://github.com/NVIDIA/open-gpu-kernel-modules/archive/refs/tags/$OGKM_TAG.tar.gz"
    [ "$(shasum -a 256 /tmp/ogkm.tar.gz | cut -d' ' -f1)" = "$OGKM_SHA" ] || { echo "open-gpu-kernel-modules: SHA-256 mismatch"; exit 1; }
    tar -xzf /tmp/ogkm.tar.gz -C "$D" && rm -rf "$D/ogkm610" && mv "$D/open-gpu-kernel-modules-$OGKM_TAG" "$D/ogkm610"
  fi
  cd "$D/nmx-fork"
  rm -rf "$GPU_SRC/out/nmxaccel" "$GPU_SRC/out/nmxagdc"
  OGKM=$D/ogkm610 NM_TAHOE=1 bash build/nmxaccel_build.sh kexts/NVRM "$GPU_SRC/out/nmxaccel"
  /usr/libexec/PlistBuddy -c "Add :IOKitPersonalities:NVAccel:NMXDisplayPipeEnabled bool true" \
    "$GPU_SRC/out/nmxaccel/NMXAccel.kext/Contents/Info.plist"
  bash build/nmxagdc_build.sh kexts/NMXAGDC "$GPU_SRC/out/nmxagdc"
  shasum -a 256 "$GPU_SRC"/out/nmxaccel/NMXAccel.kext/Contents/MacOS/NMXAccel "$GPU_SRC"/out/nmxagdc/NMXAGDC.kext/Contents/MacOS/NMXAGDC
}

KEXTS="$GPU_SRC/out/NMXGPU.kext $GPU_SRC/out/nmxaccel/NMXAccel.kext $GPU_SRC/out/nmxagdc/NMXAGDC.kext"
install() {
  local fw=${1:?firmware dir (holds amdgpu/*.bin; gpu/firmware.sh fetches it)}
  sudo mkdir -p /Library/NullMoth/firmware/amdgpu
  sudo cp "$fw"/amdgpu/*.bin /Library/NullMoth/firmware/amdgpu/
  for k in $KEXTS; do
    [ -d "$k" ] || { echo "missing $k (run build and accel first)"; exit 1; }
    sudo rm -rf "/Library/Extensions/$(basename "$k")"
    sudo cp -R "$k" /Library/Extensions/
    sudo chown -R root:wheel "/Library/Extensions/$(basename "$k")"
  done
  # Loading from /Library/Extensions goes through the AuxKC: macOS asks for approval once (Privacy & Security ->
  # Allow), then needs a reboot. A rebuilt kext asks again.
  for k in $KEXTS; do sudo kmutil load -p "/Library/Extensions/$(basename "$k")" 2>&1 | grep -v "falling back" | tail -1 || true; done
  echo "approve in System Settings -> Privacy & Security, choose Not Now, then reboot"
}

uninstall() { for k in NMXGPU NMXAccel NMXAGDC; do sudo rm -rf "/Library/Extensions/$k.kext"; done; echo "removed; gone after the next reboot"; }

"${1:?usage: $0 sources|build|accel|install <fw-dir>|uninstall}" "${@:2}"
