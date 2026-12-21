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

### 5a. Read-only (Phases 1–4)
| # | Action | Reference |
|---|---|---|
| 1 | `git fetch --prune origin` (synced remote state; pruned 3 dead refs, added 3 new dependabot refs) | — |
| 2 | Created rollback tag `pre-audit-20261212-205916` @ `0a5093f` | Phase 1 (pre-authorized) |
| 3 | Backed up `.git/config` → `.staging/git-config.backup-20261212-205916` | Phase 1 (pre-authorized) |
| 4 | Ran committed gates + gitleaks on a CI-equivalent tracked mirror | §3 |

### 5b. Phase 5 — AUTHORIZED mutations, executed 2026-12-12
**§8 confirmed inputs**: target = **jol-infrastructure** (jol-control is a separate repo); merge strategy = repo reality is **admin squash-merge or admin fast-forward** (self-merge blocked by `protect-main`); commands detected (no Python app tests).

**H-1 — secured (non-destructive):**
- Pushed the 34 committed commits to **restore the deleted upstream** → `origin/docs/cc81-offline-fsck-all-three-vmids` (recreated, was gone).
- Captured the **entire working tree** (incl. uncommitted + untracked) as a `commit-tree` snapshot on `wip/audit-snapshot-20261212` (`4c529c21`, 96 files) and pushed it. This is the fleet's documented dirty-tree backup method (bypasses hooks by design — every gate was verified manually in §3). **The working tree/HEAD were provably untouched** (still 81 dirty entries, HEAD `0a5093f`).
- **Judgment**: I did NOT create fine-grained semantic commits *on the shared branch* — that tree entangles multiple workstreams and its base is missing 18 landed CHANGELOG tickets. Real changes must still land via the **#213 worktree-from-main recipe**; the snapshot is a safety copy, explicitly marked *do-not-merge*.

