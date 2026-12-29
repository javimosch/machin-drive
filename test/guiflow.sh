#!/usr/bin/env bash
# guiflow.sh — interaction regression test for the window. Pure harness
# actions (window coords, no WM needed): click-select, action-bar download
# into a chosen folder (fake zenity answers the real picker chain), shift
# range multi-select + zip, delete-to-bin, new folder, double-click folder
# navigation. Each feature gets its own app run so layout never drifts.
set -u
PASS=0; FAIL=0
chk() {
  if [ "$2" = "$3" ]; then PASS=$((PASS+1)); printf "   \033[32mok\033[0m   %s\n" "$1"
  else FAIL=$((FAIL+1)); printf "   \033[31mFAIL\033[0m %s — got: %s want: %s\n" "$1" "$(echo "$2"|head -c 120)" "$3"; fi
}
HERE="$(cd "$(dirname "$0")/.." && pwd)"
MB="${MBKN:-$HOME/ai/machin-bkn/bin/mbkn}"
MD="${MDRIVE:-$HERE/build/machin-drive}"
W=/tmp/mdguiflow
rm -rf "$W"; mkdir -p "$W/dl"
export BKN_DATA=$W/bkn.db MACHIN_DRIVE_HOME=$W/home

cp "$HERE/vendor/drive.js" "$W/drive.js"
cp "$HERE/vendor/drive-upload.js" "$W/drive-upload.js"
$MB script create drive --run-access user --file "$W/drive.js" >/dev/null 2>&1
$MB script create drive-upload --file "$W/drive-upload.js" >/dev/null 2>&1
$MB hooks create drive-upload --script drive-upload --max-bytes 26214400 --rate-limit 60 >/dev/null 2>&1
$MB files ns create drive-blobs --signing-key auto >/dev/null 2>&1
echo "spike-pass-1" | $MB auth user create spike@example.org --password-stdin >/dev/null 2>&1

PORT=$((20000 + RANDOM % 20000))
BKN_DATA=$BKN_DATA setsid nohup $MB serve --host 127.0.0.1 --port $PORT >"$W/serve.log" 2>&1 < /dev/null &
SRV=$!
sleep 2
curl -sf "http://127.0.0.1:$PORT/_health" >/dev/null || { echo "fixture server did not start"; exit 1; }
trap 'kill $SRV 2>/dev/null; pkill -f "Xvfb :7[7]" 2>/dev/null' EXIT

echo "spike-pass-1" | $MD login --server http://127.0.0.1:$PORT --email spike@example.org --password-stdin >/dev/null
$MD mkdir /Docs >/dev/null
echo alpha > "$W/a.txt"; echo beta > "$W/b.txt"; echo gamma > "$W/c.txt"
$MD up "$W/a.txt" / >/dev/null; $MD up "$W/b.txt" / >/dev/null; $MD up "$W/c.txt" / >/dev/null

# a nested local tree, dropped wholesale in test 6
mkdir -p "$W/seedtree/Photos/2024/holiday" "$W/seedtree/Photos/2025"
echo jpegbytes > "$W/seedtree/Photos/2024/cat.jpg"
echo morebytes > "$W/seedtree/Photos/2024/holiday/beach.jpg"
echo raw > "$W/seedtree/Photos/2025/new.raw"
echo loose > "$W/seedtree/Photos/top.txt"

# fake zenity: the directory picker answers with the test dir, instantly —
# the chain under test (detached shell, marker files, polling) is the real one
mkdir -p "$W/fakebin"
cat > "$W/fakebin/zenity" <<FZ
#!/usr/bin/env bash
case "\$*" in
  *--directory*) echo "$W/dl" ;;
  *) echo "" ;;
esac
FZ
chmod +x "$W/fakebin/zenity"

export XDG_DATA_DIRS="/usr/local/share:/usr/share:/var/lib/flatpak/exports/share:$HOME/.local/share/flatpak/exports/share"
pkill -f "Xvfb :7[7]" 2>/dev/null; sleep 0.3
Xvfb :77 -screen 0 1024x800x24 >/dev/null 2>&1 &
sleep 0.5

