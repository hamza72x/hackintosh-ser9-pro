#!/usr/bin/env bash
# Fetch the Radeon 890M firmware NMXGPU loads, from linux-firmware at the commit the fork's manifest pins, and check
# each file's SHA-256 (the values below equal the fork's app/Resources/nullmoth-gpu-firmware.txt).
#
#   gpu/firmware.sh [out-dir]       default ~/develop/firmware; then: gpu/nmxgpu.sh install <out-dir>
#
# The firmware is AMD's, redistributable under LICENSE.amdgpu (fetched alongside). Runs on macOS or Linux.
set -euo pipefail
OUT=${1:-${NMX_DEVELOP:-$HOME/develop}/firmware}
REV=afabaf773c4c2e2c841429933a6a084a5af4d14d
URL=https://gitlab.com/kernel-firmware/linux-firmware/-/raw/$REV
FILES="
572872598565dc3513470de971a32bf9db301f47afeef3636345eadae33b2eee LICENSES/LICENSE.amdgpu
7f190d73029ec931ad8b5f6e125b713b300b9edc8e2e205bb23f189a7f055a95 amdgpu/dcn_3_5_dmcub.bin
469add57cafead90ab1953d6039cd8e39bc50dfd78aa5fd78f019ccf66a0af41 amdgpu/gc_11_5_0_imu.bin
338019a1fcdab39729e3f492ffc9f5970c2c81b12c8a4f431494ca28cfdadedf amdgpu/gc_11_5_0_me.bin
5e022bae6638967d82e2b1077e3024f52bc83b3cb850aa31fba51469c7517c4c amdgpu/gc_11_5_0_mec.bin
c0ae823eb2f3801ba4f0115ff79711ed90a21e224a1f6b430b65ff5496f4225f amdgpu/gc_11_5_0_mes1.bin
01fc7ba18a4d9d7e44dafc46d8c82a8573639d623e6eef1405b15f110fe3c7ec amdgpu/gc_11_5_0_mes_2.bin
82ccf0265d841351183b011a79422799431f0c11f6d11165d64d7dfe404bda31 amdgpu/gc_11_5_0_pfp.bin
0dc8b6ef5530a4a53938c8baa0d49cd458607d95233237859fa98d44feb3e985 amdgpu/gc_11_5_0_rlc.bin
d54846f099aaa5f4f93c024cc64ce476ff569a2eacc033bee022f25391f9b19c amdgpu/psp_14_0_0_ta.bin
da82e510ba90b3939656ecd2092870e5eef1c1b71ad2a4b776bc9e57bae1f05f amdgpu/psp_14_0_0_toc.bin
85f9f3714de68eee74cdf4852d709bc36a5c73a00e943b707bc2ce10d6b7bab4 amdgpu/sdma_6_1_0.bin
0317ff9e75c9feefaf7511913347522fd5e0543654b58ad48cf696e389178560 amdgpu/vcn_4_0_5.bin
10a900e43e8633bc1ebe03d2d88f9b3e2f96a43c1961b190023fa1d26423a41a amdgpu/vpe_6_1_0.bin
"
sha() { if command -v sha256sum >/dev/null; then sha256sum "$1"; else shasum -a 256 "$1"; fi | cut -d' ' -f1; }
mkdir -p "$OUT/amdgpu" "$OUT/LICENSES"
echo "$FILES" | while read -r want path; do
  [ -n "$path" ] || continue
  f="$OUT/$path"
  [ -f "$f" ] && [ "$(sha "$f")" = "$want" ] && { echo "ok      $path"; continue; }
  curl -fsSL -o "$f.part" "$URL/$path"
  got=$(sha "$f.part")
  [ "$got" = "$want" ] || { rm -f "$f.part"; echo "SHA-256 MISMATCH $path: $got"; exit 1; }
  mv "$f.part" "$f"; echo "fetched $path"
done
echo "firmware in $OUT (next: gpu/nmxgpu.sh install $OUT)"
