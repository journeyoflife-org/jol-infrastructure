# CHG-hv02-vzdump-coverage-304-316 — backup coverage for nine unbacked hv02 guests

**Status: DRAFT — for owner review. NOT applied to any host.**
**Date:** 2026-12-25  **Change class:** backup  **Risk:** LOW (backup-only; no guest mutation)
**Amended 2026-12-25 (r2):** after §5 pre-flights — guest 316 to its own
`custos-lab-hv02` namespace; **reuse the pre-existing `custos-hv02` namespace**
for 307–311 instead of minting `ca-hv02`; fingerprint corrected to the live
value. Owner decisions D1/D2/D3 in §11.
**Amended (r3):** Appendix B gained the `username` and `nodes` fields that the live
`jol-pbs01` stanza proves are required (plus a note on the `--password` token
secret), and §6 S3 was corrected to the `acl:1`-at-namespace grant form actually
in use on pbs01.

## 0. Measured baseline (read live 2026-12-25, not inferred)

`/etc/pve/jobs.cfg` on hv02 holds exactly two enabled jobs:

| Job | Schedule | Storage | VMIDs | repeat-missed |
|-----|----------|---------|-------|---------------|
| `jol-hv02-nightly` | 04:00 | `jol-pbs01` | 301,302,303 | yes |
| `jolarca-hv02-nightly` | 04:10 | `jolarca-pbs01` | 312,313,314 | **no (defect)** |

`/etc/pve/storage.cfg` defines two `pbs:` stanzas, both `datastore pbs-store`,
`server 10.10.10.30`, namespaces `jol-hv02` and `jolarca-hv02`. The live PBS TLS
fingerprint (verified equal on pbs01 `proxy.pem` and in hv02 `storage.cfg`, so
no interception) is:
`4B:93:A9:7E:0B:9A:89:EE:1A:9F:64:2C:40:E1:8F:3A:4A:91:92:D4:29:ED:F5:A6:1B:1D:B3:26:E6:4C:54:92`

pbs01 exposes a **single datastore** `pbs-store` (`/backup-pool/pbs-store`);
tenant separation is by **namespace**. Existing namespaces (read live):
`custos-hv02`, `jol-hv02`, `jolarca-hv02`, `jolarca-hv03`.

**`custos-hv02` already exists but is empty** (0 snapshots, no groups) and is
**already provisioned**: `user.cfg` has `backup-custoshv02@pbs`, and `acl.cfg`
has `acl:1:/datastore/pbs-store/custos-hv02:backup-custoshv02@pbs:DatastorePowerUser`
(namespace-scoped; propagate=1 applies within that namespace only). No node
references it. Per decision D3 this change **reuses** it rather than creating a
parallel `ca-hv02`.

Unbacked running guests (nine): **304,305,306** (vv), **307,308,309,310,311**
(ca / Custos), **316** (ca-lab).

## 1. Executor role
`oncall-platform` (human). Agent drafts and verifies only; it does not apply.

## 2. Approver role
Platform owner (single-operator interim governance, ADR-012). Four-eyes is
dormant in this org; approval is recorded on the PR plus this record.

## 3. Target environment and device list
- `pve-prod-hv02` (10.60.60.21): `/etc/pve/jobs.cfg`, `/etc/pve/storage.cfg`.
- `pbs01` (10.10.10.30): namespaces `vv-hv02` (new), `custos-lab-hv02` (new),
  `custos-hv02` (reused); push tokens; ACL rows.
- Guests 304–311, 316 (read-only with respect to this change).

## 4. Maintenance window and expected duration
No guest downtime (`mode snapshot` streams without pausing the guest). Any
window; ~25 minutes of operator time. First full backups run at the next
04:20/04:30/04:40 slots and will be long (~370 GiB raw aggregate); schedule
them off peak.

## 5. Pre-flight checks (run and paste output before applying)
1. Capacity: `ssh pbs01 'zfs list -o name,used,avail /backup-pool'`
   — measured 2.09 TiB avail; require ≥ 560 GiB, else **abort**.
2. Current jobs: `ssh hv02 'grep -E "^vzdump:|vmid|storage" /etc/pve/jobs.cfg'`
   — expect exactly the two jobs above.
3. Namespace state: `ssh pbs01 'ls /backup-pool/pbs-store/ns'`
   — expect `custos-hv02 jolarca-hv02 jolarca-hv03 jol-hv02`; require
   **`vv-hv02` and `custos-lab-hv02` absent** (to be created) and
   **`custos-hv02` present** (to be reused). If `custos-hv02` is unexpectedly
   absent, stop — D3 assumed it exists.
