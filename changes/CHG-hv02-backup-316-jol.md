# CHG-hv02-backup-316-jol — add VM 316 (YouGile) to the Journey of Life backup stream

**Status: DRAFT — contingent on ADR-0013 acceptance (YouGile = JoL spoke-owned).**
**Date:** 2026-12-25  **Change class:** backup  **Risk:** LOW (backup-only; no guest mutation)
**Follow-up to** `CHG-hv02-vzdump-coverage-304-316.md`, which deferred 316 pending
the ownership decision. ADR-0013 §3 resolves that owner: **Journey of Life**.

## 0. Measured baseline (2026-12-25)

The JoL backup path on hv02 already exists and is live:
- job `jol-hv02-nightly` 04:00 → storage `jol-pbs01`, vmid `301,302,303`;
- storage `jol-pbs01` → `datastore pbs-store`, `namespace jol-hv02`,
  `nodes pve-prod-hv02`, `username backup-jolhv02@pbs!hv02-push` (active);
- guest **316** (`lt-vilnius-01-ca-lab-yougile01`) is `running`, agent-OK, and
  currently **unbacked**.

Because YouGile is JoL-owned, 316 belongs to the **existing `jol-hv02` namespace
via `jol-pbs01`**. **No new PBS namespace, storage, user or token is required** —
this change touches only hv02 `jobs.cfg`.

## 1. Executor role
`oncall-platform` (human). Agent drafts and verifies only; it does not apply.

## 2. Approver role
Platform owner (single-operator interim governance, ADR-012).

## 3. Target environment and device list
- `pve-prod-hv02` (10.60.60.21): `/etc/pve/jobs.cfg` only.
- `pbs01`: **no change** (reuses `jol-hv02` / `jol-pbs01` / push token).
- Guest 316 (read-only).

## 4. Maintenance window and expected duration
No downtime; ~2 minutes. First full backup of 316 runs at the next 04:50 slot
(~50 GiB raw).

## 5. Pre-flight checks
1. `ssh hv02 'pvesm status jol-pbs01'` — must be **active**.
2. `ssh hv02 'qm status 316'` — **running**; `qm agent 316 ping` — OK.
3. `ssh pbs01 'ls /backup-pool/pbs-store/ns'` — `jol-hv02` present.
4. Capacity headroom for +50 GiB (already ≥ 480 GiB free per the parent plan).

## 6. Apply steps
- **S1** create a **separate** lab job so 316 keeps independent retention and its
  group stays separately erasable (the D1 rationale, now under JoL):
  ```
  pvesh create /cluster/backup --id jol-lab-hv02-nightly --storage jol-pbs01 \
    --vmid 316 --schedule 04:50 --mode snapshot \
    --prune-backups keep-daily=7,keep-weekly=4,keep-monthly=6 --repeat-missed 1 --enabled 1
  ```
  *Alternative (rejected):* append 316 to `jol-hv02-nightly` — simpler but couples
  a lab guest's retention/erasure to the production trio job.
- **S2** No PBS-side change (namespace, storage, token all reused).
- **S3** Watchdog: with `jol-pbs01-health-check.sh` at the derived version
  (`daa102895b…`, JOL #313) deployed on pbs01, `ns/jol-hv02/vm/316` is derived
  automatically once its first snapshot lands — no manual `FRESH_GROUPS` edit.

## 7. Verification and success criteria
1. `pvesh get /cluster/backup` lists `jol-lab-hv02-nightly` (enabled).
2. Test push: `ssh hv02 'vzdump 316 --storage jol-pbs01 --mode snapshot'`; then on
   pbs01 `ls /backup-pool/pbs-store/ns/jol-hv02/vm/316` shows a `YYYY-MM-DDThh:mm:ssZ`
   directory with an `owner` file. Judge recency from the **name**, not mtime.
3. Watchdog exits 0 with **0 CRITICAL** for the group (gate 5c).

## 8. Stop conditions
- `jol-pbs01` not active → abort.
- 316 not running / agent-less → skip and record.
- ADR-0013 not yet Accepted → do not apply (this change presumes the JoL ruling).

## 9. Recovery path
- Rollback: `pvesh delete /cluster/backup/jol-lab-hv02-nightly`. Snapshots already
  written are retained (erasure is a separate authorised decision). No PBS object
  to remove because none was created.

## 10. Rollback owner and deadline
Owner (`oncall-platform`). Within 24 h of a failed §7 check.

## Linked separate-class follow-ups (NOT in this change)
- **Guest rename** `lt-vilnius-01-ca-lab-yougile01` → `…-jol-lab-yougile01`
  (ADR-0003 owner token must match the owning tenant). This is a **naming** change
  class, not backup; the job above targets **vmid 316** and works regardless of the
  name, so the rename can land independently and later.
- **VMID block ratification** for 316 (outside the ratified 300–313 range) —
  ADR-0013 open question #3.
- **Template 9004 lineage** — 316 inherits a JoL template, which is now *consistent*
  with JoL ownership, so this is no longer a cross-tenant leak for 316 (it is for any
  non-JoL clone).

## Contingency
If YouGile is later reclassified as the **estate-wide** PM tool, ownership moves to a
populated Custos spoke and 316's backup target becomes `custos-hv02` / `custos-pbs01`
(see the parent plan). This job would then be re-pointed; the vmid and schedule stay.
