# Remote Ref Register — measured reachability census for `jol-infrastructure`

**Record ID**: JOL-REFREGISTER-20261225-01
**Date**: 2026-12-25
**Method**: measured live (see §4), not carried over from notes

## 1. Why this file exists

`journeyoflife-org/jol-infrastructure` carries **31 remote refs** (including `main`), several of which
look like abandoned clutter. Two properties of this repository make the obvious pruning test wrong:

1. **`allowed_merge_methods = ["squash"]`** — a merged branch's tip is *not* an ancestor of `main`, so
   `merge-base --is-ancestor` reports "not merged" for every legitimately merged head.
2. **`delete_branch_on_merge = true`** — merged heads usually vanish server-side, so any ref that *does*
   survive is either open, closed-unmerged, or deliberately kept.

The question that actually matters before deleting a ref is therefore: **does any other ref still
contain this commit?** This register answers that per ref, so pruning becomes an evidence-based decision.

> **Correction recorded.** An earlier session note described `backup/f14-f21-batch-20261101` as
> *load-bearing* — the sole remote home of the F-14…F-21 close-out files. **That was wrong.** It came
> from comparing whole-file hashes and reporting the result as if it were content-level uniqueness.
> Measured here: its tip is reachable from three other refs, and the two `CHANGELOG.md` rows it appeared
> to hold alone are also present on `fix/home-migration-orchestration`. The branch is **redundant**.

## 2. Classification

| Category | Count | Meaning | Prune? |
| --- | --- | --- | --- |
| **Sole anchor** | 28 | no other ref contains its tip | 🔴 **NO** — the ref is the only remote home of those commits |
| **Redundant** | 2 | another non-main ref already contains the tip | 🟠 safe once that other ref is itself accounted for |
| **Already in `main`** | 0 | tip is an ancestor of `main` | ✅ safe — nothing is lost |

### 2.1 Sole anchors — must not be pruned without a replacement ref

| Branch | Tip | Pull request |
| --- | --- | --- |
| `chore/f3-sanitise-config-archive` | `70242f9ba357` | merged #132 |
| `chore/pre-commit-autoupdate` | `53cacbb87da2` | **none** |
| `chore/relax-acceptance` | `195b11ad865d` | closed-unmerged #148 |
| `chore/remove-vendored-scaffold` | `074d4e60cf60` | merged #217 |
| `compliance/dual-account-governance` | `a63c29c4b641` | merged #46 |
| `dependabot/github_actions/actions/setup-python-7.1.0` | `3db48d573465` | open #251 |
| `dependabot/github_actions/actions/upload-artifact-7.0.2` | `76c48f4e6ed7` | open #252 |
| `dependabot/github_actions/aws-actions/configure-aws-credentials-6.3.2` | `3671de9b4895` | open #249 |
| `dependabot/github_actions/marocchino/sticky-pull-request-comment-4.0.0` | `1a5580a3eb46` | open #248 |
| `dependabot/github_actions/trufflesecurity/trufflehog-a8c32a789beff846704ed9d72a1ae66a17bcac5f` | `ab76dfbf2513` | open #250 |
| `docs/adr-012-single-operator-change-control` | `11cf4576cbd7` | open #314 |
| `docs/db-pilot-tenant-isolation-delta` | `73ad5b7a3465` | **none** |
| `docs/dual-account-four-eyes` | `7cdcb943975c` | merged #60 |
| `docs/erratum-owner-override-admin-bypass` | `09ccd9e90a56` | open #316 |
| `docs/hv02-nic-mac-and-vlan41` | `b2860fba26c4` | open #293 |
| `docs/hv03-commissioning-182-183` | `d38185f48c47` | merged #186 |
| `docs/mikrotik-ssh-runbook` | `bcbf68b38ebd` | merged #165 |
| `docs/s0-remediation-review` | `658f1da347c7` | closed-unmerged #59 |
| `feat/governance-tier1-agent-rules` | `48ee17687d3f` | **none** |
| `fix/cc81-drift-deploy-and-apt-records` | `b881590ebf09` | **none** |
| `fix/home-migration-orchestration` | `d3c98ea8fa82` | **none** |
| `fix/pbs01-derive-fresh-groups` | `a786aae3a825` | open #313 |
| `fix/protect-main-drop-unsatisfiable-codeql` | `17507d675444` | open #315 |
| `jol-compliance` | `0070a3be16a0` | **none** |
| `land-143` | `32174d8d1de8` | **none** |
| `remediation/hv01-offsite-backup-20261023` | `caa4988a7993` | merged #117 |
| `security/gate7-sops-recipients-church` | `30ea37cfe53e` | merged #43 |
| `wip/audit-snapshot-20261212` | `4c529c21b64e` | **none** |

