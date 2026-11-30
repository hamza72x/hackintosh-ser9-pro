#!/usr/bin/env bash
# Build ACPICA's iasl into .cache/iasl/iasl (for distros without acpica-tools,
# or when you can't sudo). tools/build.py finds it there automatically.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
ver=${ACPICA_VERSION:-20260930}
work="$root/.cache/acpica-$ver"
if [[ -x "$root/.cache/iasl/iasl" ]]; then echo "iasl already at .cache/iasl/iasl"; exit 0; fi
mkdir -p "$work" "$root/.cache/iasl"
curl -fsSL "https://github.com/acpica/acpica/archive/refs/tags/$ver.tar.gz" -o "$work/src.tgz"
tar -xzf "$work/src.tgz" -C "$work" --strip-components=1
make -C "$work" iasl -j"$(nproc)" >/dev/null
cp "$work/generate/unix/bin/iasl" "$root/.cache/iasl/iasl"
echo "built .cache/iasl/iasl ($ver)"
