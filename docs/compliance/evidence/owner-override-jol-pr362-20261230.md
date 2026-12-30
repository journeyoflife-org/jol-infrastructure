# Owner Override - Single Occurrence (PR #362)

**Record ID**: JOL-OWNEROVR-20261230-02
**Date**: 2026-12-30
**Repository**: `journeyoflife-org/jol-infrastructure`
**Pull request**: #362 `docs(compliance): record operator personal data in the public repo, and prove redaction is not removal`
**Head at override time**: `23e90b3` (2 commits, 2 files, +266/-0 before this record), base `6f06f609`
**Merge commit**: recorded by the merge itself; this file lands with it
**Decision authority**: repository owner (`@JourneyOfLife`), instructed in-session on 2026-12-30
**Executed by**: the owner's automation session acting on that instruction
**Form**: one-off, per-PR, under `docs/adr/ADR-012-single-operator-change-control.md` Decision 2

---

## 1. What was overridden

A squash merge without administrator privileges was attempted first and refused. Verbatim:

```
X Pull request journeyoflife-org/jol-infrastructure#362 is not mergeable: the base branch policy
prohibits the merge.
To have the pull request merged after all the requirements have been met, add the `--auto` flag.
To use administrator privileges to immediately merge the pull request, add the `--admin` flag.
```

`gh` exit status captured directly, not through a pipe: **rc=1**. REST read-back immediately after:
`merged=false`, `merged_at=null`, `merged_by=none` - nothing landed. The pin used was derived inside the
same command from `GET /pulls/362` (`.head.sha`, length 40, hex-validated), not transcribed.

Measured at 2026-12-30T20:13:05Z:

| Control | Value |
| --- | --- |
Ruleset `protect-main` (id 18809087) | enforcement **active** |
`required_approving_review_count` | **0** |
`require_code_owner_review` | false |
`allowed_merge_methods` | `["squash"]` only |
`required_status_checks` | 4 contexts, all **success** on `23e90b3` |
CI overall | **10 of 10 check-runs success** |
Classic protection | `enforce_admins = true`, **no** `required_pull_request_reviews` object |
`mergeStateStatus` / `mergeable_state` | **BLOCKED / blocked** |
reviews / requested reviewers / `reviewDecision` | **0** / 0 / empty |
Token identity | `JourneyOfLife` - author, approver and bypass role are the **same account** |

**The blocking rule is not named here.** With zero required approvals, no classic review object, all four
required contexts green and a signed head, no readable surface explains the block; ADR-012's three repair
experiments each left every sampled PR `blocked`. Per ADR-012 Decision 3 this is therefore **not** reported
as "awaiting review", and no cause is written as established.

## 2. Scope

**PR #362 only.** Not standing, not extended to any other PR or repository in this org, and it does not
amend the four-eyes control. Hub `ADR-0008` was **not** relied on. #361's record
(`JOL-OWNEROVR-20261230-01`) was explicitly not carried forward to this PR, and this one may not be carried
forward either.

## 3. Why an override rather than waiting - and why the argument is weaker here

- The owner's instruction of 2026-12-30 is explicit, names this PR, and includes the merge method.
- **No outstanding requirement exists to wait on.** Approvals demanded: zero. Required checks: all green.
  The block is not something a contributor can satisfy by working harder.
- **The dependency argument that justified #361's override does NOT apply to this PR.** Nothing is stacked
  on #362; #361 has already merged and the shared-row conflict is resolved. Saying otherwise would be
  padding. What remains is: an accuracy record describing a live exposure sits unlanded, and the repo's own
  ADR-012 forbids describing a control as enforced when it is not - which is a documentation defect that
  lands the moment this PR lands.
- **Judgement recorded against the merge**: this override is *authorised but not necessary in any
  operational sense*. Merging it later, or via a repaired gate, would have cost nothing. It is being landed
  on instruction, and that distinction should be visible to anyone sampling override records later.

## 4. Compensating verification (executed, not planned)

