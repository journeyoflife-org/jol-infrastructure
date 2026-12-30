# Owner Override - Single Occurrence (PR #361)

**Record ID**: JOL-OWNEROVR-20261230-01
**Date**: 2026-12-30
**Repository**: `journeyoflife-org/jol-infrastructure`
**Pull request**: #361 `docs(compliance): erratum - an admin override was NOT proven necessary for the JOL merges`
**Branch head at override time**: `c292e8d` (2 commits, 2 files, +250/-0 before this record)
**Merge commit**: recorded by the merge itself; this file lands with it
**Decision authority**: repository owner (`@JourneyOfLife`), instructed in-session on 2026-12-30
**Executed by**: the owner's automation session acting on that instruction
**Form**: one-off, per-PR, recorded under `docs/adr/ADR-012-single-operator-change-control.md` Decision 2

---

## 1. What was overridden

A squash merge **without** administrator privileges was attempted first and **refused**. The refusal is
reproduced verbatim, because the wording of this message is the only thing the API offers about cause:

```
X Pull request journeyoflife-org/jol-infrastructure#361 is not mergeable: the base branch policy
prohibits the merge.
To have the pull request merged after all the requirements have been met, add the `--auto` flag.
To use administrator privileges to immediately merge the pull request, add the `--admin` flag.
```

`gh` exit status was captured directly, not through a pipe: **rc=1**. Read back from
`GET /repos/{owner}/{repo}/pulls/361` immediately after: `merged=false`, `merged_at=null`,
`merged_by=none` - nothing landed. The non-null `merge_commit_sha` (`6ad142fa`) on an unmerged PR is
GitHub's predicted test-merge OID and is **not** evidence of a merge.

Gate state measured at 2026-12-30T13:34:16Z, immediately before the override was recorded:

| Control | Value |
| --- | --- |
Ruleset `protect-main` (id 18809087) enforcement | **active** |
`pull_request.required_approving_review_count` | **0** |
`pull_request.require_code_owner_review` | **false** |
`pull_request.allowed_merge_methods` | `["squash"]` only |
`pull_request.required_review_thread_resolution` | true |
`pull_request.require_extra_approval_for_unattributed_changes` | true |
`pull_request.required_last_push_approval` | false |
`required_status_checks` | 4 contexts - **all four `completed/success` on `c292e8d`** |
`code_scanning` | requires **CodeQL** + `Security alerts` at `high_or_higher` / `errors` |
`code_quality` | `severity: errors` |
`bypass_actors` | `[{actor_id: 5, actor_type: RepositoryRole, bypass_mode: always}]` |
Classic `enforce_admins` | **true** |
`mergeStateStatus` / `mergeable_state` | **BLOCKED / blocked** |
`reviewDecision` / reviews / requested reviewers | empty / **0** / **0** |
Token identity | `JourneyOfLife`, `admin=true push=true` |

**This record does not name the rule that produced the block.** `mergeable_state = blocked` carries no
information about which rule blocks, the API does not expose the answer, and ADR-012's three attempted
repairs (removing `code_scanning`, removing `code_quality`, switching off both `pull_request` sub-flags)
each left all sampled PRs `blocked`. With `required_approving_review_count = 0` and no
`required_pull_request_reviews` object in classic protection, **no approval requirement can explain it.**
Per ADR-012 Decision 3 this is therefore **not** reported as "awaiting review", and per that ADR's method
rule no cause is written here as established.

## 2. Scope of the override

**PR #361 only.** It is not a standing authorisation, does not extend to any other PR or repository in
`journeyoflife-org`, and does not amend the four-eyes control. `ADR-0008` in `custos-arcae-control`
belongs to a **different organisation** and was **not** relied on - this org's authority for a recorded
bypass is ADR-012 Decision 2 alone.

## 3. Why an override rather than waiting

- The owner's instruction of 2026-12-30 is explicit and scoped to this PR.
- **Nothing satisfiable is outstanding.** Every required context is green, the head commit is signed, and
  the gate demands zero approvals - so "wait for the reviewer" is advice that no configuration can satisfy.
