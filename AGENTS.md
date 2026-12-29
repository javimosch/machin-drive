# machin-drive

A desktop face over a bkn server running the drive domain
(bkn `examples/drive`). Part of Machin 365 — brief and DoR live in
`~/ai/machin-365/docs/apps/drive/`.

## Shape

Same binary, two faces (the sign pattern): a verb runs before any GUI init,
bare invocation opens the window. **The window does not exist yet** — v0.1 is
the CLI face on the engine, and that is deliberate: the engine is 60% of the
total work and the window is thin on top of it.

- `app/engine.src` — headless HTTP client of the bkn-native drive dialect:
  bearer tokens, `/v1/script/drive/run` ops, `/v1/hooks/drive-upload` base64
  upload, signed-URL download. No GUI types. Works unchanged against a local
  machin-bkn (the default, local-first) and a remote Go bkn.
- `app/cli.src` — verbs with the JSON contract: stdout is JSON, errors typed
  with semantic exit codes, stderr for humans.
- `app/main.src` — verb dispatch.

## Build and test

```
./build.sh                 # → build/machin-drive (single static binary)
bash test/smoke.sh         # needs a machin-bkn binary at ~/ai/machin-bkn/bin/mbkn
```

The smoke test is a real end-to-end run: it stands up a scratch machin-bkn
with the drive domain installed, then exercises login/ls/mkdir/up/down/mv/rm/
quota including a byte-identical binary round-trip and unicode names. It is
the contract test the DoR asked the engine to have from day one.

## Decisions already made (don't re-litigate)

- **bkn-native dialect, not the bkn-drive Go proxy API.** Local-first means
  there is no Go anything in the loop; the drive domain is scripts in bkn,
  and both bkn implementations serve the same native endpoints. The DoR had
  assumed the proxy API — the owner's local-db-by-default answer superseded it.
- **base64-in-JSON upload through the hook.** The only shape a script run can
  carry; hook max-bytes applies to the encoded size. Multipart is a v2+
  question (needs hs_open_bin, already upstream in machin).
- **drive key resolves from the JWT** — `user:<sub>` needs no extra round trip.
- Config at `~/.config/machin-drive/config.json` (700/600, temp+rename),
  `MACHIN_DRIVE_HOME` relocates everything for tests.

## The window (v0.2, 2026-12-24)

gui.src + guinet.src: sign-in screen, then a browser — folders first, click
to navigate, click a file to download into ~/Downloads, drop files anywhere
to upload into the current folder, quota badge, jobs strip, error strip over
stale entries (never a blank page). Patterns copied from machin-chat:
network in goroutines reporting on a channel drained per frame, SDL user
event to wake the sleeping event loop. Verified with the shot harness:
`--wait` counts FRAMES not milliseconds — a too-long wait eats the frame
budget and later actions never fire.

## v0.2.x — selection, downloads-to-a-chosen-folder, zip, delete (2026-12-29)

guisel.src holds selection + download/zip/delete machinery; guishare.src the
share sheet (gui.src was over the file-size budget — keep new screens out of
it). Rows: click selects (ctrl toggles, shift ranges from the anchor), a
double-click opens folders or downloads files. Downloads ALWAYS ask where
(zenity --directory through the same detached-picker shape as uploads);
multi-file downloads zip in a staging dir with a detached shell pipeline.
test/guiflow.sh is the interaction regression harness: 7 checks over harness
clicks — run it after ANY gui.src/guisel.src change.

- Folder drops walk with list_dir/stat (pure io, no shell — safe anywhere).
  The walk is BFS so mkdir targets come out parents-first, created one at a
  time; only when the last folder answer lands do the files fly. Tree uploads
  are told from plain ones by local-path prefix under the dropped root.
  "already exists" mkdir errors are ignored on purpose — dropping into a
  folder that already has some of the tree MERGES, which is what the hand
  expects.

New gotchas, all hard-won:

- bold() corrupts sibling row text in redrawn lists — machin-desktop#16.
  Selection highlight is bg+border only, do not re-add bold() to rows.
- Harness clicks can carry modifiers since machin-desktop's --clickm X Y MODS
  ("shift", "ctrl+shift"). The mod state must persist until the NEXT click:
  the framework latches mods at event PUMP time, after injection, so resetting
  inside the action strips them before the click registers.
