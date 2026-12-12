# CHG-pbs01-protect-snapshots

- **Title**: Protect (immutable-flag) keep-weekly/monthly `vm/210` snapshots in `jolarca-hv03`
- **Severity**: HIGH (N-2) — **defense-in-depth only**
- **Finding ref**: FINDINGS.md N-2, NEW-2
- **Host**: pbs01 — script `scripts/pbs01-remediation/06-protect-snapshots.sh`
  (`proxmox-backup-client snapshot protected update`; no `proxmox-backup-manager snapshot` verb exists)
- **Impact if not done**: a compromised `hv03-push` token or root can delete the only copy
  (compounds H-3 no-off-site).
- **Depends on**: **CHG-pbs01-h4-mfa first** — protection is defeatable by single-factor root@pam.
- **Commands to run**:
  ```
  # RUNS ON pbs01 — DRY (default; needs a prior 'proxmox-backup-client login', no password in argv):
  ssh pbs01 'bash -s' < scripts/pbs01-remediation/06-protect-snapshots.sh
  # APPLY — choose retention targets explicitly (weekly/monthly), NOT the 'green-try' test:
  ssh pbs01 'APPLY=1 I_HAVE_A_CHANGE_TICKET=yes PROTECT_TIMES="<epoch1,epoch2,...>" bash -s' \
    < scripts/pbs01-remediation/06-protect-snapshots.sh
  ```
- **Verification**: script re-reads `snapshot list` and shows `protected=True` for the chosen
  epochs; `green-try` MUST remain unprotected.
- **Rollback**: `proxmox-backup-client snapshot protected update vm/210/<ts> 0 --ns jolarca-hv03`
- **Window**: any; low risk (metadata flag).
- **Residual / honesty**: N-2 is NOT closed by this. True immutability requires the off-site
  object-lock target (#178 / H-3). Record it as "mitigated, immutability pending #178."
- **Approver**: [[@JourneyOfLife]]  Date: ______
