#!/usr/bin/env bash
# Build RADV (Mesa's Vulkan driver for AMD) and libdrm for the 890M ON THE MAC: the Vulkan driver the Metal plugin runs
# on. Pins: Mesa bffd919, libdrm b97cbde, glslang 16.6.0, Python 3.12 (uv) for Meson.
#
#   gpu/radv.sh sources     clone Mesa + libdrm at the pins and apply gpu/patches/mesa and gpu/patches/libdrm
#   gpu/radv.sh tools       uv + Python 3.12 venv (meson, ninja, mako, cmake), glslang 16.6.0
#   gpu/radv.sh build       libdrm -> $R/drm-inst, RADV -> $R/mesa/build/src/amd/vulkan/libvulkan_radeon.dylib
#
# The Mesa patch is Mesa's macOS port as carried by the GA403WM project (NVMTL surface list, drm-shim for Darwin, futexes) plus
# our nmxmap change (radv maps buffer objects through NMXGPU's mmap ioctl). The libdrm patch teaches libdrm NMXGPU's clone-node
# device numbers (docs/TRIED.md #47-48), the libdrm patch; without it RADV finds zero GPUs.
set -euo pipefail
HERE=$(cd "$(dirname "$0")" && pwd)
D=${NMX_DEVELOP:-$HOME/develop}; R=$D/radv
MESA=bffd919 LIBDRM=b97cbde GLSLANG=16.6.0

sources() {
  mkdir -p "$R"
  [ -d "$R/mesa" ] || git clone -q --filter=blob:none https://gitlab.freedesktop.org/mesa/mesa.git "$R/mesa"
  git -C "$R/mesa" checkout -q -f "$MESA" && git -C "$R/mesa" clean -fdq src
  git -C "$R/mesa" apply "$HERE/patches/mesa/0001-radv-macos.patch"
  [ -d "$R/drm" ] || git clone -q --filter=blob:none https://gitlab.freedesktop.org/mesa/drm.git "$R/drm"
  git -C "$R/drm" checkout -q -f "$LIBDRM"
  git -C "$R/drm" apply "$HERE/patches/libdrm/0001-darwin-clone-node-minors.patch"
  echo "sources ready: mesa $MESA, libdrm $LIBDRM (patched)"
}

tools() {
  [ -x "$HOME/.local/bin/uv" ] || { curl -LsSf https://astral.sh/uv/install.sh -o /tmp/uv-install.sh && env UV_NO_MODIFY_PATH=1 sh /tmp/uv-install.sh; }
  "$HOME/.local/bin/uv" python install 3.12
  [ -x "$R/venv/bin/meson" ] || { "$HOME/.local/bin/uv" venv --python 3.12 "$R/venv" &&
    VIRTUAL_ENV=$R/venv "$HOME/.local/bin/uv" pip install -q --python "$R/venv/bin/python" meson ninja mako pyyaml packaging cmake; }
  export SDKROOT=$(xcrun --sdk macosx --show-sdk-path) PATH=$R/venv/bin:/usr/bin:/bin
  if [ ! -x "$R/glslang-inst/bin/glslangValidator" ]; then
    [ -d "$R/glslang" ] || git clone -q --depth 1 --branch "$GLSLANG" https://github.com/KhronosGroup/glslang.git "$R/glslang"
    cmake -S "$R/glslang" -B "$R/glslang/build" -DCMAKE_BUILD_TYPE=Release -DENABLE_OPT=OFF -DGLSLANG_TESTS=OFF \
      -DBUILD_TESTING=OFF -DCMAKE_INSTALL_PREFIX="$R/glslang-inst" >/dev/null
    cmake --build "$R/glslang/build" --parallel "$(sysctl -n hw.ncpu)" >/dev/null && cmake --install "$R/glslang/build" >/dev/null
  fi
  "$R/glslang-inst/bin/glslangValidator" --version | head -1
}

build() {
  export SDKROOT=$(xcrun --sdk macosx --show-sdk-path) PATH=$R/venv/bin:$R/glslang-inst/bin:/usr/bin:/bin \
         PKG_CONFIG_LIBDIR=$R/drm-inst/lib/pkgconfig PKG_CONFIG_PATH=
  cd "$R/drm"
  rm -rf build && meson setup build --prefix="$R/drm-inst" --buildtype=release -Damdgpu=enabled -Dradeon=disabled \
    -Dintel=disabled -Dnouveau=disabled -Dvmwgfx=disabled -Dvc4=disabled -Detnaviv=disabled -Dexynos=disabled \
    -Domap=disabled -Dtegra=disabled -Dcairo-tests=disabled -Dman-pages=disabled -Dvalgrind=disabled -Dtests=false \
    -Dinstall-test-programs=false >/dev/null
  ninja -C build install >/dev/null
  cd "$R/mesa"
  rm -rf build && meson setup build --prefix="$R/mesa-inst" --buildtype=release -Dvulkan-drivers=amd -Dvideo-codecs=all \
    -Dgallium-drivers= -Dplatforms= -Dllvm=disabled -Dglx=disabled -Degl=disabled -Dgles1=disabled -Dgles2=disabled \
    -Dopengl=false -Dzstd=disabled -Dvalgrind=disabled -Dlibunwind=disabled -Dlmsensors=disabled -Dbuild-tests=false >/dev/null
  ninja -C build src/amd/vulkan/libvulkan_radeon.dylib
  ls -la "$R/drm-inst/lib/libdrm.2.dylib" "$R/mesa/build/src/amd/vulkan/libvulkan_radeon.dylib"
}

"${1:?usage: $0 sources|tools|build}"
