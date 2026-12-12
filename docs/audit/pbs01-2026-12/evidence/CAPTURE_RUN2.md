# CAPTURE_RUN2 — P0-rail1 closing evidence (execute on hv03 AFTER 2026-12-10T00:30Z)

> **Purpose**: prove the post-narrow **scheduled** nightly succeeded. This is the ONLY
> artifact that closes P0-rail1. Run 1 (`2026-12-09T00:30:05Z OK 210`) is **PRE-CHANGE**
> (the ACL narrow landed 14:27Z today) and MUST NEVER be presented as the closer.
> Host is pve-prod-hv03 (`ssh root@10.60.60.22`).

## 1. Exact capture command (identical to the one already on hv03)
```bash
# RUNS ON: pve-prod-hv03
pvesh get /cluster/tasks --output-format json | python3 -c '
  import json,sys,datetime as dt
  d=json.load(sys.stdin)
  v=[t for t in d if t.get("type")=="vzdump"]
  v.sort(key=lambda x:x.get("starttime",0),reverse=True)
  [print(dt.datetime.fromtimestamp(t["starttime"],dt.timezone.utc)
         .strftime("%Y-%m-%dT%H:%M:%SZ"),t["status"],t.get("id",""))
   for t in v[:3]]'
```

## 2. Expected closer
A **new** first line: `2026-12-10T00:30:0xZ OK 210`.
Distinct from the preserved run-1 row. Confirm the host clock crossed 00:30Z
(`date -u`) before judging — a still-in-the-future `next-run` means simply "not fired yet".

## 3. Fail-closed decision tree (if the closer is NOT present)
| Symptom | Action | Do NOT |
|---------|--------|--------|
| Newest is `2026-12-10T00:30Z job errors` | capture `pvesh get /nodes/pve-prod-hv03/tasks/<UPID>/log`; correlate with the narrow; **escalate** | ❌ do not roll back the ACL until the log proves the narrow caused it (could be an unrelated fs issue) |
| No 12-10 row at all, and `next-run` already passed | `systemctl status pvescheduler` on hv03 + `pvesh get /cluster/backup` next-run (LIST endpoint — single GET omits it); **escalate** | ❌ do not roll back the ACL; a scheduler miss ≠ an ACL fault |
| `OK` but a **wrong vmid** | do **not** close; the job `--vmid` list is explicit — escalate (a new guest must be added to the same change) | ❌ do not treat any `OK` as the closer |
| Content-list works but scheduled run fails | the difference is the **scheduler+token chain**, not the token alone; capture UPID log | ❌ do not claim rail1 from content-list or a forced backup |

## 4. Post-capture follow-ups (only after the `2026-12-10T00:30:0xZ OK` row is seen)
Paste the row to the reviewer out-of-band, then request GO to:
- flip `docs/audit/pbs01-2026-12/FINDINGS.md` N-3 → `mitigated (P0 marketplace narrow + run-2 OK; llm half OPEN)`.
- write the CHANGELOG `### Changed` line (one row, five-column table).
- mark **P0-rail1 DONE** in `REMEDIATION_PLAN.md` and re-evaluate the closure rule.

## 5. Preservation note
Run 1 stays archived as PRE-CHANGE in
`docs/audit/pbs01-2026-12/evidence/run1-nightly-scheduled-20261209T141500Z-hv03.txt`.
Save this run-2 capture as
`docs/audit/pbs01-2026-12/evidence/run2-nightly-post-narrow-<YYYYMMDDTHHMMSSZ>-hv03.txt`.
