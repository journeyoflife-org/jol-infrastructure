# Evidence capture convention — pbs01 audit remediation

Raw, read-only command output that backs a finding or a remediation verification.
These files are **point-in-time evidence**; they are never edited after capture (append a
new file with a new timestamp instead — the CC8.1 audit chain preserves superseded text).

## Naming
```
<finding-id>-<YYYYMMDDTHHMMSSZ>-<host>.txt
```
- `<finding-id>`: `C1`,`C3`,`H1`,`H4`,`N3`,`NEW1`,`run1`, etc. (compound probes concatenate: `h2h4n3-h5`).
- `<YYYYMMDDTHHMMSSZ>`: capture time in **UTC**, from the **target host's own clock**
  (`date -u`) — PBS/PVE local time is EET (+0200); a wrong-vantage timestamp mis-orders
  correlation against task logs.
- `<host>`: `pbs01`, `hv03`, `mikrotik`, `workstation`.

## Rules
1. **Read-only only.** No evidence file may be produced by a mutating command.
2. **No secrets.** Never `cat` a key/`acl.cfg` line that carries a token secret; record
   permissions/existence, not values. Grep promoted files for long base64 before commit —
   SHA256 digests and the archive fingerprint `7f:90:...` are identifiers, not secrets.
3. **Label the machine** (workstation vs driven remote) at the top of the capture.
4. **Derive paths from the appliance** (`proxmox-backup-manager datastore show pbs-store`)
   rather than hardcoding `/backup-pool/pbs-store`; a wrong absolute path reads as a false "gone".
5. **Count with `find <dir> -maxdepth 1 ... | wc -l`**, never `ls glob | wc -l`; never run a
   broad `find` over the datastore root (it descends `.chunks/` and hangs — scope to `ns/`).

## Existing captures (2026-12-09 session)
- `h1-key-custody-...-hv03.txt` — jolarca-pbs01.enc existence/perms/sha + storage.cfg pin (H-1 close).
- `h2h4n3-h5-acl-verify-tfa-inventory-...-pbs01.txt` — acl.cfg rows, verify-never-ran, TFA empty, jol-hv01 27-snapshot inventory.
- `run1-nightly-scheduled-...-hv03.txt` — first scheduled vzdump OK 2026-12-09T00:30:05Z.
- `verbs-acl-verify-gc-...-pbs01.txt` / `verbs-protect-client-...-pbs01.txt` — live CLI-verb
  proof so scripts use real commands (`acl update ... --delete`, `verify`, `snapshot protected update`).
