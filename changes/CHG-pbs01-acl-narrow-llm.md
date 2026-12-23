# CHG-pbs01-acl-narrow-llm   *** CLOSED 2026-12-23 — MOOT: the `jol-llm-backup@pbs` user + its whole-store `DatastorePowerUser` grant are GONE (identity removed on `llm-prod-lt01` retirement 2026-12-06; re-measured — no `llm` line in acl.cfg, no `llm` user). DO NOT run the narrow against a non-existent principal. See #301. ***

- **Title**: pbs01 — scope down `jol-llm-backup@pbs` whole-store `DatastorePowerUser`
- **Severity**: HIGH (cross-tree commingling, SECOND half of N-3; church→marketplace direction)
- **Finding ref**: FINDINGS.md N-3 / NEW-1; `docs/audit/pbs01-2026-12/evidence/llm-verbs-*.txt`
- **Host**: pbs01

## Why HIGH (measured, not assumed)
`user permissions jol-llm-backup@pbs` (read 2026-12-09, `p0` capture) returns, **propagated (`*`)**:
```
Path: /datastore/pbs-store            - Datastore.Backup (*) / Datastore.Prune (*)
Path: /datastore/pbs-store/jol-hv01   - Datastore.Backup (*) / Datastore.Prune (*)
Path: /datastore/pbs-store/jolarca-hv03 - Datastore.Backup (*) / Datastore.Prune (*)
```
Source line: `acl:1:/datastore/pbs-store:jol-llm-backup@pbs,jol-llm-backup@pbs!llm-token:DatastorePowerUser`.
This is **worse than enumeration**: the church LLM backup identity has effective **Backup + Prune
(write/delete)** on BOTH `jol-hv01` (special-category) **and `jolarca-hv03` (marketplace)**. §0.2
forbids the trees sharing an audit surface; ISO A.8.13 backup segregation applies.

## Current → Target
- **Now**: `DatastorePowerUser` on `/datastore/pbs-store`, propagated, for `jol-llm-backup@pbs`
  AND its `!llm-token`.
- **Target**: privileges ONLY on the LLM's own subtree. **Verify the real namespace first**
  (fleet convention: church LLM backups land in `ns/jol-llm`) — do NOT assume.

## Pre-checks the ticket MUST include (read-only, on pbs01 / llm host)
1. `proxmox-backup-manager user permissions 'jol-llm-backup@pbs'`  → capture current.
2. On **llm-prod-lt01**: read the PBS repository string + namespace from its client config /
   the PVE storage stanza — confirm the namespace it actually writes (`jol-llm`?) and whether it
   authenticates via the **token** `!llm-token` (tokens need their OWN grant; parent is not honored).
3. Enumerate every job/user acting as `jol-llm-backup*`; confirm the scoped target covers ALL of them.

## Commands (dry first, then apply) — CORRECTED VERBS
> `proxmox-backup-manager acl delete` **does not exist** on PBS 4.2.0. Removal is
> `acl update <path> <role> --auth-id <id> --delete 1`. `--propagate` default is true.
```bash
# snapshot first (rollback):
cp -p /etc/proxmox-backup/acl.cfg /var/backups/jol-acl-pbs-store-$(date -u +%Y%m%dT%H%M%SZ)-preLlm.cfg
# ADD the scoped grant BEFORE removing the wide one (avoid a no-access window):
proxmox-backup-manager acl update /datastore/pbs-store/<ns-llm> DatastorePowerUser --auth-id 'jol-llm-backup@pbs'          --propagate 1
proxmox-backup-manager acl update /datastore/pbs-store/<ns-llm> DatastorePowerUser --auth-id 'jol-llm-backup@pbs!llm-token' --propagate 1
# NOW drop the whole-store grant (one role line per path; converge, do not leave dupes):
proxmox-backup-manager acl update /datastore/pbs-store DatastorePowerUser --auth-id 'jol-llm-backup@pbs'          --delete 1
proxmox-backup-manager acl update /datastore/pbs-store DatastorePowerUser --auth-id 'jol-llm-backup@pbs!llm-token' --delete 1
```

## Verification (fail-closed)
- `user permissions jol-llm-backup@pbs` shows ONLY the `<ns-llm>` path; `jolarca-hv03` and
  `jol-hv01` no longer appear.
- Then run the LLM host's **next scheduled backup** (or a manual `vzdump`/`proxmox-backup-client`
  on llm-prod-lt01) and confirm success BEFORE closing. An ACL read-back alone is not success.

## Rollback
`cp -p /var/backups/jol-acl-pbs-store-<preLlm>.cfg /etc/proxmox-backup/acl.cfg`  (or re-add the
whole-store `DatastorePowerUser` for both auth-ids).

## Ordering / risk note
This is the **second** commingling half. The first (marketplace) was applied 2026-12-09T14:27Z and
is **not yet proven by the 2026-12-10 scheduled nightly**. **Do NOT narrow the llm side until the
marketplace run-2 is confirmed OK** — otherwise two unproven changes land on one datastore and a
failure can't be attributed. Sequenced: marketplace rail1 → then `GO llm-narrow`.

- **Owner**: [[TBD]]  **Approver**: [[TBD]]  **Window**: [[TBD]] (off llm backup schedule)
- **Residual**: like the marketplace half, on a SHARED datastore the tenant still needs some
  datastore-level access — the durable fix is the datastore split (DPIA_STUB.md).
