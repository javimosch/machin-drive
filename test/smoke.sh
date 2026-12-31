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

# --- data-loss regressions (v0.6.1): each of these destroyed data on 0.6.0

# A: first-sync down+deletions-on wiped local-only files for good
mkdir -p "$W/caseA"
echo mine > "$W/caseA/local-only.txt"
$MD mkdir /CaseA >/dev/null 2>&1
echo remote > "$W/ra.txt" && $MD up "$W/ra.txt" /CaseA/ >/dev/null 2>&1
$MD map add /CaseA "$W/caseA" --mode down --deletions on >/dev/null 2>&1
$MD sync >/dev/null 2>&1
chk "A: local-only file survives first down sync" "$(cat "$W/caseA/local-only.txt" 2>/dev/null)" "mine"
chk "A: remote file downloaded normally" "$(cat "$W/caseA/ra.txt" 2>/dev/null)" "remote"
$MD map rm /CaseA >/dev/null 2>&1

# B: a missing or emptied local root must stop the run, not empty the drive
mkdir -p "$W/caseB"
echo keep > "$W/caseB/keep.txt"
$MD mkdir /CaseB >/dev/null 2>&1
$MD map add /CaseB "$W/caseB" --mode both --deletions on >/dev/null 2>&1
$MD sync >/dev/null 2>&1
mv "$W/caseB" "$W/caseB-away"
RB=$($MD sync 2>/dev/null)
chk "B: missing root is a typed error" "$(echo "$RB" | grep -c sync_local_root_missing)" "1"
chk "B: remote untouched when root missing" "$($MD ls /CaseB | jqv "['count']")" "1"
mkdir -p "$W/caseB"
RB2=$($MD sync 2>/dev/null)
chk "B: empty scan vs nonempty snapshot stops" "$(echo "$RB2" | grep -c sync_empty_scan_local)" "1"
chk "B: remote untouched when scan empty" "$($MD ls /CaseB | jqv "['count']")" "1"
rm -rf "$W/caseB"; mv "$W/caseB-away" "$W/caseB"
$MD sync >/dev/null 2>&1
$MD map rm /CaseB >/dev/null 2>&1

# C: first-sync both-mode conflict must keep both versions, not overwrite silently
mkdir -p "$W/caseC" "$W/cseed"
echo local-version > "$W/caseC/both.txt"
echo remote-version > "$W/cseed/both.txt"
$MD mkdir /CaseC >/dev/null 2>&1
$MD up "$W/cseed/both.txt" /CaseC/ >/dev/null 2>&1
$MD map add /CaseC "$W/caseC" --mode both --deletions off >/dev/null 2>&1
RC=$($MD sync 2>/dev/null)
chk "C: conflict is counted" "$(echo "$RC" | jqv "['reports'][0]['conflicts']")" "1"
chk "C: local content survives" "$(grep -l local-version "$W/caseC"/* 2>/dev/null | wc -l)" "1"
chk "C: remote content present locally" "$(grep -l remote-version "$W/caseC"/* 2>/dev/null | wc -l)" "1"
chk "C: conflict copy carries the name" "$(ls "$W/caseC" | grep -c conflict)" "1"
$MD map rm /CaseC >/dev/null 2>&1

# D: a quote in a remote name reached system() in 0.6.0 — shell injection.
# The payload is slash-free (a slash can never be inside one filename):
# x'$(touch ~/INJ-SYNC)' — if any shell ever evaluates it, the proof file
# appears in the sync process's HOME, which the test redirects to a fake.
rm -rf "$W/cwd"; mkdir -p "$W/cwd"
mkdir -p "$W/caseD" "$W/qseed"
INJ="x'"'$(touch INJ-SYNC)'"'"
$MD mkdir /CaseD >/dev/null 2>&1
$MD mkdir "/CaseD/$INJ" >/dev/null 2>&1
echo payload > "$W/qseed/data.txt"
$MD up "$W/qseed/data.txt" "/CaseD/$INJ/" >/dev/null 2>&1
chk "D: fixture could create the quoted tree" "$($MD ls "/CaseD/$INJ" 2>/dev/null | jqv "['count']")" "1"
$MD map add /CaseD "$W/caseD" --mode down >/dev/null 2>&1
# the payload writes into the shell's cwd — run sync from a controlled one
(cd "$W/cwd" && $MD sync >/dev/null 2>&1)
chk "D: quote in name runs no shell" "$(ls "$W/cwd/INJ-SYNC" 2>/dev/null | wc -l)" "0"
chk "D: quoted folder tree downloaded" "$(cat "$W/caseD/$INJ/data.txt" 2>/dev/null)" "payload"
$MD map rm /CaseD >/dev/null 2>&1