4. Fingerprint: `ssh pbs01 'openssl x509 -fingerprint -sha256 -noout -in /etc/proxmox-backup/proxy.pem'`
   and `ssh hv02 'grep -A7 "pbs: jol-pbs01" /etc/pve/storage.cfg | grep fingerprint'`
   — both must equal the §0 value, else **abort** (possible MITM).
5. Custos principal intact: `ssh pbs01 'grep -c backup-custoshv02 /etc/proxmox-backup/user.cfg'`
   — expect ≥ 1; the reuse depends on it.
6. Guests running + agent: `ssh hv02 'qm list'` — 304–311,316 `running`
   (verified 2026-12-25: 9/9 running, agent-OK).

## 6. Apply steps (ordered; each idempotent; skip-if-present guards)
- **S1** pbs01 namespaces: create **only** `vv-hv02` and `custos-lab-hv02` under
  `pbs-store` (`proxmox-backup-manager namespace create pbs-store <ns>`);
  **reuse** `custos-hv02` (skip — already present).
- **S2** pbs01 principals:
  - `custos-hv02`: create a push token under the **existing** user
    `backup-custoshv02@pbs` (e.g. `!hv02-push`); do not create a new user.
  - create users + push tokens `backup-vvhv02@pbs!hv02-push` and
    `backup-custoslabhv02@pbs!hv02-push`.
  - **Token secrets go to the secret store and are referenced by name only;
    never pasted into Git, this record, or a PR.**
- **S3** pbs01 ACL:
  - `custos-hv02`: grant already present —
    `acl:1:/datastore/pbs-store/custos-hv02:backup-custoshv02@pbs:DatastorePowerUser`
    — verify with `proxmox-backup-manager acl list`, add nothing.
  - grant `DatastorePowerUser` to the vv and custos-lab push tokens at the
    **namespace path** `/datastore/pbs-store/vv-hv02` and
    `/datastore/pbs-store/custos-lab-hv02` (note: acl.cfg paths carry **no `ns/`
    segment**), mirroring the existing custos row:
    `proxmox-backup-manager acl update <path> DatastorePowerUser --auth-id <token>`.
    A `propagate=1` row at a **namespace** path scopes to that namespace's
    children and is the form already in use; the only danger is a `propagate=1`
    row at the **datastore root** `/datastore/pbs-store`, which is cross-tenant
    → **abort** on that.
- **S4** hv02 storage stanzas: append the three `pbs:` blocks of Appendix B.
  `encryption-key` is **generated on-node at apply time** (never committed); the
  placeholder must not survive application.
- **S5** hv02 jobs: append the three `vzdump:` blocks of Appendix A.
- **S5b** hv02 parity fix: add `repeat-missed 1` to `jolarca-hv02-nightly`
  (Appendix A, first hunk) so a missed window re-runs, matching the jol job.
- **S6** Watchdog: until JOL PR #313 merges (FRESH_GROUPS derived from the live
  job set), extend the `FRESH_GROUPS` default with the nine new groups
  `ns/vv-hv02/vm/304..306`, `ns/custos-hv02/vm/307..311` and
  `ns/custos-lab-hv02/vm/316`. After #313 merges this is unnecessary.

## 7. Verification and success criteria
1. `pvesh get /cluster/backup` lists **five** enabled jobs.
2. Trigger one test run per new/reused namespace:
   `ssh hv02 'vzdump 304 --storage vv-pbs01 --mode snapshot'` and
   `ssh hv02 'vzdump 316 --storage custos-lab-pbs01 --mode snapshot'`.
   Success: a snapshot directory named `YYYY-MM-DDThh:mm:ssZ` appears under
   `/backup-pool/pbs-store/ns/vv-hv02/vm/304/` and
   `/backup-pool/pbs-store/ns/custos-lab-hv02/vm/316/`, each with an `owner`
   file. Judge recency from the directory **name**, never mtime.
3. Watchdog: `jol-pbs01-health-check.sh` exits 0 with **0 CRITICAL** for the new
   groups (gate 5c).
4. Restore drill and RTO recording are a **separate** change plan (one class).

## 8. Stop conditions
- Capacity below the §5.1 threshold → abort before S1.
- Fingerprint mismatch → abort (do not write storage stanzas).
- `custos-hv02` namespace or `backup-custoshv02@pbs` user absent → abort; D3's
  reuse premise is invalid and a fresh namespace must be re-planned.
- Any target guest not `running` or agent-less → skip that VMID, record it.
- ACL row with propagate=1 above namespace level → abort and revoke.

## 9. Recovery path (incl. worst case)
- Rollback = delete the three `vzdump:` stanzas, the three `pbs:` stanzas, the
  two NEW namespaces (`vv-hv02`, `custos-lab-hv02`), the new tokens and the two
  new ACL rows. **Do NOT delete the reused `custos-hv02` namespace, its user or
  its pre-existing grant** — they predate this change. Snapshots already written
  are retained; deleting them is a separate authorised erasure decision.
