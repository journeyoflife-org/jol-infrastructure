# CHG-pbs01-acl-narrow

- **Title**: Narrow whole-datastore `DatastoreAudit` (safe subset; token preserved)
- **Severity**: HIGH (N-3 / NEW-1 partial mitigation)
- **Finding ref**: `docs/audit/pbs01-2026-12/FINDINGS.md` N-3, NEW-1
- **Host**: pbs01
- **Impact if not done**: marketplace parent-user + church-client identities keep whole-store
  enumeration; but note the **token's** datastore audit is load-bearing and stays.
- **Commands to run** (script `scripts/pbs01-remediation/01-acl-narrow.sh`):
  ```
  # RUNS ON pbs01 — DRY first:
  ssh pbs01 'bash -s' < scripts/pbs01-remediation/01-acl-narrow.sh
  # APPLY after this ticket signed:
  ssh pbs01 'DRY_RUN=0 I_HAVE_A_CHANGE_TICKET=yes bash -s' < scripts/pbs01-remediation/01-acl-narrow.sh
  ```
- **Verification (fails closed)**: script asserts `backup-jolarca@pbs!hv03-push` STILL holds
  DatastoreAudit on `/datastore/pbs-store`; if not, it restores acl.cfg and exits non-zero.
  **Then the next scheduled nightly (2026-12-10T00:30Z) MUST report OK before closing** —
  an ACL read-back alone is not success (rail 1).
- **Rollback**: `proxmox-backup-manager acl update /datastore/pbs-store DatastoreAudit --auth-id <id>`
  for each removed principal, or `cp -p <BK> /etc/proxmox-backup/acl.cfg` (BK printed by the run).
- **Window**: low-traffic; NOT within 60 min of 02:30 EET nightly.
- **Approver**: [[@JourneyOfLife]]  Date: ______
- **Residual**: does NOT achieve A.8.13 segregation (shared datastore) — see DPIA_STUB.md;
  the real close is a datastore split (NEW-1, P0.4).
