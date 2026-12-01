#!/usr/bin/env bash
# Build OpenCore 1.0.8 with this repo's patches (opencore/*.patch) in a Docker container.
#   opencore/build.sh        -> .cache/opencore-custom/{DEBUG,RELEASE}/OpenCore.efi
# tools/build.py uses those OpenCore.efi files instead of the upstream ones when present.
#
# 0001-zen5-apic-timer-bus-frequency.patch: on Zen 5 (Family 1Ah) OpenCore gave macOS a
# meaningless FSB (9.6 MHz on the HX 370) and AMD-style bus conversion constants, so XNU armed
# its APIC timer with ~10x too few ticks and every kernel timer fired early. The patch measures
# the APIC timer clock against the TSC and uses XNU's own conversion formulas for Family 1Ah.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
src="$root/.cache/ocsrc"
out="$root/.cache/opencore-custom"
# Ubuntu 24.04 = what OpenCore 1.0.8 CI uses (GCC 13). GCC 15 (Ubuntu 26.04) fails on
# OcAppleImg4Lib (C23 bool: "two or more data types in declaration specifiers").
image=${OC_BUILD_IMAGE:-ubuntu:24.04}

if [[ ! -d $src/.git ]]; then
  git clone -q --depth 1 --branch 1.0.8 https://github.com/acidanthera/OpenCorePkg.git "$src"
fi
cd "$src"
git checkout -q -- . && git clean -qfdx -e UDK -e Binaries   # start from pristine 1.0.8 sources
for p in "$root"/opencore/*.patch; do git apply "$p"; done
git diff --stat

docker run --rm -v "$src:/oc" -w /oc -e TOOLCHAINS=GCC -e ARCHS=X64 "$image" bash -c '
  set -e
  trap "chown -R '"$(id -u):$(id -g)"' /oc" EXIT   # give files back even if the build fails
  export DEBIAN_FRONTEND=noninteractive
  apt-get update -qq && apt-get install -y -qq nasm uuid-dev libssl-dev iasl curl git python3 build-essential zip unzip file >/dev/null
  git config --global --add safe.directory "*"
  ./build_oc.tool --skip-package'   # not --skip-tests: that stage is what builds BaseTools (VfrCompile etc.)

mkdir -p "$out"
for t in DEBUG RELEASE; do
  f=$(ls "$src"/UDK/Build/OpenCorePkg/${t}_GCC*/X64/OpenCore.efi 2>/dev/null | head -1 || true)
  [[ -n $f ]] || { echo "missing $t OpenCore.efi"; exit 1; }
  mkdir -p "$out/$t"; cp "$f" "$out/$t/OpenCore.efi"
  sha256sum "$out/$t/OpenCore.efi"
done