### 2.2 Redundant — prunable with the stated caveat

| Branch | Tip | Pull request | also reachable from |
| --- | --- | --- | --- |
| `backup/f14-f21-batch-20261101` | `032f033fec43` | **none** | `docs/cc81-offline-fsck-all-three-vmids`, `fix/cc81-drift-deploy-and-apt-records`, `fix/home-migration-orchestration` … |
| `docs/cc81-offline-fsck-all-three-vmids` | `0a5093f38572` | merged #172 | `wip/audit-snapshot-20261212` |

## 3. Refs whose commits were never carried by a pull request

**9** refs have no PR at all against their head branch. These read as clutter and are the most likely
to be deleted by mistake — and every one of them is a **sole anchor**, so deletion orphans real commits:

- `backup/f14-f21-batch-20261101` (`032f033fec43`)
- `chore/pre-commit-autoupdate` (`53cacbb87da2`)
- `docs/db-pilot-tenant-isolation-delta` (`73ad5b7a3465`)
- `feat/governance-tier1-agent-rules` (`48ee17687d3f`)
- `fix/cc81-drift-deploy-and-apt-records` (`b881590ebf09`)
- `fix/home-migration-orchestration` (`d3c98ea8fa82`)
- `jol-compliance` (`0070a3be16a0`)
- `land-143` (`32174d8d1de8`)
- `wip/audit-snapshot-20261212` (`4c529c21b64e`)

`backup/f14-f21-batch-20261101` is the lone exception: it carries no PR either, but is redundant, so it
is the **one** no-PR ref that can be removed without losing a commit — which is precisely the kind of
distinction this table exists to make, and the opposite of the assumption recorded in §1.

## 4. Reproducing this census

```bash
# RUNS ON the operator workstation
J=/opt/projects/journeyoflife/repos/jol-infrastructure
git -C "$J" fetch origin --prune
for b in $(git -C "$J" ls-remote --heads origin | awk '{print $2}' | sed 's|refs/heads/||')
do
  [ "$b" = main ] && continue
  sha=$(git -C "$J" ls-remote --heads origin "$b" | cut -f1)
  if git -C "$J" merge-base --is-ancestor "$sha" origin/main 2>/dev/null; then
    echo "$b  IN-MAIN"; continue
  fi
  other=""
  for x in $(git -C "$J" ls-remote --heads origin | awk '{print $2}' | sed 's|refs/heads/||')
  do
    [ "$x" = "$b" ] && continue
    git -C "$J" merge-base --is-ancestor "$sha" "origin/$x" 2>/dev/null && other="$other $x"
  done
  [ -n "$other" ] && echo "$b  redundant:$other" || echo "$b  SOLE-ANCHOR"
done
```

Re-run before any pruning pass. This is a snapshot dated 2026-12-25 and refs move.

## 5. Limits of this register

- It measures **commit reachability**, not whether a branch's content is *wanted*. A redundant ref may
  still document an abandoned decision worth keeping for the audit trail.
- GitHub retains `refs/pull/N/head` for closed PRs, so a branch flagged sole anchor may still be
  recoverable platform-side through its PR even after the named ref is deleted. Verify per case.
- Squash-merged tips are deliberately *not* treated as merged here; that is the point of §1.

## 6. Not authorised by this document

Classifying a ref as redundant is **not** an instruction to delete it. Nothing in this change creates,
moves, or deletes any ref; it records measurements so that a later pruning decision is made on evidence.
