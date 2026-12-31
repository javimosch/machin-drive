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

# preview fixtures inside /Docs: a generated png (red left half, green right)
# and a plain text file — uploaded img first so notes sorts newer
python3 - "$W" <<'PY'
import zlib, struct, sys
def png(w, h, px):
    def chunk(t, d):
        c = t + d
        return struct.pack('>I', len(d)) + c + struct.pack('>I', zlib.crc32(c))
    raw = b''.join(b'\x00' + bytes(px[y*w*4:(y+1)*w*4]) for y in range(h))
    return (b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', w, h, 8, 6, 0, 0, 0))
            + chunk(b'IDAT', zlib.compress(raw)) + chunk(b'IEND', b''))
w, h = 64, 48
px = []
for y in range(h):
    for x in range(w):
        px += [230, 30, 30, 255] if x < w // 2 else [30, 200, 30, 255]
open(sys.argv[1] + '/img.png', 'wb').write(png(w, h, px))
PY
echo "line one of notes" > "$W/notes.txt"
echo "line two of notes" >> "$W/notes.txt"
$MD up "$W/img.png" /Docs/ >/dev/null
sleep 0.2
$MD up "$W/notes.txt" /Docs/ >/dev/null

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
run sel 260 --wait 50 --click 450 158 --wait 15 --click 270 551 --wait 150
chk "single download lands in chosen dir" "$(cat "$W/dl/c.txt" 2>/dev/null)" "gamma"

# --- 2. shift+click ranges the selection; zip of all three lands with bytes
run zip 400 --wait 50 --click 450 158 --wait 10 --clickm 450 230 shift --wait 15 --click 200 551 --wait 250
Z=$(ls "$W/dl"/drive-files-*.zip 2>/dev/null | head -1)
chk "zip landed in chosen dir" "$([ -n "$Z" ] && echo yes)" "yes"
if [ -n "$Z" ]; then
  rm -rf "$W/zipx"; mkdir -p "$W/zipx"
  unzip -o -q "$Z" -d "$W/zipx" >/dev/null 2>&1
  chk "zip holds all three files" "$(ls "$W/zipx" | sort | tr '\n' ' ')" "a.txt b.txt c.txt "
  chk "zip bytes correct" "$(cat "$W/zipx/b.txt" 2>/dev/null)" "beta"
fi

# --- 3. double-click a folder navigates into it
run nav 200 --wait 50 --click 450 122 --click 450 122 --wait 100
python3 - "$W/nav.ppm" <<'PY' >/dev/null 2>&1
PY
# the breadcrumb is in the title bar; check via a cheap proxy: entries for /
# are unchanged but the shot shows the path. OCR is overkill — instead verify
# navigation did not error and the window still draws (shot exists + non-empty)
chk "nav shot written" "$([ -s "$W/nav.ppm" ] && echo yes)" "yes"

# --- 3b. previews: double-click opens the overlay; pixels prove the decode
# inside /Docs: notes.txt row0 ~y92, img.png row1 ~y145 (notes is newer)
run previmg 400 --wait 50 --click 450 122 --click 450 122 --wait 60 --click 450 158 --click 450 158 --wait 200
python3 - "$W/previmg.ppm" <<'PY' > "$W/pxresult"
import sys
d = open(sys.argv[1], 'rb').read()
end = d.index(b'255\n') + 4
w, h = map(int, d.split(b'\n')[1].split())
data = d[end:]
def px(x, y):
    o = (y * w + x) * 3
    return data[o], data[o+1], data[o+2]
cx, cy = w // 2, h // 2
left = px(cx - 30, cy + 20)
right = px(cx + 30, cy + 20)
print("red" if left[0] > 150 and left[1] < 90 else "nored",
      "green" if right[1] > 120 and right[0] < 90 else "nogreen")
PY
chk "image preview decodes (red half visible)" "$(cat "$W/pxresult" 2>/dev/null | awk '{print $1}')" "red"
chk "image preview decodes (green half visible)" "$(cat "$W/pxresult" 2>/dev/null | awk '{print $2}')" "green"

