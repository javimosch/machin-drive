# machin-drive

Your files, in a window and on the command line. A Machin 365 app.

```
machin-drive login --server http://127.0.0.1:4530 --email you@example.org --password-stdin
machin-drive ls /Documents
machin-drive up report.pdf /Documents/
machin-drive down /Documents/report.pdf --out report.pdf
machin-drive mkdir /Documents/client
machin-drive mv /Documents/report.pdf /Documents/client
machin-drive rm /Documents/client/report.pdf    # to the bin — recoverable
machin-drive quota
machin-drive status

# folder sync — tie a drive folder to a local one, then sync copies what changed
machin-drive map add /Photos ~/Photos --mode both --deletions off
machin-drive map list
machin-drive sync            # all mappings, or: sync /Photos
machin-drive map rm /Photos
```

Sync modes: `down` (drive is truth), `up` (folder is truth), `both`
(snapshot-refereed two-way, newest wins a conflict). `deletions on` propagates
removals — to the bin on the drive side, plain deletes on yours — so it is
off by default. The window's sync screen is the same engine with buttons.

Every command prints JSON on stdout and uses semantic exit codes — agents
are first-class users. The window (drag-in upload, share links, plain-words
states) is being built on the same engine.

Local-first: by default the server is the machin-bkn already on your machine,
so the drive works offline with zero setup. Pointing at a remote server is
how sharing becomes possible.

Build: `./build.sh` (needs the machin compiler). License: see LICENSE.
