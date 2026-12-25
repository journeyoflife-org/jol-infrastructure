# CHG-hv02-vzdump-coverage-304-316 — backup coverage for nine unbacked hv02 guests

**Status: DRAFT — for owner review. NOT applied to any host.**
**Date:** 2026-12-25  **Change class:** backup  **Risk:** LOW (backup-only; no guest mutation)
**Amended 2026-12-25:** guest 316 moved to its own `ca-lab-hv02` namespace and
namespaces confirmed as the interim isolation mechanism (owner decisions D1/D2, §11).

## 0. Measured baseline (read live 2026-12-25, not inferred)

`/etc/pve/jobs.cfg` on hv02 holds exactly two enabled jobs:

| Job | Schedule | Storage | VMIDs | repeat-missed |
|-----|----------|---------|-------|---------------|
| `jol-hv02-nightly` | 04:00 | `jol-pbs01` | 301,302,303 | yes |
| `jolarca-hv02-nightly` | 04:10 | `jolarca-pbs01` | 312,313,314 | **no (defect)** |

`/etc/pve/storage.cfg` defines two `pbs:` stanzas, both `datastore pbs-store`,
`server 10.10.10.30`, namespaces `jol-hv02` and `jolarca-hv02`, same TLS
fingerprint `4B:A9:7E:0B:9A:89:EE:1A:9F:64:2C:40:E1:8F:3A:4A:91:92:D4:29:ED:F5:A6:1B:1D:B3:26:E6:4C:54:92`.
pbs01 exposes a **single datastore** `pbs-store` (`/backup-pool/pbs-store`);
tenant separation is by **namespace**, not by datastore.

Unbacked running guests (nine): **304,305,306** (vv), **307,308,309,310,311**
(ca), **316** (ca-lab). No `vv-*`/`ca-*`/`ca-lab-*` storage stanza or namespace
exists.

## 1. Executor role
`oncall-platform` (human). Agent drafts and verifies only; it does not apply.

## 2. Approver role
Platform owner (single-operator interim governance, ADR-012). Four-eyes is
dormant in this org; approval is recorded on the PR plus this record.

## 3. Target environment and device list
- `pve-prod-hv02` (10.60.60.21): `/etc/pve/jobs.cfg`, `/etc/pve/storage.cfg`.
- `pbs01` (10.10.10.30): namespaces `vv-hv02`, `ca-hv02`, `ca-lab-hv02`; push
  tokens; ACL rows.
- Guests 304–311, 316 (read-only with respect to this change).

## 4. Maintenance window and expected duration
No guest downtime (`mode snapshot` streams without pausing the guest). Any
window; ~25 minutes of operator time. First full backups run at the next
04:20/04:30/04:40 slots and will be long (~370 GiB raw aggregate); schedule
them off peak.

## 5. Pre-flight checks (run and paste output before applying)
1. Capacity: `ssh pbs01 'zfs list /backup-pool; du -sh /backup-pool/pbs-store/.chunks'`
   — require free ≥ 1.5 × 370 GiB ≈ 560 GiB, else **abort**.
2. Current jobs: `ssh hv02 'pvesh get /cluster/backup --output-format json'`
   — expect exactly the two jobs above.
3. Namespaces absent: `ssh pbs01 'ls /backup-pool/pbs-store/ns'`
   — expect only `jol-hv02`, `jolarca-hv02` (plus any pre-existing).
4. Fingerprint: `ssh hv02 'grep -A7 "pbs: jol-pbs01" /etc/pve/storage.cfg | grep fingerprint'`
   — must equal the value in §0, else **abort** (possible MITM).
5. Guests running + agent: `ssh hv02 'qm list'` — 304–311,316 `running`.

## 6. Apply steps (ordered; each idempotent; skip-if-present guards)
- **S1** pbs01 namespaces: create `vv-hv02`, `ca-hv02` and `ca-lab-hv02` under
  `pbs-store` (`proxmox-backup-manager namespace create pbs-store <ns>`); skip
  if present.
