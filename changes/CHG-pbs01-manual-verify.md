# CHG-pbs01-manual-verify

- **Title**: Force an ad-hoc integrity verify of `pbs-store` (evidence before Jan 1)
- **Severity**: MEDIUM (H-2 verify half; restore half already CLOSED)
- **Finding ref**: FINDINGS.md H-2
- **Host**: pbs01 — script `scripts/pbs01-remediation/05-manual-verify.sh`
- **Impact if not done**: no proof the stored chunks verify; the monthly verify-job's first run
  is 2027-01-01, so the SOC 2 A1.2 integrity claim has no evidence until then.
- **Commands to run**:
  ```
  # RUNS ON pbs01 — DRY (default):
  ssh pbs01 'bash -s' < scripts/pbs01-remediation/05-manual-verify.sh
  # APPLY (non-destructive, re-runnable):
  ssh pbs01 'DRY_RUN=0 I_HAVE_A_CHANGE_TICKET=yes bash -s' \
    < scripts/pbs01-remediation/05-manual-verify.sh \
    | tee docs/audit/pbs01-2026-12/evidence/h2-verify-$(date -u +%Y%m%dT%H%M%SZ)-pbs01.txt
  ```
- **Verification**: script polls the task list until the `verify` task leaves `running` and
  prints FINAL status; require `OK`. Evidence file saved.
- **Rollback**: none (read-only pass). Keep the `pbs-store-verify` monthly job for the ongoing control.
- **Window**: off-peak; verify is I/O heavy but non-destructive.
- **Approver**: [[@JourneyOfLife]]  Date: ______