- xdotool is NOT installed on p22 — harness actions are the only input
  injection. pkill -f "Xvfb :77" kills the shell that types it (the pattern
  matches the shell's own cmdline) — write it as "Xvfb :7[7]".
- Shell pipelines in detached commands are parsed or not at all: a stray
  quote means NOTHING runs, no marker, no error — the frame polls forever.
  Test the exact shell string standalone before shipping it.
- Two parse() calls of the same JSON in one frame are suspect-by-default;
  parse once and pass the struct down.

## Gotchas found the hard way

- The upload hook answers **201**, not 200.
- MFL has no implicit multi-return forwarding: `return f()` in a 2-return
  function is a typecheck error; assign then return.
- `mv` takes `to_path`, `mkdir` takes parent `path` + `name` — read the op's
  input fields in bkn `examples/drive/drive.js` before wiring a new verb.
- `"user:me"` only resolves when the caller context carries a signed-in user;
  the engine always uses the explicit `user:<id>` key.

- mdk builds do NOT include machin's framework modules: build.sh copies
  json.src/httpstream.src in as zzfw_*.src (generated, gitignored — the
  zzffi.src pattern from sign).
- text_field has no password masking — an upstream machin-desktop gap to
  file, not to work around. Sign-in is once per machine, so v0.2 ships with
  it visible.
- The sign-in screen mentions local-first but there is no "use this
  computer" auto-provisioning yet: the user must still enter a server
  address. That is THE v0.3 product gap (local machin-bkn auto-start +
  self-provisioned user).

## v0.1.1 (2026-12-28) — drag-crash fix + upload button

- **The v0.1.0 segfault on real drag-and-drop** was not in the app at all:
  host.c SDL_free'd e.drop.data, which SDL3 allocates as temporary memory
  and frees itself — a double-free whose heap corruption surfaced mid-upload
  (heaviest allocation churn). Fixed upstream in machin-desktop#15. The
  scripted-drop harness never caught it because it injected plain SDL_strdup
  memory where the free was legal; the harness now injects through
  SDL_CreateTemporaryString, so the scripted path carries real-drop ownership
  semantics. Lesson: a harness that doesn't reproduce production memory
  ownership proves nothing about memory bugs.
- **Upload button**: zenity runs DETACHED, never in a goroutine (machin#954
  exec-in-goroutine deadlock). system() on the UI thread with a backgrounded
  `(zenity …; echo done > marker) &` returns in milliseconds; the frame loop
  polls for the marker and spawns one upload worker per picked path. Cancel
  is just an empty list. Verified end to end under xvfb.
- **XDG_DATA_DIRS trap when testing GUI children**: agent shells export a
  broken XDG_DATA_DIRS (leading colon, no /usr/share) — gdk-pixbuf then
  can't sniff PNGs and GTK apps (zenity included) die with
  ensure_surface_for_gicon. Export the gnome-session value before xvfb
  tests. Real desktop launches are unaffected.

- machin's `exec`/`system` **deadlock inside goroutines** (filed upstream as
  javimosch/machin#954): the local-provisioning chain originally ran in a
  worker goroutine and stalled forever at the first CLI call while the same
  chain finished in 0.4s on the main thread. The sign-in screen now runs it
  synchronously on click — acceptable because it is a one-time setup that
  takes well under a second once the service is up. Do not move it back into
  a goroutine, and remember the zenity file-picker plan hits the same wall.
- The drive domain's `drive` script needs `--run-access user` at install
  (documented in drive.js's own header); without it every user-token op
  fails as "no such script" typed not_authenticated — bkn deliberately
  blurs existence and permission. This cost a full debugging session
  because the original local-mode spike predated machin-bkn's auth
  hardening and passed without it.
- machin-bkn's `serve` takes the admin token as the **BKN_ADMIN_TOKEN env
  var**, not a flag — `serve --admin-token` is rejected. The token-signing
  secret needs no env: it is generated into the db itself on first use,
  which is why CLI-against-live-db provisioning stays consistent with the
  server.

## Share links (v0.4, 2026-12-24)

CLI verbs `share`/`shares`/`unshare` verified end to end against the local
fixture: create → recipient resolves through the drive-link hook → signed
URL → byte-identical download; revoke kills the link ("this link is not
valid"); the downloads counter increments per resolution. The provisioning
chain now installs drive-link.js + its hook too (it was missing — links
could be created but never resolved). GUI: per-file "share" button opens a
share sheet (plain-words sentence, loopback reachability warning, optional
password/expiry, copy to clipboard, link list with revoke). **Spawn discipline (hard-won):** goroutines spawned deep in the render
tree never start — the worker's first instruction never executes — while
the same spawn from the frame level works. All worker spawns therefore go
through flags consumed in view() (share_want_links pattern); open_share and
the drain handlers only set flags. Root cause open upstream, same class as
machin#954. Also open:
clicks inside the browser screen do not register under the xvfb shot harness
even in v0.2 (sign-in screen clicks do) — needs upstream investigation
before GUI interactions can be harness-verified again.