- **S2** pbs01 principals: create push tokens `backup-vvhv02@pbs!hv02-push`,
  `backup-cahv02@pbs!hv02-push` and `backup-calabhv02@pbs!hv02-push`. **Token
  secrets go to the secret store and are referenced by name only; never pasted
  into Git, this record, or a PR.**
- **S3** pbs01 ACL: grant the backup role to each token scoped to
  `/datastore/pbs-store/ns/vv-hv02`, `/datastore/pbs-store/ns/ca-hv02` and
  `/datastore/pbs-store/ns/ca-lab-hv02`, each with **propagate=0**. Verify with
  `proxmox-backup-manager acl list`; a row with propagate=1 at the datastore
  root is a cross-tenant grant → **abort**.
- **S4** hv02 storage stanzas: append the three `pbs:` blocks of Appendix B.
  `encryption-key` is **generated on-node at apply time** (never committed);
  the placeholder below must not survive application.
- **S5** hv02 jobs: append the three `vzdump:` blocks of Appendix A.
- **S5b** hv02 parity fix: add `repeat-missed 1` to `jolarca-hv02-nightly`
  (Appendix A, first hunk) so a missed window re-runs, matching the jol job.
- **S6** Watchdog: until JOL PR #313 merges (FRESH_GROUPS derived from the live
  job set), extend the `FRESH_GROUPS` default with the nine new groups
  `ns/vv-hv02/vm/304..306`, `ns/ca-hv02/vm/307..311` and
  `ns/ca-lab-hv02/vm/316`. After #313 merges this step is unnecessary —
  derivation covers them automatically.

## 7. Verification and success criteria
1. `pvesh get /cluster/backup` lists **five** enabled jobs.
2. Trigger one test run per new namespace:
   `ssh hv02 'vzdump 304 --storage vv-pbs01 --mode snapshot'` and
   `ssh hv02 'vzdump 316 --storage ca-lab-pbs01 --mode snapshot'`.
   Success: a snapshot directory named `YYYY-MM-DDThh:mm:ssZ` appears under
   `/backup-pool/pbs-store/ns/vv-hv02/vm/304/` and
   `/backup-pool/pbs-store/ns/ca-lab-hv02/vm/316/`, each with an `owner` file.
   Judge recency from the directory **name**, never mtime.
3. Watchdog: `jol-pbs01-health-check.sh` exits 0 with **0 CRITICAL** records for
   the new groups (gate 5c).
4. Restore drill and RTO recording are a **separate** change plan; not in scope
   here (AGENTS §6, one change class per PR).

## 8. Stop conditions
- Capacity below the §5.1 threshold → abort before S1.
- Fingerprint mismatch → abort (do not write storage stanzas).
- Any target guest not `running` or agent-less → skip that VMID, record it, do
  not silently drop it from the job.
- ACL row with propagate=1 above namespace level → abort and revoke.

## 9. Recovery path (incl. worst case)
- Rollback = delete the three `vzdump:` stanzas, the three `pbs:` stanzas, the
  ACL rows and the tokens. **Snapshots already written are retained**; deleting
  them is a separate, explicitly authorised erasure decision, never part of
  rollback.
- Worst case (datastore fills): nightly prune per retention
  (keep-daily=7/weekly=4/monthly=6) reclaims space; guests are unaffected
  because this change never mutates a guest.

## 10. Rollback owner and deadline
Owner (`oncall-platform` executor). Rollback within 24 h of any failed §7 check.

## 11. Owner decisions recorded (2026-12-25)
- **D1 — guest 316 gets its own namespace.** `lt-vilnius-01-ca-lab-yougile01`
  is a *lab* guest, so it backs up to `ca-lab-hv02` / `ca-lab-pbs01` rather than
  joining the production `ca-hv02` stream. This keeps lab snapshots separable
  for retention and erasure decisions.
