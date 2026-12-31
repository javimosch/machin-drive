#!/usr/bin/env bash
# smoke.sh — end-to-end contract test: scratch machin-bkn + drive domain,
# real binary round-trip through the CLI face. Exits non-zero on any failure.
set -u
PASS=0; FAIL=0
chk() { # chk "<label>" "<got>" "<want>"
  if [ "$2" = "$3" ]; then PASS=$((PASS+1)); printf "   \033[32mok\033[0m   %s\n" "$1"
  else FAIL=$((FAIL+1)); printf "   \033[31mFAIL\033[0m %s — got: %s want: %s\n" "$1" "$(echo "$2"|head -c 120)" "$3"; fi
}
HERE="$(cd "$(dirname "$0")/.." && pwd)"
MB="${MBKN:-$HOME/ai/machin-bkn/bin/mbkn}"
MD="${MDRIVE:-$HERE/build/machin-drive}"
[ -x "$MB" ] || { echo "no machin-bkn at $MB"; exit 1; }
[ -x "$MD" ] || { echo "no machin-drive at $MD — run ./build.sh"; exit 1; }

W=/tmp/mdsmoke
rm -rf "$W"; mkdir -p "$W"
export BKN_DATA=$W/bkn.db MACHIN_DRIVE_HOME=$W/home

# --- fixture: drive domain installed into a scratch machin-bkn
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
curl -sf "http://127.0.0.1:$PORT/_health" >/dev/null || { echo "fixture server did not start — port $PORT"; cat "$W/serve.log"; exit 1; }
trap 'kill $SRV 2>/dev/null' EXIT

jqv() { python3 -c "import json,sys; print(json.load(sys.stdin)$1)" 2>/dev/null; }

echo "=== machin-drive smoke ==="
L=$(echo "spike-pass-1" | $MD login --server http://127.0.0.1:$PORT --email spike@example.org --password-stdin)
chk "login" "$(echo "$L" | jqv "['ok']")" "True"
chk "drive key resolves from JWT" "$(echo "$L" | jqv "['drive']" | cut -c1-5)" "user:"

chk "ls empty" "$($MD ls | jqv "['count']")" "0"
chk "mkdir" "$($MD mkdir /Documents | jqv "['ok']")" "True"
chk "mkdir nested" "$($MD mkdir /Documents/client | jqv "['ok']")" "True"

# binary round-trip — the bytes must survive exactly
head -c 100000 /dev/urandom > "$W/blob.bin"
WANT=$(md5sum "$W/blob.bin" | awk '{print $1}')
chk "upload 100KB" "$($MD up "$W/blob.bin" /Documents/ | jqv "['ok']")" "True"
chk "download round-trip" "$($MD down /Documents/blob.bin --out "$W/got.bin" >/dev/null; md5sum "$W/got.bin" | awk '{print $1}')" "$WANT"

# unicode end to end
echo "café — décembre €" > "$W/facture-décembre.txt"
$MD up "$W/facture-décembre.txt" /Documents/client/ >/dev/null
chk "unicode round-trip" "$($MD down "/Documents/client/facture-décembre.txt" --out "$W/gotu.txt" >/dev/null; cat "$W/gotu.txt")" "café — décembre €"

chk "ls counts entries" "$($MD ls /Documents | jqv "['count']")" "2"
chk "mv" "$($MD mv /Documents/blob.bin / | jqv "['ok']")" "True"
chk "rm to bin" "$($MD rm /blob.bin | jqv "['ok']")" "True"
chk "quota counts" "$($MD quota | python3 -c "import json,sys; print(json.load(sys.stdin)['raw']['usage']['files'])" 2>/dev/null)" "2"
chk "status signed in" "$($MD status | jqv "['server_ok']")" "True"

# error surfaces
chk "ls before login exits 80" "$(MACHIN_DRIVE_HOME=$W/none $MD ls >/dev/null 2>&1; echo $?)" "80"
chk "bad login exits 83" "$(echo wrong | $MD login --server http://127.0.0.1:$PORT --email spike@example.org --password-stdin >/dev/null 2>&1; echo $?)" "83"
chk "down missing is typed error" "$($MD down /nope.bin 2>/dev/null | jqv "['ok']")" "False"

# --- sync: mappings + the four behaviors that must never regress
mkdir -p "$W/lcl"
echo one > "$W/lcl/one.txt"
$MD mkdir /Sync >/dev/null 2>&1
chk "map add" "$($MD map add /Sync "$W/lcl" --mode both --deletions on | jqv "['ok']")" "True"
chk "map list shows it" "$($MD map list | jqv "['mappings'][0]['mode']")" "both"
chk "sync uploads new local file" "$($MD sync | jqv "['reports'][0]['uploaded']")" "1"
chk "sync is idempotent" "$($MD sync | jqv "['reports'][0]['skipped']")" "1"
echo two > "$W/two.txt" && $MD up "$W/two.txt" /Sync/ >/dev/null 2>&1
chk "sync downloads new remote file" "$($MD sync | jqv "['reports'][0]['downloaded']")" "1"
chk "downloaded bytes correct" "$(cat "$W/lcl/two.txt" 2>/dev/null)" "two"
echo edited > "$W/lcl/one.txt"
chk "local edit uploads in both mode" "$($MD sync | jqv "['reports'][0]['uploaded']")" "1"
chk "remote got the edit" "$($MD down /Sync/one.txt --out "$W/vfy.txt" >/dev/null 2>&1; cat "$W/vfy.txt")" "edited"
rm "$W/lcl/two.txt"
chk "local deletion bins remote (deletions on)" "$($MD sync | jqv "['reports'][0]['deleted_remote']")" "1"
chk "remote really lost it" "$($MD ls /Sync | jqv "['count']")" "1"
chk "map rm" "$($MD map rm /Sync | jqv "['ok']")" "True"
chk "sync with no mappings is typed error" "$($MD sync 2>/dev/null | jqv "['error']['type']")" "no_mappings"

echo "[$PASS passed, $FAIL failed]"
[ "$FAIL" = 0 ]
