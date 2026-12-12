# CHG-pbs01-rpcbind

- **Title**: Disable `rpcbind` (port 111) on pbs01
- **Severity**: MEDIUM (N-1)
- **Finding ref**: FINDINGS.md N-1
- **Host**: pbs01 — script `scripts/pbs01-remediation/03-disable-rpcbind.sh`
- **Impact if not done**: rpcbind + all RPC services reachable on the iSCSI VLAN (10.70.70.10);
  unnecessary attack surface on a backup appliance.
- **Commands to run**:
  ```
  # RUNS ON pbs01 — DRY:
  ssh pbs01 'bash -s' < scripts/pbs01-remediation/03-disable-rpcbind.sh
  # APPLY:
  ssh pbs01 'DRY_RUN=0 I_HAVE_A_CHANGE_TICKET=yes bash -s' < scripts/pbs01-remediation/03-disable-rpcbind.sh
  ```
- **Verification (fails closed)**: script aborts if any NFS mount/unit is active; post-run asserts
  `ss -tlnp | grep :111` empty and `is-enabled rpcbind.service` = disabled/static, else re-enables.
- **Rollback**: `systemctl enable --now rpcbind.socket rpcbind.service`
- **Window**: any (no data-path dependency); confirm no NFS consumer of pbs01 first.
- **Approver**: [[@JourneyOfLife]]  Date: ______