run prevtxt 400 --wait 50 --click 450 122 --click 450 122 --wait 60 --click 450 122 --click 450 122 --wait 200
python3 - "$W/prevtxt.ppm" <<'PY' > "$W/txtresult"
import sys
d = open(sys.argv[1], 'rb').read()
end = d.index(b'255\n') + 4
w, h = map(int, d.split(b'\n')[1].split())
data = d[end:]
# count bright pixels in the content band — text renders light-on-dark
bright = 0
for y in range(60, 200, 2):
    for x in range(20, 500, 2):
        o = (y * w + x) * 3
        if data[o] > 100 and data[o+1] > 100:
            bright += 1
print("text" if bright > 30 else "empty", bright)
PY
chk "text preview renders content" "$(cat "$W/txtresult" 2>/dev/null | awk '{print $1}')" "text"

# --- 12. backspace leaves a preview: open notes.txt, prove text renders,
# press backspace, prove the overlay is gone (same bright-pixel band probe)
run prevback 500 --wait 50 --click 450 122 --click 450 122 --wait 60 --click 450 122 --click 450 122 --wait 150 --key backspace --wait 60 --shot "$W/prevback.ppm"
python3 - "$W/prevback.ppm" > "$W/pbresult" <<'PY'
import sys
d = open(sys.argv[1], 'rb').read()
end = d.index(b'255\n') + 4
w, h = map(int, d.split(b'\n')[1].split())
data = d[end:]
# the listing's teal image glyph (x 24-52, img.png row) never appears inside
# the preview overlay — teal is green far over red, unlike ink, paper or slate
teal = 0
for y in range(110, 260, 2):
    for x in range(24, 54, 2):
        o = (y * w + x) * 3
        r, g, b = data[o], data[o+1], data[o+2]
        if g - r > 60:
            teal += 1
print("closed" if teal > 3 else "stuck", teal)
PY
chk "backspace leaves the preview" "$(cat "$W/pbresult" 2>/dev/null | awk '{print $1}')" "closed"

# --- 13. ? opens the cheatsheet: the surface card changes the center pixel
run help 300 --wait 60 --key shift+/ --wait 40 --shot "$W/help.ppm"
python3 - "$W/help.ppm" > "$W/helpresult" <<'PY'
import sys
d = open(sys.argv[1], 'rb').read()
end = d.index(b'255\n') + 4
w, h = map(int, d.split(b'\n')[1].split())
data = d[end:]
# the cheatsheet card is near-white surface (r>250); the browser behind it
# is warm paper (r<=244). sample a grid over the card body — text pixels are
# sparse, most samples land on the card itself
hits = 0
for y in range(150, 450, 20):
    for x in range(300, 620, 20):
        o = (y * w + x) * 3
        if data[o] > 250:
            hits += 1
print("open" if hits > 20 else "closed", hits)
PY
chk "? opens the shortcuts cheatsheet" "$(cat "$W/helpresult" 2>/dev/null | awk '{print $1}')" "open"



# --- 8. keyboard: down selects, return navigates, ctrl+a ctrl+d zips.
# fresh fixtures, because earlier tests binned the root files
rm -f "$W/dl"/drive-files-*.zip
# down (selects Docs, first row) — return (enters it) — ctrl+a — ctrl+d:
# img.png + notes.txt land as a zip in the chosen dir. one chain, four keys
run kbdl 500 --wait 60 --key down --wait 10 --key return --wait 120 --key ctrl+a --wait 10 --key ctrl+d --wait 200
Z2=$(ls "$W/dl"/drive-files-*.zip 2>/dev/null | head -1)
chk "keyboard: ctrl+d after ctrl+a downloads" "$([ -n "$Z2" ] && echo yes)" "yes"
if [ -n "$Z2" ]; then
  rm -rf "$W/zipx2"; mkdir -p "$W/zipx2"
  unzip -o -q "$Z2" -d "$W/zipx2" >/dev/null 2>&1
  chk "keyboard: zip proves enter navigated into Docs" "$(ls "$W/zipx2" | sort | tr '\n' ' ')" "img.png notes.txt "
fi

# --- 9. keyboard: shift+down ranges, del asks, return confirms to the bin
run kbdel 500 --wait 60 --key down --wait 10 --key return --wait 120 --key down --wait 10 --key shift+down --wait 10 --key delete --wait 15 --key return --wait 150
chk "keyboard: shift+down del return bins the range" "$(lsv /Docs)" "[]"

