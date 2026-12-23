#!/usr/bin/env bash
# build.sh [out] — compile machin-drive to a single native binary.
set -euo pipefail
cd "$(dirname "$0")"
out="${1:-$PWD/build/machin-drive}"
MACHIN="${MACHIN:-machin}"
mkdir -p build
"$MACHIN" encode framework/json.src framework/httpstream.src app/engine.src app/cli.src app/main.src > build/machin-drive.mfl
"$MACHIN" build build/machin-drive.mfl -o "$out" --static 2>&1 | grep -v "^machin: warning" | grep -v "^machin: --static" || true
echo "built: $(ls -la "$out" | awk '{print $5, $9}')"
