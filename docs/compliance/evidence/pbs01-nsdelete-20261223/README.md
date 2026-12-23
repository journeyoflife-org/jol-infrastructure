# Evidence — pbs01 ns/jol-hv01 + ns/jol-llm out-of-band deletion (incident #303)

Captured **2026-12-23 (UTC)** by the agent, **read-only**, over `ssh pbs01` from the operator
workstation. Records the discovery of the deletion of the #183-retained backup namespaces and the
forensic trail (root shell `mv`→`rm -rf`→garbage-collection bypassing the PBS API). Actor recorded as
**pending operator confirmation**, not asserted.

## Files
- `01-capture-acl-logs-history.txt` — datastore/ns listing, acl.cfg, PBS task logs, journalctl, `last`, root bash_history hits.
- `02-capture-integrity-time.txt` — jol-hv02 integrity, api access.log DELETE count, login sources, bash_history mtime.
- `03-root-history-excerpt-320-500.txt` — the deletion procedure (lines 320–500), **secrets redacted** (`PVEAuthCookie`/`CSRFToken`/`token`/`password` values → `<REDACTED>`).
- `04-api-access-DELETE-lines.txt` — the two DELETE lines present in `api/access.log` (redacted).

## Reproduce (read-only, RUNS ON: workstation → ssh pbs01)
```
ssh pbs01 'ls -la --time-style=full-iso /backup-pool/pbs-store/ns/'
ssh pbs01 'sed -n "320,500p" /root/.bash_history'
```
## Secret posture
No private keys, tokens, passwords, or age secrets were captured or committed; cookie/CSRF/token values
were redacted at copy time. Secret-shape guard measured 0 across all four files.
