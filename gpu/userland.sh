#!/usr/bin/env bash
# Install the Metal userland for the 890M ON THE MAC (sudo), from what we built from source:
#   /Library/GPUBundles/NVMTLDriver.bundle   the Metal plugin (fork tag ga403wm-890m-plugin-a6cec1b, unity build + Vulkan-Headers)
#   /Library/GPUBundles/nvmtl/               Vulkan loader (Khronos v1.4.369), RADV + libdrm (Mesa bffd919 / libdrm b97cbde
#                                            + the fork's macOS patches + GA403WM's surface-list patch + our nmxmap patch),
#                                            the shader translator (fork translator/, Rust), radeon_icd.json
#   /Library/GPUBundles/nvmtl-allow.txt      which processes get the GPU Metal device
#
#   gpu/userland.sh install [rung1|all]     rung1 (default): only mtlprobe/nvmtltest/nvmtlrender get the device
#   gpu/userland.sh allow rung1|all         change the allow list only (all = every process, WindowServer included)
#   gpu/userland.sh uninstall
# The paths are the ones the plugin opens (plugin/nvmtl_vk.c, NVMTLLibraryLoad.m, NVMTLDevice.m).
set -euo pipefail
D=${NMX_DEVELOP:-$HOME/develop}; R=$D/radv; GB=/Library/GPUBundles; NV=$GB/nvmtl
PLUGIN=$D/plugin-890m/out/plugin/NVMTLDriver
XLATE=$D/nmx-fork/translator/target/release/libnvmtl_translate.dylib
RADV=$R/mesa/build/src/amd/vulkan/libvulkan_radeon.dylib

allow() {
  case "${1:-rung1}" in
    rung1) printf '# hx370 rung 1: only the plugin'"'"'s own test tools (mtlprobe, nvmtltest, nvmtlrender) get the GPU device\n' ;;
    all)   printf '# hx370: every process gets the GPU device\n*\n' ;;
    *) echo "allow: rung1|all"; exit 2 ;;
  esac | sudo tee "$GB/nvmtl-allow.txt" >/dev/null
  sudo chown root:wheel "$GB/nvmtl-allow.txt"; sudo chmod 644 "$GB/nvmtl-allow.txt"
  echo "allow list: ${1:-rung1}"
}

install() {
  for f in "$PLUGIN" "$XLATE" "$RADV" "$D/vk-inst/lib/libvulkan.1.dylib" "$R/drm-inst/lib/libdrm.2.dylib" \
           "$R/drm-inst/lib/libdrm_amdgpu.1.dylib"; do [ -e "$f" ] || { echo "missing $f (build it first)"; exit 1; }; done
  T=$(mktemp -d)
  mkdir -p "$T/NVMTLDriver.bundle/Contents/MacOS" "$T/nvmtl/aircache"
  cp "$PLUGIN" "$T/NVMTLDriver.bundle/Contents/MacOS/NVMTLDriver"
  /usr/libexec/PlistBuddy -c "Add :CFBundleExecutable string NVMTLDriver" -c "Add :CFBundleIdentifier string local.hx370.NVMTLDriver" \
    -c "Add :CFBundleName string NVMTLDriver" -c "Add :CFBundlePackageType string BNDL" -c "Add :CFBundleInfoDictionaryVersion string 6.0" \
    -c "Add :CFBundleVersion string 1" -c "Add :CFBundleShortVersionString string 1.0" -c "Add :NSPrincipalClass string NVMTLDevice" \
    "$T/NVMTLDriver.bundle/Contents/Info.plist" >/dev/null
  cp -L "$D/vk-inst/lib/libvulkan.1.dylib" "$T/nvmtl/libvulkan.1.dylib"; ln -s libvulkan.1.dylib "$T/nvmtl/libvulkan.dylib"
  cp "$XLATE" "$RADV" "$T/nvmtl/"
  cp -L "$R/drm-inst/lib/libdrm.2.dylib" "$R/drm-inst/lib/libdrm_amdgpu.1.dylib" "$T/nvmtl/"
  # RADV and libdrm_amdgpu find libdrm here, not in the build prefix
  for lib in "$T"/nvmtl/*.dylib; do
    install_name_tool -id "$NV/$(basename "$lib")" "$lib" 2>/dev/null || true
    for dep in $(otool -L "$lib" | awk 'NR>1{print $1}' | grep -E "drm-inst|vk-inst|@rpath/libdrm"); do
      install_name_tool -change "$dep" "$NV/$(basename "$dep")" "$lib"
    done
  done
  printf '{\n  "file_format_version": "1.0.1",\n  "ICD": { "library_path": "%s/libvulkan_radeon.dylib", "api_version": "1.4.0" }\n}\n' "$NV" > "$T/nvmtl/radeon_icd.json"
  for lib in "$T"/nvmtl/*.dylib "$T/NVMTLDriver.bundle"; do codesign --force --sign - --timestamp=none "$lib" >/dev/null 2>&1; done
  sudo mkdir -p "$GB"
  sudo rm -rf "$GB/NVMTLDriver.bundle" "$NV"
  sudo cp -R "$T/NVMTLDriver.bundle" "$T/nvmtl" "$GB/"
  sudo chown -R root:wheel "$GB/NVMTLDriver.bundle" "$NV"; sudo chmod -R go-w,a+rX "$GB/NVMTLDriver.bundle" "$NV"
  sudo chmod 1777 "$NV/aircache"   # shared shader cache, written by every Metal process
  rm -rf "$T"
  allow "${1:-rung1}"
  otool -L "$NV/libvulkan_radeon.dylib" | grep -i drm
  ls -la "$GB" "$NV"
}

uninstall() { sudo rm -rf "$GB/NVMTLDriver.bundle" "$NV" "$GB/nvmtl-allow.txt"; echo "removed"; }

"${1:?usage: $0 install [rung1|all] | allow rung1|all | uninstall}" "${@:2}"
