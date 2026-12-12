# AUDIT REPORT — jol-infrastructure

- **Date (UTC)**: 2026-12-12T20:59Z
- **Repository**: `journeyoflife-org/jol-infrastructure` (public, GitHub free plan)
- **Local path**: `/opt/projects/journeyoflife/repos/jol-infrastructure`
- **Default branch**: `main` (`origin/HEAD -> origin/main`)
- **CI provider**: GitHub Actions (workflows: `infra-validate.yml`, `llm-validate.yml`, `pre-commit-autoupdate.yml`, `prod-apply.yml`, `terraform-plan.yml`)
- **Audit scope**: full-lifecycle review of branches, commits, PRs, issues. **READ-ONLY — no PRs merged, no branches deleted, no fixes pushed.**
- **Rollback anchor**: tag `pre-audit-20261212-205916` on `0a5093f` (current HEAD); `.git/config` backed up to `.staging/git-config.backup-20261212-205916`.

> **Naming discrepancy (flagged, not assumed)**: the task brief says "audit ... `jol-control`", but the workspace path, `git remote`, and every measurement are `jol-infrastructure`. `jol-control` is a *different* repo referenced in open issue #204. This report treats **jol-infrastructure** as the target. If `jol-control` was intended, stop before Phase 5 and re-scope.

---

## 1. Executive summary

The repo is a **polyglot IaC / compliance monorepo** (Terraform, Ansible, Helm, Kubernetes, OPA policies, and Python/bash CC8.1 gate scripts) — **not a Python application**, so `pytest`/`ruff`/`mypy`/`pip-audit` do not apply; the real test surface is `make test-gates` + linters enforced by GitHub Actions. Health is **good at the tracked-tree level and messy at the branch/PR-hygiene level**: on a CI-equivalent mirror of tracked files, gitleaks finds **0 leaks**, the CHANGELOG, record-stamp and tracked-artifact gates **PASS**, and `terraform fmt -check` is **clean**. The dominant risks are process, not code: (1) the current branch `docs/cc81-offline-fsck-all-three-vmids` is **34 commits ahead of main with a heavily dirty working tree and a deleted upstream** — a single-copy in-flight compliance workstream; (2) **16 open PRs are all non-green / BLOCKED** (none ready to merge via the normal path), 2 are in **merge conflict**; (3) **~30 local branches** carry stale, squash-merged, diverging, and worktree-bound refs needing reconciliation; (4) **main's commit signatures are unverifiable locally** (46 `E`, 5 `N`, 10 `U`, 0 `G`) and 5 commits on main are genuinely unsigned, i.e. landed through the sole-owner admin bypass rather than the `required_signatures` ruleset. No destructive action was taken and none is advised without explicit approval.

---

## 2. Inventory

### 2.1 Environment / inputs (detected)
| Item | Value |
|---|---|
| Read/write access | ✅ `gh` authed as `JourneyOfLife` (scopes: admin:org, repo, workflow); push over SSH |
| Working tree | ⚠ **DIRTY** — ~40 modified/new tracked files + ~18 untracked paths |
| Current branch | `docs/cc81-offline-fsck-all-three-vmids` — **upstream gone**, 34 ahead of main |
| Total commits (all refs) | 212 |
| Local branches | 30 |
| Remote branches | 29 (incl. 11 dependabot) |
| Tags | 2 (incl. new `pre-audit-*`) |
| Open PRs / merged / closed | 16 / 53 / 135 |
| Open issues | 59 |
| Tools present | terraform 1.17.2, shellcheck, checkov 3.4.5, trivy 0.71.2, gitleaks 8.30.1, helm, ansible-core 2.22.0, pre-commit 4.5.1 |
| Tools MISSING locally | **yamllint, opa, trufflehog** (CI parity gap — see F-6) |