# E: an unreadable local file must never upload as empty
mkdir -p "$W/caseE"
echo secret > "$W/caseE/noread.txt"
chmod 000 "$W/caseE/noread.txt"
$MD mkdir /CaseE >/dev/null 2>&1
$MD map add /CaseE "$W/caseE" --mode up >/dev/null 2>&1
RE=$($MD sync 2>/dev/null)
chk "E: unreadable file is a typed error" "$(echo "$RE" | grep -c unreadable)" "1"
chk "E: nothing empty uploaded" "$($MD ls /CaseE 2>/dev/null | jqv "['count']")" "0"
chmod 644 "$W/caseE/noread.txt" 2>/dev/null
$MD map rm /CaseE >/dev/null 2>&1

# F: a down-mode overwrite must displace the local copy into the trash, not destroy it
mkdir -p "$W/caseF"
echo original > "$W/caseF/f.txt"
$MD mkdir /CaseF >/dev/null 2>&1
$MD map add /CaseF "$W/caseF" --mode down >/dev/null 2>&1
$MD sync >/dev/null 2>&1
echo edited-local > "$W/caseF/f.txt"
mkdir -p "$W/fseed" && echo remote-f > "$W/fseed/f.txt" && $MD up "$W/fseed/f.txt" /CaseF/ >/dev/null 2>&1
$MD sync >/dev/null 2>&1
chk "F: overwritten local edit lands in trash" "$(cat "$W"/home/trash/*/f.txt 2>/dev/null)" "edited-local"
chk "F: main copy is the remote version" "$(cat "$W/caseF/f.txt" 2>/dev/null)" "remote-f"
$MD map rm /CaseF >/dev/null 2>&1

# G: an unreadable subfolder scans as empty — it must stop the run, not bin remote files
mkdir -p "$W/caseG/sub"
echo keep > "$W/caseG/sub/g.txt"
echo sibling > "$W/caseG/sibling.txt"
$MD mkdir /CaseG >/dev/null 2>&1
$MD map add /CaseG "$W/caseG" --mode both --deletions on >/dev/null 2>&1
$MD sync >/dev/null 2>&1
chmod 000 "$W/caseG/sub"
RG=$($MD sync 2>/dev/null)
chk "G: unreadable subfolder is a typed error" "$(echo "$RG" | grep -c sync_subtree_unreadable)" "1"
chk "G: remote files not binned" "$($MD ls /CaseG/sub 2>/dev/null | jqv "['count']")" "1"
chmod 755 "$W/caseG/sub"
$MD map rm /CaseG >/dev/null 2>&1

# G2: a present-but-empty subfolder whose snapshot had files is the unmounted
# signature — same stop. G3: deleting the folder ITSELF propagates normally.
mkdir -p "$W/caseG2/sub"
echo keep > "$W/caseG2/sub/g.txt"
echo sibling > "$W/caseG2/sibling.txt"
$MD mkdir /CaseG2 >/dev/null 2>&1
$MD map add /CaseG2 "$W/caseG2" --mode both --deletions on >/dev/null 2>&1
$MD sync >/dev/null 2>&1
rm "$W/caseG2/sub/g.txt"
RG2=$($MD sync 2>/dev/null)
chk "G2: empty-present subfolder is a typed error" "$(echo "$RG2" | grep -c sync_subtree_empty)" "1"
chk "G2: remote files not binned" "$($MD ls /CaseG2/sub 2>/dev/null | jqv "['count']")" "1"
rm -rf "$W/caseG2/sub"
RG3=$($MD sync 2>/dev/null)
chk "G3: deleting the folder itself propagates" "$(echo "$RG3" | jqv "['reports'][0]['deleted_remote']")" "1"
chk "G3: remote really lost the file" "$($MD ls /CaseG2/sub 2>/dev/null | jqv "['count']")" "0"
chk "G3: sibling untouched" "$($MD ls /CaseG2 2>/dev/null | jqv "['count']")" "2"
$MD map rm /CaseG2 >/dev/null 2>&1

echo "[$PASS passed, $FAIL failed]"
[ "$FAIL" = 0 ]
