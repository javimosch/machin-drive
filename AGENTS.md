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

## Gotchas found the hard way

- The upload hook answers **201**, not 200.
- MFL has no implicit multi-return forwarding: `return f()` in a 2-return
  function is a typecheck error; assign then return.
- `mv` takes `to_path`, `mkdir` takes parent `path` + `name` — read the op's
  input fields in bkn `examples/drive/drive.js` before wiring a new verb.
- `"user:me"` only resolves when the caller context carries a signed-in user;
  the engine always uses the explicit `user:<id>` key.
