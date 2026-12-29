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
# the drive domain scripts, embedded — generated, not committed; the vendored
# sources in vendor/ ARE committed (provenance: bkn examples/drive)
python3 - <<'PY'
import json
out = []
for name, f in [("drive_js", "vendor/drive.js"), ("drive_upload_js", "vendor/drive-upload.js"), ("drive_link_js", "vendor/drive-link.js")]:
    out.append(f"func {name}() (s) {{")
    out.append("    s = " + json.dumps(open(f).read(), ensure_ascii=False))
    out.append("}")
open("app/zzscripts.src", "w").write("\n".join(out) + "\n")
PY
# version stamp: generated, not committed — git describe on dev/release
# builds, MACHIN_DRIVE_VERSION override for anything exotic
python3 - <<'PY2'
import json, os, subprocess
v = os.environ.get("MACHIN_DRIVE_VERSION", "")
if not v:
    try:
        v = subprocess.run(["git","describe","--tags","--always","--dirty"], capture_output=True, text=True).stdout.strip()
    except Exception:
        v = ""
if not v:
    v = "unknown"
open("app/zzversion.src","w").write("func drive_version() (s) {\n    s = " + json.dumps(v) + "\n}\n")
PY2
MACHIN="${MACHIN:-machin}" "${MDK_DESKTOP:-$HOME/ai/machin-desktop}/mdk" build app -o "$out"
echo "built: $(ls -la "$out" | awk '{print $5, $9}')"
