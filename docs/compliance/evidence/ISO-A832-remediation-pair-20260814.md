# ISO 27001 A.8.32 — Remediation Before/After Evidence Pair

| | |
|---|---|
| Date | 2026-08-14 |
| Purpose | Cryptographically anchored before/after evidence pair for the Tier-1 baseline remediation (`scripts/security/remediate-tier1-baseline.sh`) |
| Compliance | ISO 27001:2022 A.8.32 (change management), A.5.9 (inventory of information and other associated assets), SOC 2 CC4.1 (monitoring of controls/evidence) |
| **Status** | **BLOCKED — AFTER evidence does not exist. No pair can be certified.** |

## 1. BEFORE evidence (verified, hash-anchored)

| Field | Value |
|---|---|
| Audit dir | `/home/jol/jol-audit-20260814-172550/` |
| Report | `report.txt` (2349 lines, mtime 2026-08-14 17:25:56 +03) |
| SHA-256 | `2e9c574ed0e4b039d4ed33836552d8ddb57de7d3bab63862cf50753d83760503` |
| Companion artifacts | `world_writable.txt` (295 lines), `secret_like.txt`, `git_inventory.txt`, `sockets.txt`, `recent_changes.txt` |

## 2. AFTER evidence — MISSING

`sudo bash /home/jol/jol_baseline_audit.sh` was reported as executed, but verification
found **no new audit directory**: the script creates a fresh timestamped directory on
every run, and `ls -d /home/jol/jol-audit-*` returns only the BEFORE dir. The audit
therefore never ran. State probes confirm the remediation is also still unapplied
(consistent with INC-20260814-01):

| Probe | Expected if remediated | Observed 2026-08-14 (this verification) |
|---|---|---|
| `/home/jol/secrets`, `.../vaultwarden` | `700 root:root` | `775 jol:jol` |
| Plaintext prod dump | absent | **present** (`jol_lt_platform_prod_backup_2026_07_18.dump`) |
| `/opt/jol/backups/encrypted/` | present, one `*.age` | absent |
| `/opt/jol/backup/log-residue-20260221` | present | absent |
| World-writable (excl. symlinks, excl. tmp) | 0 | 295 — identical to BEFORE |

AFTER dir: — (pending)
AFTER report SHA-256: — (pending)

## 3. Incident addendum — second occurrence

INC-20260814-01 addendum: a second execution claim ("apply run", then "audit re-run")
has now been made without corresponding on-disk evidence. Pattern: claimed execution,
no artifact. Process control added: **no Tier-1 execution claim is accepted without a
pasted artifact (command output, tee'd log, or hash-anchored directory)**. Severity of
INC-20260814-01 remains Medium (no data impact) but the integrity concern is escalated
to the security owner.

## 4. Risk register — residuals (NOT dropped; carried forward)

Because the remediation is unapplied, every acceptance criterion from the original
audit remains OPEN. Rows RR-01..RR-04 (remediation items) plus RR-05.. (out-of-scope
residuals) stay on the register until evidenced closure:

| ID | Risk | Owner | Treatment | Status |
|---|---|---|---|---|
| RR-01 | C1 Vaultwarden store `775/644` exposure continues | Human ops | Apply R1 + verify + DR-2026-001 rotation | OPEN |
| RR-02 | C2 plaintext prod DB dump (GDPR Art. 9 data) world-readable | Human ops | Apply R2 (encrypt, round-trip, remove) | OPEN |
| RR-03 | Misleading `backup/` residue on dedicated mount | Human ops | Apply R3 quarantine | OPEN |
| RR-04 | 295 world-writable objects in Tier-1 tree | Human ops | Apply R4 sweep | OPEN |
| RR-05 | No encryption-at-rest (LUKS) on `/opt/jol`, `/opt/jol/data`, swap | Security owner | Encryption project (GDPR Art. 32) | OPEN |
| RR-06 | Mount options lack `nosuid,nodev` | Security owner | Planned remount window | OPEN |
| RR-07 | sudoers (`90-jol-nopass`) unverified — root review blocked | Security owner | Root inspection | OPEN |
| RR-08 | No service-user separation; human `jol` owns Tier-1 trees | Security owner | Ownership model per blueprint | OPEN |
| RR-09 | Plaintext `.env`/`.env.local` in working trees (7 files) | App teams | Move values to Vaultwarden injection | OPEN |
| RR-10 | No offsite backup replication (pbs01 unused by this host) | Human ops | PBS-native replication task | OPEN |
| RR-11 | Exposure surface: Prometheus 9090 + Dropbox 17500 on 0.0.0.0 | Security owner | Firewall/service review | OPEN |
| RR-12 | Hygiene: `qoder/`, `Project-Level-Configuration/`, `.Trash-1000`, `postgres-ca.crt` dir oddity | Human ops | Prune after review | OPEN |
| RR-13 | HTTPS git remotes not normalized to SSH | DevOps | Remote normalization | OPEN |
| RR-14 | TruffleHog pre-commit env fails to build locally (secret scan absent on dev hosts) | DevOps | Bump rev / binary hook | OPEN |

## 5. Required human actions to unblock

Run, in order, and paste the outputs (evidence requirement per §3):

```bash
# 1. The remediation itself (checklist: docs/security/remediation-gono-go-20260814.md STEP 3)
sudo bash /opt/jol/repos/jol-infrastructure/scripts/security/remediate-tier1-baseline.sh \
     | tee /tmp/rem-apply.log

# 2. The AFTER audit
sudo bash /home/jol/jol_baseline_audit.sh
```

On completion this document is updated with the AFTER dir name, AFTER SHA-256, the
before→after delta table, and per-criterion PASS rows — at which point the pair is
certified for the ISO A.8.32 evidence file. Marketplace-scope evidence will live in
`jol-m-compliance` (separate scope; never commingled with this file).
