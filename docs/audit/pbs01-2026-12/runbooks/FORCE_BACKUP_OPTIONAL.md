# FORCE_BACKUP (OPTIONAL path B) — requires explicit human `GO force-backup`

> **⚠ DOES NOT CLOSE P0-rail1.** A forced backup proves only the narrower question:
> *"is the `hv03-push` token still able to upload after the ACL narrow?"* — it proves the
> **token path**, NOT the **scheduler + token chain**. Only the `2026-12-10T00:30:0xZ`
> scheduled row closes rail1 (see `../evidence/CAPTURE_RUN2.md`). Use this to de-risk today,
> not to declare P0 closed.

**Host**: pve-prod-hv03 (`ssh root@10.60.60.22`) + pbs01 for the archive-side read.
**Prereq**: ACL narrow applied (done 14:27Z); rollback snapshot at pbs01
`/var/backups/jol-acl-pbs-store-20261209T142757Z.cfg`.

## Steps (human re-verifies each against the live node — do NOT guess verbs)

1. **Read the scheduled job's own parameters** (mirror them, don't invent):
   ```bash
   # RUNS ON: pve-prod-hv03
   pvesh get /cluster/backup/jolarca-hv03-nightly --output-format yaml | sed -n '1,40p'
   ```
   Note `storage`, `mode`, `vmid`, `notes-template`, and whether `--prune-backups` is on the
   job (it is: keep-daily=7/weekly=4/monthly=6 — the extra archive is trimmed automatically).

2. **Confirm the `vzdump` option set on this node** before composing the command:
   ```bash
   # RUNS ON: pve-prod-hv03
   vzdump --help 2>&1 | grep -iE 'storage|mode|notes-template|prune'
   ```

3. **Run an ad-hoc backup matching the job** (manual, NOT via scheduler; no `--quiet` so
   progress is readable):
   ```bash
   # RUNS ON: pve-prod-hv03
   vzdump 210 --storage jolarca-pbs01 --mode snapshot --notes-template 'force-backup-post-narrow'
   ```

4. **Capture verbatim.** On the hv03 task log look for `Backup job finished successfully`.
   Then confirm on pbs01 the NEW snapshot appears with that comment:
   ```bash
   # RUNS ON: pbs01 (needs a cached proxmox-backup-client login; password via prompt, NEVER argv)
   proxmox-backup-client snapshot list vm/210 --repository root@pam@localhost:pbs-store --ns jolarca-hv03 --output-format json \
     | python3 -c 'import json,sys; [print(s["backup-time"],s.get("comment","-")) for s in json.load(sys.stdin) if s.get("backup-id")=="210"]'
   ```

5. **Evidence** → `docs/audit/pbs01-2026-12/evidence/FORCE_BACKUP_<YYYYMMDDTHHMMSSZ>-hv03.txt`.

6. **Cleanup**: let keep-daily prune retire the extra archive. **Do not manually delete** any
   snapshot (§0.3 / rail 3).

## Rollback / abort
If step 3 fails on a permission error naming `/datastore/pbs-store`, the narrow broke the
token → restore: `proxmox-backup-manager acl update /datastore/pbs-store DatastoreAudit
--auth-id backup-jolarca@pbs` and `--auth-id pve-backup@pbs` (re-add), or `cp -p <rollback>
/etc/proxmox-backup/acl.cfg`, then re-open CHG-pbs01-acl-narrow.