### 2.2 Open PRs (all blocked; none merge-ready via normal path)
| PR | Title (short) | mergeable | merge state | Notes |
|---|---|---|---|---|
| #221/#220/#219 | deps: bump hashicorp/aws 5.100→6.75.0 (dev/prod/staging) | MERGEABLE | BLOCKED | Major version bump on a **frozen AWS tree** (ADR-009) — likely should be closed, not merged |
| #217 | Remove vendored pbs-secure-backup | MERGEABLE | BLOCKED | Ties to issue #218; branch in worktree `/tmp/wt-rmscaffold` |
| #149 | de-scope frozen AWS tree Phase 1 | **CONFLICTING** | DIRTY | Conflict suppresses CI scheduling |
| #141 | gate record-stamp integrity | **CONFLICTING** | DIRTY | Conflict suppresses CI scheduling |
| #120/#119/#118 | deps: bump hashicorp/tls 4.4.1→4.4.2 | MERGEABLE | BLOCKED | Low-risk patch bumps, frozen tree |
| #109/#108/#107/#106 | deps: bump GH Actions (kubectl/checkov/codeql/trufflehog) | MERGEABLE | BLOCKED | Action SHA/version bumps |
| #100 | feat(llm): context-load-probe | MERGEABLE | BLOCKED | |
| #99 | feat(llm): serve Qwen3-32B native 32k | MERGEABLE | BLOCKED | |
| #87 | deps: bump setup-opa | MERGEABLE | BLOCKED | Stale |

