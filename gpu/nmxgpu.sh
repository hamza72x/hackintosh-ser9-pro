#!/usr/bin/env bash
# Build and install NMXGPU (the Radeon 890M driver: Linux amdgpu on xnu through FreeBSD drm-kmod + LinuxKPI) ON THE MAC.
#
#   gpu/nmxgpu.sh sources              clone the fork and the two FreeBSD trees at the pinned revisions, set up the tree
#   gpu/nmxgpu.sh build                compile the driver (~900 sources), the runtime, and link NMXGPU.kext (AMD only)
#   gpu/nmxgpu.sh install <fw-dir>     firmware -> /Library/NullMoth/firmware, kext -> /Library/Extensions, rebuild AuxKC (sudo)
#   gpu/nmxgpu.sh uninstall            remove the kext and rebuild the AuxKC (sudo)
#
# Pins (found 2026-12-01; the fork does not record the two FreeBSD revisions it was built against):
#   fork      thanhnndev/nvidia-macos-driver tag ga403wm-890m-out53 (bdcef38, 2026-11-27)
#   drm-kmod  7a1918c2fe (2026-10-17): the 45 patches replay with --fuzz=0; master after 2026-11-04 changes linux/fb.h
#   LinuxKPI  freebsd-src 59642e07f427 (2026-10-17): the next commit adds uuid_t helpers that clash with the port's own
# Our changes to the fork: gpu/patches/*.patch. Needs the Command Line Tools (Kernel.framework, libkmod).
# Owner's SIP decision (2026-12-01): csr-active-config 0x201 so a self-built kext loads from the AuxKC.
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
  for p in "$HERE"/patches/*.patch; do git -C "$D/nmx-fork" apply "$p"; done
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

auxkc() {
  sudo kmutil create -n aux --volume-root / --allow-missing-kdk --kernel /System/Library/Kernels/kernel \
    -B /System/Library/KernelCollections/BootKernelExtensions.kc \
    -S /System/Library/KernelCollections/SystemKernelExtensions.kc --repository /Library/Extensions \
    -A /Library/KernelCollections/AuxiliaryKernelExtensions.kc -z || [ $? -eq 28 ]   # 28 = takes effect at reboot
}

install() {
  local fw=${1:?firmware dir (holds amdgpu/*.bin)}
  sudo mkdir -p /Library/NullMoth/firmware/amdgpu
  sudo cp "$fw"/amdgpu/*.bin /Library/NullMoth/firmware/amdgpu/
  sudo rm -rf /Library/Extensions/NMXGPU.kext
  sudo cp -R "$GPU_SRC/out/NMXGPU.kext" /Library/Extensions/
  sudo chown -R root:wheel /Library/Extensions/NMXGPU.kext
  auxkc
}

uninstall() { sudo rm -rf /Library/Extensions/NMXGPU.kext; auxkc; }

"${1:?usage: $0 sources|build|install <fw-dir>|uninstall}" "${@:2}"
