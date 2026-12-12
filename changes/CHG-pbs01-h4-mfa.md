# CHG-pbs01-h4-mfa

- **Title**: Enforce MFA on PBS admin + tenant identities; rotate `hv03-push`
- **Severity**: HIGH (H-4; gates the value of N-2 protect and NEW-2 SPOF reduction)
- **Finding ref**: FINDINGS.md H-4, NEW-2
- **Host**: pbs01 (**manual — cannot be scripted safely**; a bad TFA reset locks the sole custodian out)
- **Impact if not done**: single-factor `root@pam` owns the only copy of both trees → one
  credential/phishing ends recovery; also nullifies snapshot protection (N-2).
- **Commands to run** (interactive, Web UI at https://10.10.10.30:8007 or console):
  ```
  # RUNS ON pbs01 admin UI / console — NOT a batch script:
  # 1. root@pam -> Authentication -> add TOTP (store recovery keys OFFBOX)
  # 2. backup-jolarca@pbs -> add TOTP or bind to realm MFA
  # 3. rotate token: proxmox-backup-manager user generate-token backup-jolarca@pbs hv03-push-2 --expire 180d
  #    (capture secret ONCE into the PVE storage entry on hv03 — NEVER into chat/argv history)
  # 4. delete old token after the next nightly succeeds on the new one.
  ```
- **Verification**: `proxmox-backup-manager user tfa list root@pam` and `... backup-jolarca@pbs`
  return a non-empty entry (was EMPTY 2026-12-09); a login prompts for the second factor.
  New token proven by a successful `vzdump` to `jolarca-hv03`.
- **Rollback**: keep one recovery-key set before enabling TFA; if locked out, use the local
  console (no OOB net per C-4) → `qm`-equivalent PBS rescue / `pvesh` as root with recovery.
- **Window**: business hours with operator physically present (no OOB — C-4).
- **Approver**: [[@JourneyOfLife]]  Date: ______