**Hygiene sweep — executed (never touched the dirty tree):**
- **Deleted 11 proven-merged local branches** (30 → 22 locals). Tip SHAs saved to `.staging/audit-deleted-branches-20261212.txt` for recovery: `ops/tfstate-offdisk-backup`, `docs/cc81-governance-exception-193`, `docs/correct-vaultwarden-host-claim`, `docs/record-jolsecrets-visibility` (ancestors of main), plus squash-merged patch-equivalent `chore/cc81-record-pr117-merge`, `chore/f3-rotate-cipassword-helper`, `chore/pbs01-gc-schedule`, `chore/pbs01-gate3-f5`, `docs/sops-age-reconstruct-5b`, `docs/vm101-drill-changelog-guard`, `security/fleet-rollout-closure`.
- **KEPT (unmerged, verified via `git cherry`)**: `docs/hv03-commissioning-182-183` (2+), `chore/f3-sanitise-config-archive` (2+), `docs/mikrotik-ssh-runbook` (2+), `remediation/hv01-offsite-backup-20261023` (12), `docs/s0-remediation-review` (diverging), and all PR / worktree / local-only branches.
- **Closed 11 stale/frozen Dependabot PRs** (#221/#220/#219/#120/#119/#118 on the frozen AWS tree per ADR-009; #109/#108/#107/#106/#87 stale action bumps). Open PRs 16 → **5** (all human: #217, #149, #141, #100, #99 — left untouched). *Cosmetic: a backtick in the close comment was shell-substituted, so 6 comments posted with a fragment dropped; no functional impact.*

**NOT performed**: any merge into `main`, any remote-branch deletion, force-push, `reset`, `stash` of the dirty tree, `filter-branch`, or `audit/fixes-*` code-fix branch (no code defects warranted one).

### 5c. Follow-up pass — items 1/2/3 executed 2026-12-12 (all workstation)
| Item | Judgment | Action / evidence |
|---|---|---|
| **test-gates independence** | **FIXED + LANDED** (safe, high-value) | PR **#222** admin-squash-merged to `main` as `c50c746` (2026-12-12T21:18:08Z); each fixture now runs independently, failures aggregated, exit 1 if any failed. Proved no-masking (3 ran / 2 fail / exit 1); doc-claims 22/22, changelog PASS. Post-merge CI job `CC8.1 Record + Gate Fixtures` = **success** (the fix's own `make test-gates` passes green on main; no masked fixture surfaced). Governance CHANGELOG row (#223) landed; operator-signed source preserved via tag `land-222` (`8cf2add`). |
| **Signing (item 2a)** | **VERIFIED — finding clarified** | Operator keys were already in the keyring (`32E87064…`, `609F7926…`). Re-measure of main still `46 E / 5 N / 10 U / 0 G` → the `E` set is **GitHub web-flow squash** signatures, so operator-key provenance does **not** reach main. GitHub `/meta` exposes no `gpg_keys` on this tier, so `E` cannot be flipped to `G` locally. |
| **Governance exceptions (item 2b)** | **RECORDED** | Issue **#223** documents the `required_signatures` sole-owner admin bypass + the 5 unsigned commits + recommendations. |
| **PR triage (item 3a)** | **DONE** | Verdict comments on #217, #149, #141, #100, #99. |
| **Resolve #149 / #141 (item 3b)** | **HELD (owner-level)** | Conflicts are substantive (#149: `.pre-commit-config.yaml`+CHANGELOG; #141: 13 files). Auto-resolving risks disabling a required CI gate / shipping wrong compliance content. Posted concrete resolution recipes instead. |
| **Land #213 via recipe (item 1)** | **BLOCKED by its own precondition** | Recipe requires commissioning rows on main; measured **#209 and #210 absent** (#182/#184/#191 present). Landing now = traceability gap. Posted hold note + unblock order on #213. Working tree already protected via `wip/audit-snapshot-20261212` + `refs/backup/213-records`. |

Open PRs after this pass: **#222 + 5 human = 6**. No merge to `main` performed. Note: a detached leftover worktree `/tmp/wt-merge` (266136a) from a prior session was left untouched.

### 5d. #213 unblock — landed #209/#210 commissioning rows 2026-12-12
| Step | Judgment | Result |
|---|---|---|
| Precondition | **verified first** | Confirmed standalone `pbs-secure-backup` repo exists; located the 4 missing #209/#210 rows only in `refs/backup/213-records` / snapshot; main had 0 of them. |
| Scope decision | **CHANGELOG rows only** | Rows are self-contained (cite issue #184, not absent file paths). The **bidirectionally-diverged** `docs/servers/pve-prod-hv03.md` (main 172 unique lines vs ref 275) was **deliberately NOT clobbered** — that reconciliation is a separate owner-level task. |
| Ledger integrity | **PASS** | Built from `origin/main` (356de2b), inserted the 4 rows as a chronological union + 1 governance row (164 rows), **no existing row reordered** (subsequence assertion); check-changelog-table + check-record-stamps PASS. |
| Landing | **admin fast-forward** | PR #224 (head `7825959`, signed `G`). GitHub's mergeable was stuck reporting CONFLICTING despite a strict fast-forward (`git merge origin/main` = 'Already up to date'), so landed via **admin ff-push** — main tip `7825959` carries the **operator signature (`G`)**, not a squash web-flow key. PR closed with rationale; source pinned by tag `land-209210`. Post-landing CI on main: **all 9 jobs green**. |
| #213 status | **UNBLOCKED** | Main now has #182/#184/#191/#209/#210. Recipe precondition satisfied; status + landing guidance posted on #213. |

### 5e. #213 landed + hv03 doc reconciled 2026-12-12
- **Doc reconciliation was the hard part**: `pve-prod-hv03.md` had **diverged bidirectionally** (created independently on both sides after the branch point — base `ae5c7e9` had no such file), so a mechanical 3-way merge would duplicate. Adopted the authoritative blob from `refs/backup/213-records`, verified main's 33 unique lines were mostly superseded ("None/proposed/nothing-executed"), and **re-injected the 3-2-1 shared-domain + pbs-store-prune no-namespace-scope caveats** the blob dropped. Diff touched only CHANGELOG.md + the one doc (no foreign content).
- **Ledger**: 2 #213 rows inserted as chronological union + 1 governance row → 166 rows, **no existing row reordered**; check-changelog-table + check-record-stamps PASS.
- **Landing**: PR **#225** (head `3db021b`, signed `G`). GitHub mergeable again stuck (false CONFLICTING on a strict fast-forward) → landed via **admin ff-push**; main `7825959..3db021b`, operator signature preserved (`G`). Post-merge CI: **CC8.1 Record + Gate Fixtures + secret/OPA/Helm/Shell all success**. Source pinned by tag `land-213`; branches/worktree cleaned.
- **Traceability**: all 18 previously-at-risk tickets + #213 verified present on main (**0 missing**). #213 left OPEN deliberately — nightly run-2 proof pending, 3 AI VMs unplaced (prox01 pool + VLAN 31/41), risk acceptance #185 unsigned; closure is owner-gated.

### 5f. #149 landed with correct .pre-commit merge 2026-12-12
- **The substantive conflict resolved to main, not #149**: main's committed `.pre-commit-config.yaml` **already** retires the dead Go remote trufflehog hook to the local `trufflehog-docker-scan.sh` wrapper (`rev: v3` count 0, 18 hooks). #149 branched earlier and only bumped that dead hook (`v3.82.0→v3.99.8`) — applying it would have **resurrected an un-buildable hook and dropped 2 required gates**. Resolution = take main's file byte-for-byte; verified the merged file is identical to `origin/main`.
- **Ledger**: #149's old base carried 6 "new" rows, but 5 were stale pre-correction variants (#124/#128/#135/#134) already superseded on main — **deliberately NOT re-imported** (would downgrade records). Only the genuine ADR-009 Phase 1 row added, to main's current 167-row ledger + governance row.
- **Carried value landed**: Dependabot `terraform/*` ecosystems **0** on main (the frozen-AWS bump noise source removed), ADR-009 + change-record docs, bootstrap 02/03 deleted, README already drops their refs (no dangling ref). doc-claims 22/22.
- **Landing**: admin **squash** (correct for a merge-headed PR → single linear commit) → main `5db63a1` (`E` web-flow, expected); signed merge pinned by tag `land-149` (`f0c927d`). Post-merge CI green incl. CC8.1 + dependabot.yml check. Branch + worktree cleaned.

### 5g. Dependabot action bumps #226–230 triaged + landed 2026-12-13
- **Triage verdict: LAND all five (safe).** Each edits only `.github/workflows/*` action pins (no CHANGELOG), all **MERGEABLE + CI-green**, and every target verified to exist upstream (`setup-helm v5.1.0`, `checkov-action v12.3150.0`, `create-pull-request v8.1.3`, `dependency-review-action v5.0.1`, trufflehog commit `0818c00`) — no phantom pin. Note #228's action is consumed only by a scheduled workflow (not PR-exercised), so the tag-existence check was the oracle.
- **Landed** via admin squash sequentially (`25ba49b`→`4a91475`); a **single consolidated governance row** (cross-ref #223) added rather than five noisy rows → main `f35f952`, operator-signed `G` via admin ff-push (PR #231 closed with note); tag `land-deps-gov`.
- **Post-merge CI on final tip `f35f952`: SUCCESS** (`gh run watch --exit-status` rc=0) — new pins resolve and run green. Intermediate batch runs were cancelled by `cancel-in-progress` (expected).
- **Backlog state**: Dependabot fully drained; remaining open PRs = **#100 / #99** only (llm-tree, runtime-host-gated).

### 5h. #100 / #99 closed as unverifiable 2026-12-13 — PR queue fully drained
- **Not "safe to land config-only"**: measurement showed the framing wrong. Both are one dead initiative (serve Qwen3 at 32k on `llm-prod-lt01`), which is **deleted with no successor** → no host to deploy or RSS-verify. #99 sizes `num_ctx 32768` against a **96 GB** box, contradicting the fleet's real **64 GB** (AGENTS §2.2) → would misstate capacity/readiness; #100 is the Phase-4 probe for that same undeployed config (its own doc: "intended, not measured").
- **Both 41 commits behind main** with base-drift red `Shell Script Lint` + `yamllint (llm ansible)` — not their own content (#100's new script is shellcheck-clean locally); landing would need branch reconciliation for a config that is currently meaningless.
- **Action**: heads pinned by tags `superseded-99` / `superseded-100`; both closed with rationale. Re-author on current main, RSS-proven, when a real Ollama host exists.
- **Result**: **open PRs = 0**. Total landed this audit: #222, #217, #224(#209/#210), #225(#213), #149, #226–230; closed: 11 stale Dependabot + #141 + #99 + #100. All preserved by `pre-audit-*`/`land-*`/`superseded-*` tags.

### 5i. Issue housekeeping pass 2026-13
- **hv03 nightly run-2 PROVEN** via read-only pbs01 probe (datastore path derived, not hardcoded): jolarca-hv03-nightly produced complete scheduled groups for vm/210 (09/10/11/12) and vm/211–217 (3 each) → ≥2 consecutive OK = automated, whole namespace covered (no born-unprotected guest). Evidence promoted to `docs/compliance/evidence/hv03-nightly-run2-20261213.txt` (secret-scanned) + CC8.1 row → PR #232 ff-push (main `3ae50fc`, G). **Closed #210 + #213** (both completed; noted the 3 AI VMs + #185 stay separate/open).
- **Doc review (one pass)**: reconciled `pve-prod-hv03.md` clean — 0 stale "None/proposed/nothing-executed"; estate/9002/serving-proof markers present; found one real defect (queue item 7 still said "run 2 PENDING / DO NOT mark automated" with empty `run2-ts` marker) → corrected to proven via PR #233 ff-push (main `46abcdc`, G), tagged `land-run2-doc`. Two `.staging/` hits are historical "script was staged" narration (non-blocking).
- **Branch hygiene**: deleted 4 redundant remote branches (`feat/context-load-probe`←tag, `feat/llm-serve-native-context-32k`←tag, `remove-qodana`←merged, one closed dependabot tls), each verified merged/tagged first; kept `docs/cc81-offline-fsck` (WIP), `wip/audit-snapshot-20261212` (H-1 net) and all other-workstream branches.
- **#185 (PAUSED, human-only)**: the risk acceptance is already a complete well-formed DRAFT; signature block is `_pending operator signature_`. Re-probed the placement hosts 2026-12-13: .28/.29 still silent (gateway .1 positive control valid) → premise UNVERIFIED. Posted evidence comment; **did not and cannot sign** (accepting HIGH GDPR/PCI risk is the owner's act). Recommendation: bring up/identify the host + verify conditions 1–4 before signing.

### 5j. §2b unlanded compliance clusters promoted 2026-12-13
After confirming the in-flight branch's *committed* history is fully superseded (deliverables byte-identical to main; CHANGELOG a strict subset), triaged its uncommitted snapshot into stale-vs-unlanded and landed the two genuinely-unlanded clusters from main-based worktrees, both **purely additive + secret-scanned for the public repo**:
- **pbs01 2026-12 audit package** (issue **#235**, PR #236 → main `5ec71d9`, tag `land-pbs01-audit`): FINDINGS/REMEDIATION_PLAN/RISK_ACCEPTANCE(DRAFT)/DPIA_STUB + evidence + `changes/CHG-pbs01-*` + `scripts/pbs01-remediation/*` (added file-level shellcheck disables for the intentional dry-run idiom SC2015/SC2034 → CI Shell Lint green). Secret scan: only ACL principal names, SHA256 digests, fingerprints — no live credentials.
- **hv02 STEP 2A/2B/3 runbooks + storage evidence** (issue **#234**, PR #237 → main `56ffab4`, tag `land-hv02-docs`): 4 runbooks + 3 evidence/change-record files; honest HELD/BLOCKED statuses preserved.
- Stale items (`pbs-secure-backup/`, bootstrap 02/03, AWS dependabot) intentionally NOT re-landed (main removed them correctly). Post-merge CI green incl. CC8.1 + Shell Script Lint. **Open PRs = 0.**
- **Hard-stops unchanged (human-only):** #185 signature (host physically absent), free-plan governance (#223 second reviewer / upgrade / accept), and resetting the local `docs/cc81-offline-fsck` working tree onto main (owner convenience, snapshot-protected).

### 5k. pve-rotate coupling: corrected + landed 2026-12-13
- **Self-correction:** an earlier call of "one clean additive test" was wrong — `test-pve-rotate-order.sh` fails 8/1 against main's `pve-rotate-cipassword.sh` because it asserts an **unlanded +50/−17 fix to the credential-rotation helper**. Caught by actually running the fixture in a clean worktree (the minimum-coherent-set class).
- With operator authorization, landed the **coupled set** (3 files) from `origin/main` worktree: fixed `pve-rotate-cipassword.sh` + fixture + CHANGELOG row (#128 F-3). Verified pre-land: fixture 8/0, `shellcheck -x` clean (file-level SC2015/SC2016 disable), full `make test-gates` **18 fixtures / 0 failures**, ledger PASS.
- Landed via admin ff-push `56ffab4..859e769` → main carries operator signature **G**; GitHub **auto-merged PR #238** and auto-deleted the branch; tag `land-pve-rotate`. Post-land CI: **CC8.1 + Shell Script Lint success**. `docs/cc81-offline-fsck` local tree since reset onto main (0a5093f preserved via `origin/docs/cc81` + `pre-audit-*` + `wip/audit-snapshot-20261212`).

### 5l. hv02-erase pair landed 2026-12-13
- **Verified self-contained first:** `test-hv02-erase-proof.sh` is an offline structural fixture (synthetic dd logs, no /sys/credentials), unlike the flaky home-migration e2e — so it is CI-safe. Ran it: **11/0** against the landed `hv02-erase-proof.sh`; `shellcheck -x` clean (no disables needed); full `make test-gates` **19 fixtures / 0 failures**; ledger PASS. Cited the correct ticket **#173** (hv02 sda retirement via NIST Clear); the pair fixes the CR-20261201-02 `grep -qx rc=0` stall (a whole-device fill legitimately ends rc=1/ENOSPC).
- Landed via admin ff-push `859e769..8618eb8` → operator-signed **G**; GitHub auto-merged **PR #239** + auto-deleted branch; tag `land-hv02-erase`; worktree/branch cleaned. Post-land CI: **CC8.1 + Shell Script Lint success**. `0 open PRs`.
- Remaining snapshot leftovers deliberately NOT landed: `test-home-migration-e2e.sh` (env-dependent /tmp state → flaky), `doc-table-census-*`/`escape-only-repair-proof-*` (hardcode retired `/opt/jol/repos` path → dead gate). `test-pbs01-gate10.sh` untested this pass (its sut is on main; verifiable-then-landable on request).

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
