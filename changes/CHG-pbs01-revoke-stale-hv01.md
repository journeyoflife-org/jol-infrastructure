# CHG-pbs01-revoke-stale-hv01

- **Title**: Revoke `pve-backup@pbs` access on dead namespace `jol-hv01` (access only)
- **Severity**: MEDIUM (H-5; ISO A.8.10 access-deletion + A.9.2.5 review)
- **Finding ref**: FINDINGS.md H-5, N-3 (church client whole-store audit)
- **Host**: pbs01 — script `scripts/pbs01-remediation/02-revoke-stale-hv01.sh`
- **HARD LIMIT**: revokes ACCESS only. **No snapshot deleted.** The 27 `jol-hv01` groups
  (undecryptable, church key lost) remain on disk; their disposal is a separate human/DPO
  decision (#183 forbids deletion; retention pending).
- **Impact if not done**: a decommissioned producer's client keeps `DatastorePowerUser` on
  `jol-hv01` and whole-store `DatastoreAudit` → stale live access (A.9.2.5 finding).
- **Commands to run**:
  ```
  # RUNS ON pbs01 — DRY (default; prints the 27-group read-only count first):
  ssh pbs01 'bash -s' < scripts/pbs01-remediation/02-revoke-stale-hv01.sh
  # APPLY:
  ssh pbs01 'DRY_RUN=0 I_HAVE_A_CHANGE_TICKET=yes bash -s' < scripts/pbs01-remediation/02-revoke-stale-hv01.sh
  ```
- **Verification**: post-grep of `acl.cfg` shows no `:jol-hv01:` grants for `pve-backup@pbs*`;
  `find .../ns/jol-hv01 -maxdepth 2 -type d -name '2*' | wc -l` STILL = 27 (data untouched);
  ISO A.8.10 record printed to the evidence file.
- **Pre-check**: confirm NO live vzdump job targets `jol-hv01` (hv01 decommissioned).
- **Rollback**: `proxmox-backup-manager acl update /datastore/pbs-store/jol-hv01 DatastorePowerUser --auth-id pve-backup@pbs`
  (and `!pve-token`), or restore the pre-02 acl.cfg backup printed by the run.
- **Window**: any (dead tenant).
- **Approver**: [[@JourneyOfLife]]  Date: ______
