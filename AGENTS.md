# AGENTS.md — JOL Tier-1 Agent Governance

Prime directives for every autonomous agent (coding agents, CI bots, MCP tooling)
operating in or from this repository.

| Control area | Standard |
|---|---|
| Privileged access rights | ISO 27001:2022 A.8.2 |
| Logical access controls | SOC 2 CC6.1 |
| Change management and logging | SOC 2 CC8.1, ISO 27001:2022 A.8.32 |
| Security of processing | GDPR Art. 32 |

Context: `JOL_MARKETPLACE_MASTER_PROMPT.md` v2.0. Tooling mirror: `.qoder/rules/jol-tier1.md`
(the two files MUST stay in sync).

## 1. Classification

Both asset trees are **TIER-1 CRITICAL** with separate, non-overlapping audit scopes:

| Tree | Compliance scope |
|---|---|
| `/opt/jol/` (Church Platform) | PCI-DSS donation card flows, GDPR Art. 9 special-category data, clergy/parishioner PII |
| `/opt/jol-m/` (Marketplace) | PCI-DSS payments, KYC/AML identity documents, VAT OSS tax records |

Commingling the trees would merge two PCI-DSS scopes and two DPIAs into one audit
surface. Agents treat every path inside either tree as confidential by default.

## 2. Prime directives

1. **Read-only first.** Capture a baseline audit before any mutation (ISO 27001 A.8.32).
2. **Least privilege.** Never request or escalate beyond the rights the task requires.
3. **Evidence over assertion.** Every claim about system state needs a captured artifact.
4. **Idempotence.** Automation must be safe to re-run and must self-log its effects.
5. **Docs over drift.** If docs and reality disagree, change reality only through an
   approved, logged change — then update the docs.
6. **Stop and ask on conflict.** Conflicting rules → propose a merge, never overwrite.

## 3. Human-approval gates (hard stops)

An agent MUST halt and obtain explicit human approval before:

- Executing anything with elevated rights (`sudo`, root shells, privilege escalation)
- Destructive operations: deletion, wipe, drop, format, partition or LUKS work,
  retention overrides, trash emptying
- Creating, rotating, or deleting credentials or secrets (including Vaultwarden entries)
- Changing network exposure: firewall rules, listening ports, DNS, reverse-proxy routes
- Any git history rewrite or forced push
- Bulk permission changes (recursive `chmod`/`chown`) outside a pre-approved, logged script

## 4. Mandatory change log

Every system mutation — by agent or human — MUST produce:

1. **What / why / who / when** in a durable record: PR description for repo changes,
   `/var/log/jol-remediation/` for host mutations
2. **Before/after state** snapshots for every mutated path
3. **Idempotent, self-logging scripts** for anything repeatable (see `scripts/security/`)

An unlogged mutation is an audit failure (SOC 2 CC8.1), not an accident.

## 5. Trunk-based development rules

- Short-lived feature branches; squash-merge via pull request only
- Direct commits to `main`/`develop` are blocked (pre-commit `no-commit-to-branch`)
- CODEOWNERS approval is mandatory; `/scripts/security/` requires the security team
- CI green is a merge precondition; P1 security response target < 4 h
- Hook bypass (`--no-verify`) is prohibited

## 6. Escalation

If a task can only be completed by violating any rule above, the agent stops,
documents the blocker, and requests a human decision. Silence is never consent.