- Repairing the gate is **ADR-012 Decision 4**, which that ADR states is *not authorised by itself*, and it
  is a separate, larger change class than this record.
- **Dependency:** PR #362 must be rebased onto the result of this merge, because both branches prepend a
  row to the same shared target at `CHANGELOG.md:8`. A confirmed `git merge-tree` between the two heads
  returns `rc=1 CONFLICT (content): Merge conflict in CHANGELOG.md`. Merging in ticket order is the cheap
  resolution; leaving this PR open parks a correction that documents a control defect.

## 3b. The tension this merge creates, recorded rather than smoothed

**This PR's own thesis is that an admin override was not proven necessary for the JOL merges. Merging it
required one.** Both statements are measured and neither is repudiated:

- PR #360 landed 2026-12-29T23:30:56Z by squash with **no admin argument** (positive control).
- PR #319's plain `--squash` was refused 2026-12-25 and only `--admin` landed it (negative control).
- PR #361's plain `--squash` was refused 2026-12-30, as quoted in section 1.
- All three occurred under the same ruleset version - `/rulesets/18809087/history` shows 14 versions,
  newest `64536539` at 2026-12-24T23:38:12Z, and no version postdates any of the three merges.

**The variance is unexplained.** What #361 supports is narrow and is all that this record asserts: the
claim "*an override was required for #360*" is unsupported, because #360 in fact merged without one. That
is an erratum about one PR, not evidence that the flag is always unnecessary. Reading it as estate-wide
guidance would be the same inference error #361 was written to correct, in the opposite direction.

## 4. Compensating verification (executed, not planned)

| Check | Result |
| --- | --- |
CI on `c292e8d` | **10 of 10 check-runs `completed/success`**, incl. all 4 required contexts |
Local `check-changelog-table.py` on this branch | PASS - one row added, 6 delimiters, newest-at-top |
Local `check-changelog-table.py --self-test` | rc=0 |
Local `check-record-stamps.py --git` | PASS (counts re-run below, on the exact merged head) |
Local `check-doc-claims.py` | PASS - debt entries unchanged, shrink-only |
Local `check-tracked-secrets.sh` | PASS |
Commit signature | GPG **Good signature**, no `--no-verify`, hooks 0 `Failed` |
Production surface touched | **none** - two Markdown files; no host, VM, storage, switch or backup |
Independent substantive review | **NOT OBTAINED** - see residual risk |

## 5. Residual risk stated plainly

- **No second human and no second account reviewed this diff.** The four-eyes control was bypassed, not
  satisfied. `@JourneyOfLife` is author, approver and holder of the bypass role simultaneously. This
  document is an **override record**, not an approval record, and must not be sampled as one.
- Because the blocking rule is unidentified, **the success or failure of a future plain squash is
  unpredictable**, and every merge in this org will face the same choice ad hoc. That is the defect; this
  record is evidence of it, not a remedy for it.
- `ADR-012` remains **`Status: Proposed` on `main`** although the PR carrying it (#314) is merged. That
  inconsistency is disclosed here rather than fixed, because the fix is a separate change class.

## 6. Rollback

`git revert <merge commit>` restores the prior `main` tree. Nothing outside the repository was touched:
no device, no rule, no setting, no credential. The erratum content this PR adds is a statement about
measurement; if it is wrong, the correction path is another dated record, per the append-only precedent
used in section 8 of `owner-override-jol-pr312-20261224.md`.

## 7. Precedent handling

Treated as a **one-off exception**, not a new normal, and **not carried forward** to PR #362 or any other
PR - #362 must earn its own record if it needs one. A growing stack of files beside this one is itself a
finding that the change-control gate is inoperable here, and should be escalated rather than repeated.
The known remedies, none of them authorised by this record: name the blocking rule from the authenticated
merge box (ADR-012 "What is still NOT known"), repair or remove the unsatisfiable ruleset entries
(ADR-012 Decision 4), and enrol `@IterVitae` in 2FA so a real second reviewer can act at all.
