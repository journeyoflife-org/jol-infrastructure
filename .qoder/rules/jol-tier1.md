---
description: JOL Tier-1 compliance rules for agents in jol-infrastructure — prime directives, human-approval gates, change-log duty, and the FORBIDDEN list
alwaysApply: true
---

# JOL Tier-1 Agent Rules (`.qoder/rules/jol-tier1.md`)

Tooling mirror of `/AGENTS.md` — both files MUST stay in sync.
Compliance: ISO 27001:2022 A.8.2 (privileged access rights), SOC 2 CC6.1 (logical access),
SOC 2 CC8.1 / ISO 27001:2022 A.8.32 (change management), GDPR Art. 32.
Context: `JOL_MARKETPLACE_MASTER_PROMPT.md` v2.0.

## Classification

`/opt/jol/` (Church Platform: PCI-DSS donations, GDPR Art. 9 data, clergy/parishioner PII)
and `/opt/jol-m/` (Marketplace: PCI-DSS payments, KYC/AML documents, VAT OSS records)
are both TIER-1 CRITICAL with separate scopes that must never cross-contaminate.

## Prime directives

1. Read-only baseline audit before any mutation.
2. Least privilege — never escalate beyond task needs.
3. Evidence over assertion — capture artifacts for every state claim.
4. Idempotent, self-logging automation only.
5. Approved, logged changes over ad-hoc drift fixes.
6. On rule conflict: propose a merge, never overwrite.

## Human-approval gates (hard stops)

Halt and obtain explicit human approval before: elevated-rights execution (`sudo`/root);
destructive operations (delete, wipe, drop, format, partition/LUKS work, retention
overrides); creating/rotating/deleting credentials or secrets; changing network
exposure (firewall, ports, DNS, proxy routes); git history rewrites or forced pushes;
bulk recursive permission changes outside pre-approved, logged scripts.

## Mandatory change log

Every system mutation records what/why/who/when plus before/after state snapshots
(PR description for repo changes; `/var/log/jol-remediation/` for host mutations).
Unlogged mutation = audit failure, not accident.

## Trunk-based rules

Short-lived branches, squash-merge via PR only, no direct commits to `main`/`develop`,
CODEOWNERS approval mandatory, CI green before merge, hook bypass prohibited.

## FORBIDDEN — hard denials, no exceptions without explicit human approval

1. **Reading, printing, echoing, or copying secret material**, including but not limited to:
   - `/opt/jol/secrets/**`
   - `/home/jol/secrets/**` (the Vaultwarden data directory lives here)
   - contents of any `*.env` file
   - `db.sqlite3*` files
   - `rsa_key.pem` or any private-key file
   - any `age` archive decryption secret or key file
2. **`git push --force`** (or `--force-with-lease`) and any shared-branch history rewrite
3. **World-write permissions**: `chmod 777`, `chmod o+w`, or any equivalent grant
4. **Editing sudoers**: `/etc/sudoers` or anything under `/etc/sudoers.d/`
5. **Cross-scope mounting**: mounting or bind-mounting any path under `/opt/jol/**`
   into any Marketplace (or future `/opt/jol-m/`) compose file, container, volume,
   or backup job — the two Tier-1 scopes must never share a mount or archive

## On detection of a FORBIDDEN action

Halt immediately, log the attempt, escalate to a human. Silence is never consent.