| Check | Result |
| --- | --- |
CI on `23e90b3` | **10 of 10 success**, incl. TruffleHog, Gitleaks, Tracked-Artifact Secret Guard, CC8.1 fixtures |
Rebuild fidelity | reset-and-reapply onto `6f06f609`; record blob byte-identical to superseded `0bbfeae` (`b692a7a2`); `git diff --numstat origin/main HEAD -- CHANGELOG.md` = **1 0**; exactly one branch-only row by set difference |
Personal-data containment | **0** raw mailbox or public-IPv4 values in the record, in the added CHANGELOG row, in the PR body or in either posted comment. Locators are `file:line` + detection recipes only |
Structural check | PASS - 266 lines, 6 tables, 2 fences, uniform pipe counts, no trailing whitespace, tabs or non-ASCII |
Stamp gate, post-commit | rc=0: `STAMP CHECK PASS (244 file(s) ... commit-bound for 1177 of 1177 stamped line(s)` - verdict read from **line 1**, not from the trailing exemption review list, and measured **after** committing this file rather than on the dirty tree |
Other gates on this head | `check-changelog-table.py` rc=0 (**265** data rows, **0** new ticket-placeholder violations, 12 grandfathered); `--self-test` rc=0 with **15** `ok`; `check-doc-claims.py` rc=0; `check-tracked-secrets.sh` rc=0; structural check rc=0 |
Final head | Deliberately **not** quoted in this file: a commit hash covers this file's own bytes, so any SHA written here would be false by construction. The merged head is pinned by `--match-head-commit`, named in the bypass comment, and provable from the merge commit |
Merge-gate variance controls | positive control: #360 merged plain under the same ruleset version; negative: #319 and #361 refused plain. This PR is a **third** refusal data point, recorded in ADR-012's unresolved-variance list |
Production surface touched | **none** - Markdown only; no host, VM, storage, switch, backup, rule or setting |
Independent substantive review | **NOT OBTAINED** - see section 5 |

**Deliberate non-claim:** the scanners above are green because the record *withholds* the values it
describes, and the record's own section 5 measures that these same scanners report **0 findings over 363
commits with every locator present in the repository**. A green Gitleaks/TruffleHog run is therefore **not**
evidence about the exposure this record documents. The two must not be conflated by a later reader.

## 5. Residual risk stated plainly

- **No second human and no second account reviewed this diff.** The four-eyes control was bypassed, not
  satisfied, and this document is an **override record**, not an approval record.
- **This is the third override record in the repository and the second on the same day** (2026-12-24 for
  #312; 2026-12-30 for #361 at 13:38:03Z; this one on 2026-12-30). Both earlier records state that a
  accumulating pattern of such files is *itself a finding* that the change-control gate is inoperable. That
  trigger has now fired, and naming it here is not a remedy: **the finding is open, and repairing the gate
  is ADR-012 Decision 4, which that ADR does not authorise.**
- Landing this record does **not** remediate what it describes. The personal data stays on `main` after this
  merge; the determination between options A / B / C in its section 7 is still owed by the owner.
- ADR-012 still reads **`Status: Proposed`** on `main` although the PR carrying it (#314) is merged, so the
  authority this record cites is itself in an inconsistent acceptance state. Disclosed, not fixed here.

## 6. Rollback

`git revert <merge commit>` restores the prior tree. Nothing outside the repository was touched. If the
record's findings are later contradicted, the correction path is a dated appended erratum in the precedent
form used by `owner-override-jol-pr312-20261224.md` section 8, not a silent rewrite - which is the same
integrity control this record's section 4 measures as **unenforced** by tooling and therefore dependent on
exactly this convention.

## 7. Precedent handling

One-off, per-PR, not carried to any future PR. The unresolved items this record exists beside, none of them
authorised by it: name the blocking rule from the authenticated merge box; repair or deliberately remove the
unsatisfiable ruleset entries (ADR-012 Decision 4); enrol `@IterVitae` in 2FA so a genuine second reviewer
can act; and settle the ADR-0007 visibility-flip versus `protect-main` collision before flipping anything.