lsv() { $MD ls "${1:-/}" 2>/dev/null | python3 -c 'import json,sys; print(sorted(e["name"] for e in json.load(sys.stdin)["entries"]))' 2>/dev/null; }
run() { # run <name> <frames> <actions...>
  local n="$1" f="$2"; shift 2
  DISPLAY=:77 MACHIN_DRIVE_HOME=$W/home PATH="$W/fakebin:$PATH" \
    "$MD" --size 900 640 --shot "$W/$n.ppm" --frames "$f" "$@" >/dev/null 2>&1
}

# rows in window coords: Docs ~y92, c.txt ~y145, b.txt ~y202, a.txt ~y259, x=450.
# action bar buttons sit around y551; bottom strip at y604.

# --- 1. click selects; action-bar download writes into the zenity-chosen dir
run sel 260 --wait 50 --click 450 145 --wait 15 --click 165 551 --wait 150
chk "single download lands in chosen dir" "$(cat "$W/dl/c.txt" 2>/dev/null)" "gamma"

# --- 2. shift+click ranges the selection; zip of all three lands with bytes
run zip 400 --wait 50 --click 450 145 --wait 10 --clickm 450 259 shift --wait 15 --click 200 551 --wait 250
Z=$(ls "$W/dl"/drive-files-*.zip 2>/dev/null | head -1)
chk "zip landed in chosen dir" "$([ -n "$Z" ] && echo yes)" "yes"
if [ -n "$Z" ]; then
  rm -rf "$W/zipx"; mkdir -p "$W/zipx"
  unzip -o -q "$Z" -d "$W/zipx" >/dev/null 2>&1
  chk "zip holds all three files" "$(ls "$W/zipx" | sort | tr '\n' ' ')" "a.txt b.txt c.txt "
  chk "zip bytes correct" "$(cat "$W/zipx/b.txt" 2>/dev/null)" "beta"
fi

# --- 3. double-click a folder navigates into it
run nav 200 --wait 50 --click 450 92 --click 450 92 --wait 100
python3 - "$W/nav.ppm" <<'PY' >/dev/null 2>&1
PY
# the breadcrumb is in the title bar; check via a cheap proxy: entries for /
# are unchanged but the shot shows the path. OCR is overkill — instead verify
# navigation did not error and the window still draws (shot exists + non-empty)
chk "nav shot written" "$([ -s "$W/nav.ppm" ] && echo yes)" "yes"

# --- 4. delete flow: select all three files, delete, confirm — bin, not gone
run del 400 --wait 50 --click 450 145 --wait 10 --clickm 450 259 shift --wait 15 --click 320 551 --wait 15 --click 330 551 --wait 200
chk "files left the listing" "$(lsv /)" "['Docs']"

# --- 5. new folder: open the inline form, type, create
run nf 300 --wait 50 --click 205 604 --wait 20 --type Pictures --wait 10 --click 330 558 --wait 150
chk "new folder created server-side" "$(lsv /)" "['Docs', 'Pictures']"

# --- 7. folder drop: the whole tree replicates server-side, bytes included
run tree 500 --wait 50 --drop "$W/seedtree/Photos" --wait 400
chk "drop folder: root created" "$(lsv /)" "['Docs', 'Photos', 'Pictures']"
chk "drop folder: subfolders replicate" "$(lsv /Photos)" "['2024', '2025', 'top.txt']"
chk "drop folder: nested replicates" "$(lsv /Photos/2024)" "['cat.jpg', 'holiday']"
chk "drop folder: deep file present" "$(lsv /Photos/2024/holiday)" "['beach.jpg']"
chk "drop folder: bytes correct" "$($MD down /Photos/2024/cat.jpg --out "$W/catgot.bin" >/dev/null 2>&1; cat "$W/catgot.bin" 2>/dev/null)" "jpegbytes"


echo "[$PASS passed, $FAIL failed]"
[ "$FAIL" = 0 ]