- **D2 — namespaces are the interim isolation mechanism.** Dedicated PBS
  datastores per tenant are deferred as a later hardening decision; namespaces
  match the live config today. Revisit at the ~30-server delivery alongside the
  machine-readable-inventory trigger.

---

## Appendix A — `/etc/pve/jobs.cfg` diff (append; tabs are significant)

```diff
--- a/etc/pve/jobs.cfg
+++ b/etc/pve/jobs.cfg
@@ -14,6 +14,7 @@
 	prune-backups keep-daily=7,keep-monthly=6,keep-weekly=4
 	schedule 04:10
 	storage jolarca-pbs01
+	repeat-missed 1
 	vmid 312,313,314

+vzdump: vv-hv02-nightly
+	enabled 1
+	mode snapshot
+	prune-backups keep-daily=7,keep-monthly=6,keep-weekly=4
+	repeat-missed 1
+	schedule 04:20
+	storage vv-pbs01
+	vmid 304,305,306
+
+vzdump: ca-hv02-nightly
+	enabled 1
+	mode snapshot
+	prune-backups keep-daily=7,keep-monthly=6,keep-weekly=4
+	repeat-missed 1
+	schedule 04:30
+	storage ca-pbs01
+	vmid 307,308,309,310,311
+
+vzdump: ca-lab-hv02-nightly
+	enabled 1
+	mode snapshot
+	prune-backups keep-daily=7,keep-monthly=6,keep-weekly=4
+	repeat-missed 1
+	schedule 04:40
+	storage ca-lab-pbs01
+	vmid 316
```

## Appendix B — `/etc/pve/storage.cfg` diff (append; KEY generated on-node)

```diff
--- a/etc/pve/storage.cfg
+++ b/etc/pve/storage.cfg
@@ -0,0 +1,24 @@
+pbs: vv-pbs01
+	datastore pbs-store
+	server 10.10.10.30
+	content backup
+	encryption-key <GENERATED ON NODE AT APPLY — NEVER COMMIT>
+	fingerprint 4B:A9:7E:0B:9A:89:EE:1A:9F:64:2C:40:E1:8F:3A:4A:91:92:D4:29:ED:F5:A6:1B:1D:B3:26:E6:4C:54:92
+	namespace vv-hv02
+
+pbs: ca-pbs01
+	datastore pbs-store
+	server 10.10.10.30
+	content backup
+	encryption-key <GENERATED ON NODE AT APPLY — NEVER COMMIT>
+	fingerprint 4B:A9:7E:0B:9A:89:EE:1A:9F:64:2C:40:E1:8F:3A:4A:91:92:D4:29:ED:F5:A6:1B:1D:B3:26:E6:4C:54:92
+	namespace ca-hv02
+
+pbs: ca-lab-pbs01
+	datastore pbs-store
+	server 10.10.10.30
+	content backup
+	encryption-key <GENERATED ON NODE AT APPLY — NEVER COMMIT>
+	fingerprint 4B:A9:7E:0B:9A:89:EE:1A:9F:64:2C:40:E1:8F:3A:4A:91:92:D4:29:ED:F5:A6:1B:1D:B3:26:E6:4C:54:92
+	namespace ca-lab-hv02
```

## Appendix C — secrets handling
No key material, token value or credential appears in this record or its PR.
Existing inline `encryption-key` values in the live `storage.cfg` are node-local
secret material; this change adds none to Git and flags the existing pattern
for a later hardening decision (move to a referenced secret store).

## Appendix D — monitoring coupling
Gate 5c of `scripts/maintenance/pbs01-health-check.sh` alerts on any archived
group absent from both FRESH_GROUPS and FROZEN_GROUPS. Steps S6 / PR #313 keep
the new groups monitored from first snapshot; without them the next nightly
push would raise a fresh ~69 h-style alert.
