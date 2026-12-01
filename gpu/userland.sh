#!/usr/bin/env bash
# Install the Metal userland for the 890M ON THE MAC (sudo), from what we built from source:
#   /Library/GPUBundles/NVMTLDriver.bundle   the Metal plugin (fork tag ga403wm-890m-plugin-a6cec1b, unity build + Vulkan-Headers)
#   /Library/GPUBundles/nvmtl/               Vulkan loader (Khronos v1.4.369), RADV + libdrm (Mesa bffd919 / libdrm b97cbde
#                                            + the fork's macOS patches + GA403WM's surface-list patch + our nmxmap patch),
#                                            the shader translator (fork translator/, Rust), radeon_icd.json
#   /Library/GPUBundles/nvmtl-allow.txt      which processes get the GPU Metal device
#
#   gpu/userland.sh build                   Vulkan loader v1.4.369, the shader translator (Rust), the Metal plugin (fork tag
#                                           ga403wm-890m-plugin-a6cec1b + gpu/patches/plugin); needs gpu/radv.sh built first
#   gpu/userland.sh install [desktop|rung1|all]
#   gpu/userland.sh allow desktop|rung1|all change the allow list only:
#        desktop (default): WindowServer + mtlprobe; every other process uses Apple's renderer
#        rung1: only the test tools (mtlprobe, nvmtltest, nvmtlrender); all: every process (crash-loops loginwindow,
#        docs/TRIED.md #62: don't)
#   gpu/userland.sh uninstall
# The paths are the ones the plugin opens (plugin/nvmtl_vk.c, NVMTLLibraryLoad.m, NVMTLDevice.m).
set -euo pipefail
D=${NMX_DEVELOP:-$HOME/develop}; R=$D/radv; GB=/Library/GPUBundles; NV=$GB/nvmtl
PLUGIN=$D/plugin-890m/out/plugin/NVMTLDriver
XLATE=$D/nmx-fork/translator/target/release/libnvmtl_translate.dylib
RADV=$R/mesa/build/src/amd/vulkan/libvulkan_radeon.dylib

allow() {
  case "${1:-desktop}" in
    desktop) printf '# hx370: only these processes get the 890M Metal device; every other process uses Apple'"'"'s renderer\nWindowServer\nmtlprobe\n' ;;
    rung1) printf '# hx370 rung 1: only the plugin'"'"'s own test tools (mtlprobe, nvmtltest, nvmtlrender) get the GPU device\n' ;;
    all)   printf '# hx370: every process gets the GPU device\n*\n' ;;
    *) echo "allow: desktop|rung1|all"; exit 2 ;;
  esac | sudo tee "$GB/nvmtl-allow.txt" >/dev/null
  sudo chown root:wheel "$GB/nvmtl-allow.txt"; sudo chmod 644 "$GB/nvmtl-allow.txt"
  echo "allow list: ${1:-desktop}"
}

VK=v1.4.369 PLUGIN_TAG=ga403wm-890m-plugin-a6cec1b
build() {
  HERE=$(cd "$(dirname "$0")" && pwd)
  export PATH=$HOME/.cargo/bin:$R/venv/bin:/usr/bin:/bin:/usr/sbin:/sbin
  # Rust: the official rustup installer, user-local, minimal profile
  command -v cargo >/dev/null || { curl -fsSL https://sh.rustup.rs -o /tmp/rustup-init.sh && sh /tmp/rustup-init.sh -y --profile minimal --no-modify-path; }
  cd "$D"
  [ -d Vulkan-Headers ] || git clone -q --depth 1 --branch $VK https://github.com/KhronosGroup/Vulkan-Headers.git
  [ -d Vulkan-Loader ] || git clone -q --depth 1 --branch $VK https://github.com/KhronosGroup/Vulkan-Loader.git
  cmake -S Vulkan-Headers -B Vulkan-Headers/build -DCMAKE_INSTALL_PREFIX="$D/vk-inst" >/dev/null && cmake --install Vulkan-Headers/build >/dev/null
  cmake -S Vulkan-Loader -B Vulkan-Loader/build -DCMAKE_BUILD_TYPE=Release -DCMAKE_PREFIX_PATH="$D/vk-inst" \
    -DCMAKE_OSX_ARCHITECTURES=x86_64 -DBUILD_TESTS=OFF -DCMAKE_INSTALL_PREFIX="$D/vk-inst" >/dev/null
  cmake --build Vulkan-Loader/build --parallel "$(sysctl -n hw.ncpu)" >/dev/null && cmake --install Vulkan-Loader/build >/dev/null
  # the AIR -> SPIR-V shader translator (fork translator/, Rust)
  (cd "$D/nmx-fork/translator" && cargo build --release --manifest-path wrapper/Cargo.toml --target-dir target 2>&1 | tail -1)
  # the Metal plugin: its own fork tag, in a worktree so the driver checkout stays where it is
  rm -rf "$D/plugin-890m"; git -C "$D/nmx-fork" worktree prune
  git -C "$D/nmx-fork" worktree add -q -f "$D/plugin-890m" "$PLUGIN_TAG"
  for p in "$HERE"/patches/plugin/*.patch; do git -C "$D/plugin-890m" apply "$p"; done
  mkdir -p "$D/plugin-890m/out/plugin"
  xcrun clang -arch x86_64 -bundle -fobjc-arc -O1 -Wno-protocol -Wno-incomplete-implementation -I"$D/vk-inst/include" \
    -o "$D/plugin-890m/out/plugin/NVMTLDriver" "$D/plugin-890m/plugin/NVMTLDevice.m" -framework Foundation -framework Metal \
    -framework IOSurface -framework IOKit -framework CoreFoundation
  codesign --force --sign - --timestamp=none "$D/plugin-890m/out/plugin/NVMTLDriver"
  ls -la "$PLUGIN" "$XLATE" "$D/vk-inst/lib/libvulkan.1.dylib"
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
  allow "${1:-desktop}"
  otool -L "$NV/libvulkan_radeon.dylib" | grep -i drm
  ls -la "$GB" "$NV"
}

uninstall() { sudo rm -rf "$GB/NVMTLDriver.bundle" "$NV" "$GB/nvmtl-allow.txt"; echo "removed"; }

"${1:?usage: $0 build | install [desktop|rung1|all] | allow desktop|rung1|all | uninstall}" "${@:2}"
