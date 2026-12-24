#!/usr/bin/env bash
# build.sh [out] — needs machin + a machin-desktop checkout at ~/ai/machin-desktop.
set -euo pipefail
cd "$(dirname "$0")"
out="${1:-$PWD/build/machin-drive}"
mkdir -p build
# machin framework modules the engine needs — generated copies, not committed
# (same pattern as machin-sign's zzffi.src). zzfw_ sorts them after the app's
# own sources; concatenation order is irrelevant to the compiler.
machin framework json.src > app/zzfw_json.src
machin framework httpstream.src > app/zzfw_httpstream.src
MACHIN="${MACHIN:-machin}" "${MDK_DESKTOP:-$HOME/ai/machin-desktop}/mdk" build app -o "$out"
echo "built: $(ls -la "$out" | awk '{print $5, $9}')"