> Every open PR currently reports only **1 pending check-run**, not a full green suite. Two causes: (a) CONFLICTING PRs (#149, #141) do not get CI scheduled at all; (b) the rest are **BLOCKED** by the `protect-main` ruleset (required signatures + review gate the sole author cannot self-satisfy). **No PR is provably CI-green right now.**

### 2.3 Branch classification
| Class | Branches | Action posture |
|---|---|---|
| **Merged into origin/main** (fully-merged locals) | `docs/cc81-governance-exception-193`, `docs/correct-vaultwarden-host-claim`, `docs/record-jolsecrets-visibility`, `ops/tfstate-offdisk-backup`, `docs/gov-215`, `fix/cc81-f14-f21-closeout` | Safe delete candidates after confirming no open PR |
| **Squash-merged (upstream gone, 1–2 commits ahead)** | `chore/cc81-record-pr117-merge`, `chore/f3-rotate-cipassword-helper`, `chore/f3-sanitise-config-archive`, `chore/pbs01-gate3-f5`, `chore/pbs01-gc-schedule`, `docs/hv03-commissioning-182-183`, `docs/mikrotik-ssh-runbook`, `docs/sops-age-reconstruct-5b`, `docs/vm101-drill-changelog-guard`, `security/fleet-rollout-closure` | Verify content in main (`git cherry`), then delete; a couple may be the sole signed copy (see F-4) |
| **Active in-flight, remote deleted** | `docs/cc81-offline-fsck-all-three-vmids` (current, 34 ahead, **dirty tree**) | **Do NOT delete.** Highest-priority item — needs commit+push or explicit abandon |
| **Unmerged orphan with real work** | `remediation/hv01-offsite-backup-20261023` (12 ahead, gone) | Investigate — possible lost workstream |
| **Diverging history** | `docs/s0-remediation-review` (ahead 9, behind 20) | Rebase or abandon after review |
| **PR branches** | `chore/remove-vendored-scaffold`, `chore/descope-frozen-aws-phase1`, `fix/cc81-record-stamps-and-gate-debt`, `feat/context-load-probe`, `feat/llm-serve-native-context-32k` | Keep until PR resolved |
| **Worktree-bound (ephemeral `/tmp`)** | `chore/remove-vendored-scaffold`→`/tmp/wt-rmscaffold`, `docs/gov-215`→`/tmp/wt-docs`, `land-143`→`/tmp/wt-land`, `fix/cc81-f14-f21-closeout`→`...-f14f21` | `/tmp` worktrees vanish on reboot — confirm commits are pushed (see F-5) |
| **Local-only, no remote/PR** | `feat/governance-tier1-agent-rules`, `fix/cc81-drift-deploy-and-apt-records`, `fix/home-migration-orchestration`, `jol-compliance` | Triage: push+PR or delete |

---

## 3. Verification matrix

Committed gates run against the **tracked tree / current HEAD**; dynamic sampling noted where run on the dirty tree.

| Check | Command (run on: workstation) | Result |
|---|---|---|
| Gitleaks (CI-equivalent, tracked mirror) | `git ls-files`→tar mirror→`gitleaks detect --config .gitleaks.toml` | ✅ **no leaks, rc=0** |
| Gitleaks (raw dirty tree, for contrast) | `gitleaks detect --no-git --source .` | ⚠ 29 hits — **all in untracked `.staging/`, `pbs-secure-backup/`**; not committed secrets |
| Tracked-artifact secret guard | `bash scripts/maintenance/check-tracked-secrets.sh --self-test` | ✅ PASS (no `.tfstate/.tfvars/.key/.pem/.enc` tracked) |
| CHANGELOG table | `python3 scripts/maintenance/check-changelog-table.py --self-test` | ✅ PASS (146 rows, 0 new violations; 12 grandfathered debt tracked) |
| Record-stamp integrity | `python3 scripts/maintenance/check-record-stamps.py --self-test` | ✅ PASS (8 files; future-stamp lines in output are quoted/scheduler/superseded exemptions) |
| Terraform format | `terraform fmt -check -recursive -diff terraform/` | ✅ rc=0 |
| Shellcheck `scripts/` | `find scripts/ -name '*.sh' -exec shellcheck -x {} +` | ✅ rc=0 (only SC2329/SC2034 info-level; suppressed in CI) |
| Gate fixtures | `make test-gates` | ⚠ **TIMED OUT (rc=124, 180 s)** at `test-home-migration-e2e.sh`; its failures are a **dirty-workstation artifact** (stale `/tmp` state), and because home-migration sorts first it **masks all later hv0x fixtures** — inconclusive locally, CI is the enforcement point |
| Commit signatures on main | `git log main --format='%G?'` | ⚠ **0 `G`, 46 `E` (unverifiable — signer pubkey absent from local keyring), 10 `U`, 5 `N` (unsigned)** |
| yamllint / opa / trufflehog | — | ❌ **not runnable locally** (tools missing) — CI-only coverage |

---

## 4. Findings by severity

### CRITICAL
- **None confirmed.** No committed secret, no state file, no force-push or destructive op found or performed. (The 29 raw-tree gitleaks hits are untracked scratch, not committed — verified via the tracked mirror.)

### HIGH
- **H-1 — Current branch is a single-copy in-flight workstream.** `docs/cc81-offline-fsck-all-three-vmids`: 34 unmerged commits, upstream deleted, ~58 dirty/untracked files (compliance evidence, `docs/servers/pve-prod-hv03.md`, `changes/CHG-*`, `scripts/pbs01-remediation/*`, new gate tests). This matches the fleet's recurring single-copy-loss pattern (cf. the lost PBS archive key). Nothing here is on GitHub.
- **H-2 — Signature integrity on `main` is not demonstrable.** 5 commits on main are unsigned (`N`) and 46 unverifiable locally (`E`). `protect-main` declares `required_signatures`, so those `N` commits could only have landed via **sole-owner admin bypass** — the ruleset's central control is effectively not enforced for the owner. Local `E` is a keyring gap (operator pubkey absent), but the `N` set is a real governance deviation.

### MEDIUM
- **M-1 — 16 open PRs, none merge-ready / CI-green.** All BLOCKED; 2 CONFLICTING (#149, #141). Old Dependabot bumps on the **frozen AWS tree** (ADR-009) and stale action bumps should be closed or superseded rather than left to accumulate.
- **M-2 — Branch sprawl.** 30 local branches across merged / squash-merged / diverging / orphan / worktree classes with no reconciliation; ~15 locals point at deleted upstreams.
- **M-3 — `remediation/hv01-offsite-backup-20261023`** is 12 commits ahead of main with its remote gone — potential orphaned/lost work needing triage.

### LOW
- **L-1 — Local CI-parity gap**: `yamllint`, `opa`, `trufflehog` absent, so several CI jobs cannot be reproduced on the workstation (the repo's own Makefile comments already acknowledge CI is the enforcement point).
- **L-2 — Ephemeral worktrees under `/tmp`** (`wt-rmscaffold`, `wt-docs`, `wt-land`) hold branch checkouts; a reboot loses them if commits were not pushed.
- **L-3 — 12 grandfathered CHANGELOG ticket placeholders** are tracked debt (may only shrink) — monitored by the gate, not blocking.
- **L-4 — Conventional-commit hygiene**: message quality is strong overall, but mixed `docs+ops(...)` compound subjects and admin-squash narrative in CHANGELOG (rather than commit body) reduce per-commit atomicity on main.

### INFO
- Test/build commands **detected from repo** (no pyproject/requirements/pytest); the "Python stack" in the brief is inapplicable.
- Terraform `aws 5.100 → 6.75` and `tls 4.4.1 → 4.4.2` are the pending dependency CVE/upgrade surface; checkov/trivy are the CVE/vuln scanners (no `pip-audit` — no Python app deps).

---

## 5. Actions taken (all read-only / non-destructive)
| # | Action | Reference |
|---|---|---|
| 1 | `git fetch --prune origin` (synced remote state; pruned 3 dead refs, added 3 new dependabot refs) | — |
| 2 | Created rollback tag `pre-audit-20261212-205916` @ `0a5093f` | Phase 1 (pre-authorized) |
| 3 | Backed up `.git/config` → `.staging/git-config.backup-20261212-205916` | Phase 1 (pre-authorized) |
| 4 | Ran committed gates + gitleaks on a CI-equivalent tracked mirror | §3 |

**NOT performed (require approval)**: any merge, push, branch deletion, force-op, `reset`, `stash` of the dirty tree, or `filter-branch`.

---

## 6. Professional judgment

**What I'd do differently / priorities:**

1. **Secure the in-flight branch first (H-1).** Before touching anything else, decide the fate of the 34 unmerged commits + dirty tree: either commit coherent units and re-push the branch (restore the deleted upstream), or explicitly abandon. This is the highest-value, lowest-risk action and directly counters the fleet's documented single-copy-loss failure class.
2. **Make signatures real, not decorative (H-2).** Install the operator GitHub GPG pubkey into the local keyring so `git log --show-signature` can verify the `E` set; then treat the 5 `N` commits as a governance exception to record. Consider a second reviewer account so `required_signatures` + review gates are satisfiable without admin bypass — otherwise the SOC 2 CC-lineage control has no teeth for the owner.
3. **PR hygiene sweep (M-1).** For frozen-tree Dependabot PRs on `terraform/**`, either disable the dependabot ecosystem for the frozen scope (ADR-009 already de-scopes applies) or close them; resolve or close the two CONFLICTING PRs; add a comment to each BLOCKED PR explaining the admin-squash path.
4. **Branch reconciliation (M-2).** Run `git for-each-ref` with ahead/behind + `git cherry` to auto-classify merged vs squash-merged vs orphan; delete only proven-merged locals. Prefer doing this in a dedicated worktree, not the dirty one.
5. **Architecture / process**: The repo's gate design is genuinely strong (self-test-first, reach-proof guards, "unmeasured ≠ pass" discipline). The weak spot is not code quality but **git lifecycle management** — branch/PR backlog and provenance. Recommend a scheduled (e.g. monthly) branch-PR reconciliation as a scripted gate (`scripts/audit/`) so this backlog cannot silently rebuild.

**Technical-debt hotspots**: `.staging/` (bulk untracked, evidence-cited — never bulk-move); frozen `terraform/**` AWS tree with live dependabot; `/tmp` worktrees; the 59 open issues (many are HIGH/CRITICAL compliance findings: #204 jol-control public, #195 credential-store lost, #189 pbs01.enc lost, #188 CC7.2 audit gap) — these are the *real* audit surface and dwarf the git-hygiene issues.

---

## 7. Risks, assumptions, rollback

- **Assumptions**: target repo = jol-infrastructure (not jol-control); no mutations authorized yet; CI (not local) is authoritative for yamllint/opa/trufflehog-dependent checks.
- **Residual risk if Phase 5 runs unreviewed**: deleting a squash-merged branch that is the *sole signed copy* (see fleet lesson) would lose operator provenance; `git cherry` verification is mandatory before any delete.
- **Rollback**: nothing destructive was done. To undo Phase 1 artifacts: `git tag -d pre-audit-20261212-205916` and remove the config backup. To restore any state, `git reset --hard pre-audit-20261212-205916` is available (only on explicit request).

---

## 8. Inputs I need you to confirm before Phase 5 (mutations)
1. **Target repo** — jol-infrastructure (as measured), or did you actually mean jol-control?
2. **Default branch** — `main` ✅ (confirmed).
3. **CI provider** — GitHub Actions ✅ (confirmed).
4. **Test/build commands** — `make lint` / `make test-gates` / per-job CI ✅ (detected; no Python app tests).
5. **Merge strategy** — repo reality is **admin squash-merge** or **admin fast-forward push** (branch protection blocks self-merge). Confirm which you want for any merges.
6. **Approval for Phase 5** — Y/N, and if Y, **which** items: (a) commit+re-push the in-flight branch, (b) delete proven-merged local branches, (c) close stale/frozen Dependabot PRs, (d) install operator GPG key, (e) open an `audit/fixes-20261212` branch for any code fix.