- Worst case (datastore fills): nightly prune per retention reclaims space;
  guests are unaffected because this change never mutates a guest.

## 10. Rollback owner and deadline
Owner (`oncall-platform` executor). Rollback within 24 h of any failed §7 check.

## 11. Owner decisions recorded (2026-12-25)
- **D1 — guest 316 gets its own namespace**, named `custos-lab-hv02` (storage
  `custos-lab-pbs01`) to match the existing `custos-` prefix, not `ca-lab-hv02`.
- **D2 — namespaces are the interim isolation mechanism.** Dedicated PBS
  datastores per tenant are deferred to the ~30-server hardening review.
- **D3 — reuse the pre-existing `custos-hv02` namespace** for 307–311 rather
  than creating `ca-hv02`, because §5 found it already provisioned (empty
  namespace + `backup-custoshv02@pbs` user + namespace-scoped grant). Creating a
  parallel target would be shadow drift.
- **Naming divergence (documented, not fixed here):** ADR-0003 owner code is
  `ca`, but the live PBS namespace/prefix is `custos`. Reconciling the two is a
  separate naming change; this plan follows the live `custos-` convention.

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
+vzdump: custos-hv02-nightly
+	enabled 1
+	mode snapshot
+	prune-backups keep-daily=7,keep-monthly=6,keep-weekly=4
+	repeat-missed 1
+	schedule 04:30
+	storage custos-pbs01
+	vmid 307,308,309,310,311
+
+vzdump: custos-lab-hv02-nightly
+	enabled 1
+	mode snapshot
+	prune-backups keep-daily=7,keep-monthly=6,keep-weekly=4
+	repeat-missed 1
+	schedule 04:40
+	storage custos-lab-pbs01
+	vmid 316
```

## Appendix B — `/etc/pve/storage.cfg` diff (append; KEY generated on-node)

```diff
--- a/etc/pve/storage.cfg
+++ b/etc/pve/storage.cfg
@@ -0,0 +1,30 @@
+pbs: vv-pbs01
+	datastore pbs-store
+	server 10.10.10.30
+	content backup
+	encryption-key <GENERATED ON NODE AT APPLY — NEVER COMMIT>
+	fingerprint 4B:93:A9:7E:0B:9A:89:EE:1A:9F:64:2C:40:E1:8F:3A:4A:91:92:D4:29:ED:F5:A6:1B:1D:B3:26:E6:4C:54:92
+	namespace vv-hv02
+	nodes pve-prod-hv02
+	username backup-vvhv02@pbs!hv02-push
+
+pbs: custos-pbs01
+	datastore pbs-store
+	server 10.10.10.30
+	content backup
+	encryption-key <GENERATED ON NODE AT APPLY — NEVER COMMIT>
+	fingerprint 4B:93:A9:7E:0B:9A:89:EE:1A:9F:64:2C:40:E1:8F:3A:4A:91:92:D4:29:ED:F5:A6:1B:1D:B3:26:E6:4C:54:92
+	namespace custos-hv02
+	nodes pve-prod-hv02
+	username backup-custoshv02@pbs!hv02-push
+
+pbs: custos-lab-pbs01
+	datastore pbs-store
+	server 10.10.10.30
+	content backup
+	encryption-key <GENERATED ON NODE AT APPLY — NEVER COMMIT>
+	fingerprint 4B:93:A9:7E:0B:9A:89:EE:1A:9F:64:2C:40:E1:8F:3A:4A:91:92:D4:29:ED:F5:A6:1B:1D:B3:26:E6:4C:54:92
+	namespace custos-lab-hv02
+	nodes pve-prod-hv02
+	username backup-custoslabhv02@pbs!hv02-push
```

## Appendix C — secrets handling
No key material, token value or credential appears in this record or its PR.
The TLS fingerprint is public and is not a secret. Existing inline
`encryption-key` values in the live `storage.cfg` are node-local secret
material; this change adds none to Git and flags the existing pattern for a
later hardening decision.

## Appendix D — monitoring coupling
Gate 5c of `scripts/maintenance/pbs01-health-check.sh` alerts on any archived
group absent from both FRESH_GROUPS and FROZEN_GROUPS. Steps S6 / PR #313 keep
the new groups monitored from first snapshot; without them the next nightly push
would raise a fresh alert.

## Appendix E — pre-existing ACL finding (out of scope, tracked separately)
`acl.cfg` carries `acl:1:/datastore/pbs-store:<five principals>:DatastoreAudit`
— propagate=1 at the datastore root, i.e. cross-tenant audit visibility. It
predates this change and is not modified here; recommend a separate
least-privilege ticket.