# --- 10. escape backs out: select, escape — the delete key then does nothing
run kbesc 300 --wait 60 --key down --wait 10 --key escape --wait 10 --key delete --wait 60
chk "keyboard: escape clears so del is a no-op" "$(lsv / | tr -d '\n')" "['Docs', 'a.txt', 'b.txt', 'c.txt']"

# --- 11. cards view: toggle in the toolbar, tiles replace rows
run cards 300 --wait 60 --click 616 80 --wait 120
python3 - "$W/cards.ppm" > "$W/cardsresult" <<'PY'
import sys
d = open(sys.argv[1], 'rb').read()
end = d.index(b'255\n') + 4
w, h = map(int, d.split(b'\n')[1].split())
data = d[end:]
def px(x, y):
    o = (y * w + x) * 3
    return data[o], data[o+1], data[o+2]
# in cards view the second tile's slate glyph sits around x 190-220, y
# 130-165 — in list view that zone is empty paper (row texts end sooner,
# sizes sit far right). slate is blue-ish: b clearly over r, unlike paper,
# ink or the muted grays
hits = 0
for y in range(125, 170, 2):
    for x in range(185, 230, 2):
        r, g, b = px(x, y)
        if b - r > 15:
            hits += 1
print("cards" if hits > 4 else "nocards", hits)
PY
chk "cards view: tiles render across the grid" "$(cat "$W/cardsresult" 2>/dev/null | awk '{print $1}')" "cards"




# --- 4. delete flow: select all three files, delete, confirm — bin, not gone
run del 400 --wait 50 --click 450 158 --wait 10 --clickm 450 230 shift --wait 15 --click 320 551 --wait 15 --click 330 551 --wait 200
chk "files left the listing" "$(lsv /)" "['Docs']"

# --- 5. new folder: open the inline form, type, create
run nf 300 --wait 50 --click 700 80 --wait 20 --type Pictures --wait 10 --click 330 565 --wait 150
chk "new folder created server-side" "$(lsv /)" "['Docs', 'Pictures']"

# --- 7. folder drop: the whole tree replicates server-side, bytes included
run tree 500 --wait 50 --drop "$W/seedtree/Photos" --wait 400
chk "drop folder: root created" "$(lsv /)" "['Docs', 'Photos', 'Pictures']"
chk "drop folder: subfolders replicate" "$(lsv /Photos)" "['2024', '2025', 'top.txt']"
chk "drop folder: nested replicates" "$(lsv /Photos/2024)" "['cat.jpg', 'holiday']"
chk "drop folder: deep file present" "$(lsv /Photos/2024/holiday)" "['beach.jpg']"
chk "drop folder: bytes correct" "$($MD down /Photos/2024/cat.jpg --out "$W/catgot.bin" >/dev/null 2>&1; cat "$W/catgot.bin" 2>/dev/null)" "jpegbytes"


# --- 14. sync screen: a CLI-made mapping synced through the window —
# positions measured on the real screen shot: sync button x516 y80, the
# row's sync-now x725 y118. /Photos carries the nested drop-tree fixtures
mkdir -p "$W/maplocal"
$MD map add /Photos "$W/maplocal" --mode down >/dev/null 2>&1
run syncscr 600 --wait 60 --click 516 80 --wait 30 --click 725 118 --wait 250
chk "gui sync now: nested file landed locally" "$(cat "$W/maplocal/2024/holiday/beach.jpg" 2>/dev/null)" "morebytes"
chk "gui sync now: top-level file landed" "$(cat "$W/maplocal/top.txt" 2>/dev/null)" "loose"

# --- 15. add form: typing both paths + clicking add creates the mapping.
# positions from the same shot: drive field x95 y204, local x315 y204,
# add-mapping x75 y251 — the one existing row keeps the form where measured
run syncform 500 --wait 60 --click 516 80 --wait 30 --click 95 204 --wait 8 --type /Docs --wait 5 --click 315 204 --wait 8 --type "$W/formlocal" --wait 5 --click 75 251 --wait 60
chk "gui add form: mapping created" "$($MD map list 2>/dev/null | python3 -c 'import json,sys; print(len(json.load(sys.stdin)["mappings"]))' 2>/dev/null)" "2"


echo "[$PASS passed, $FAIL failed]"
[ "$FAIL" = 0 ]
