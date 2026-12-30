# Owner merge-authorisation record - journeyoflife-org/jol-infrastructure PR #364

| Field | Value |
|---|---|
| Record ID | JOL-OWNEROVR-20261230-04 |
| Date | 2026-12-30 (UTC). The merge instant is 2026-12-30T22:29:10Z UTC, which is 2026-12-31T00:29:10+0200 locally - one calendar day later in Eastern European time. This repository's ledger column is headed "Timestamp (UTC)" and every prior record in this series is named by its UTC date, so the UTC instant governs the ID and file name. |
| Authority | docs/adr/ADR-012-single-operator-change-control.md, Decision 2. See the note on self-reference in section 3. |
| Applies to | PR #364 only. Not reusable for any other PR. |
| Action authorised | gh pr merge 364 --squash --admin --delete-branch, i.e. bypass of branch protection on main |
| Actor | JourneyOfLife (user id 227570927), measured repository permission: admin |
| Independent review | **NOT OBTAINED** - reviews = 0 and the ruleset demands zero approvals, so none could have been obtained |

## 1. What was measured, before any bypass was used

Attempt order was: plain squash first, administrator bypass only if that failed. It failed.

| Item | Measured value |
|---|---|
| Plain squash | **refused**, exit code **1**, captured directly from the command and not through a pipe, at 2026-12-30T22:26:13Z |
| Refusal text, verbatim | "X Pull request journeyoflife-org/jol-infrastructure#364 is not mergeable: the base branch policy prohibits the merge." followed by advisories offering --auto and --admin |
| REST read-back after the attempt | merged=false, merged_at=null, merged_by=none, state=open |
| main after the attempt | 9d953669a091b710e2026c57f84cfbfeaaf1cc6e - unchanged |
| merge_commit_sha on the still-open PR | 4695a579121edfb676eef7ba2f55dce3020a4bd9 - **not** a merge; GitHub's predicted test-merge OID, recorded so a later reader cannot mistake it for one |
| PR head / base / shape | head e26eedf010fda711cfa14163b964a3ad42871d63, base 9d953669a091b710e2026c57f84cfbfeaaf1cc6e, 4 files, +89 / -2, 1 commit |
| Required status checks | **10 of 10 SUCCESS**, including the four ruleset-required contexts |
| mergeStateStatus / mergeable | **BLOCKED** / MERGEABLE (no content conflict) |
| ADR-012 status on main at the moment of this record | still **Proposed** in both surfaces - the file line 3 and the README index row - because this merge is what changes it |

### 1.1 Gate configuration, re-read for this record rather than copied from the previous one

Ruleset protect-main (id 18809087, enforcement active, updated_at 2026-12-25T01:38:12.588+02:00, newest history version **64536539**):

| Surface | Measured |
|---|---|
| pull_request rule | required_approving_review_count = **0**; required_reviewers = []; require_code_owner_review = false; require_last_push_approval = false; required_review_thread_resolution = true; require_extra_approval_for_unattributed_changes = true; allowed_merge_methods = ["squash"] |
| required_status_checks | strict = false; four contexts, all green on this head |
| bypass surface | current_user_can_bypass = **always** - a capability, never a cause |
| classic protection | enforce_admins = true; required_signatures = true; required_linear_history = true; **no** required_status_checks key; **no** required_pull_request_reviews key |
| Excluded for this PR by measurement | the branch is linear (1 commit, 0 merge commits in origin/main..HEAD) and that commit carries a **Good** GPG signature, so required_linear_history and required_signatures are satisfied by the content and cannot be the cause of BLOCKED here |

## 2. Scope

PR #364 "docs(adr): accept ADR-012" changes four markdown files. It is the first merge in this series that
alters a **governance status** rather than appending evidence: two lines are edited in place - the ADR's own
status line and its index row - and two sections are appended. The PR states plainly that it is not
append-only in the strict sense, because flipping those two lines is the object of the change.

**No production surface is touched**: no host, VM, storage, network device, backup job, rule, secret or
setting. Accepting ADR-012 authorises no enforcement change; its Decision 4 forbids that, and this record
does not either.

## 3. Why an override, and how strong that argument actually is

- **A real documentary defect is being closed, not merely tidied.** Four records already merged on main -
  the override records for PR #361, #362 and #363 and the personal-data record they cross-reference - each
  had to write an apology for relying on ADR-012, in terms such as "that ADR still reads Status: Proposed on
  main ... cited as authority with that inconsistency stated, not silently resolved". A governance record
  used as binding authority while declaring itself a proposal is the precise failure ADR-012 describes: a
  documented control asserting PASS while decaying to absent. Leaving #364 open keeps four merged compliance
  records asserting a live contradiction.
- **Waiting is still not a remedy.** The gate demands zero approvals and exposes no review object, so no
  quantity of human review can clear BLOCKED, and the one account named as second reviewer is barred by the
  org's own 2FA requirement.
- **Repairing the gate is not authorised here** - ADR-012 Decision 4 says so, and this record repeats it.
- **Honest limit.** This remains a governance-hygiene necessity rather than an operational one: no incident,
  deployment or deadline depends on the merge. The difference from PR #363, whose record called its own
  justification weak, is that #363 corrected a phrase while #364 removes a contradiction that four landed
  records currently assert. That is stronger, and it is still not the same as necessary.

**Self-reference, stated rather than hidden.** This record is required by Decision 2 of the very ADR this PR
accepts. The authority used is not created by the merge: Decision 2 has been operative in practice since
2026-12-24 and is the basis on which the #361, #362 and #363 records were written and merged. Acceptance
formalises an obligation that was already being discharged, so this bypass is authorised by the same
longstanding practice as the three before it.

## 4. Compensating verification actually executed

| Check | Result |
|---|---|
| Table structure, post-commit | rc=0, 269 data rows, 0 new ticket-placeholder violations; --self-test rc=0 with **15** ok lines (a PASS is meaningless until the self-test is seen) |
| Stamp gate, post-commit | rc=0, verdict read from **line 1**: `STAMP CHECK PASS (246 file(s), every Z-labelled stamp is a real past instant + commit-bound for 1205 of 1205 stamped l` |
| Stamp gate self-test | rc=0, 87 ok lines, 0 failures |
| Documented-claim gate | rc=0, shrink-only debt counters A=1 B=8 C=1 D=1 unchanged - the new prose creates no new contradicted claim |
| Tracked-artifact secret guard | rc=0 |
| Status consistency across both surfaces | the ADR line 3 and docs/adr/README.md row 16 both read Accepted (2026-12-30); exactly one Status line remains in the file; index holds 12 ADR rows with ADR-012 present once and all 12 links resolving |
| In-place edits confined | git diff -U0 shows the only deleted lines in the whole PR are the old status line and the old index row |
| Locator safety | grep for line-number and diff-size claims across the three landed files returns **0** matches, so this record's own CHANGELOG row cannot falsify anything in the diff. Measured consequence: the acceptance row sits at line 8 before this record and line 9 after it, and the PR description's +89/-2 figure is superseded by the landing note rather than edited away |
| Diff shape at the final head | git diff --numstat origin/main HEAD reports `2 0` for CHANGELOG.md, with total deletions 2 across the whole PR - the two status lines are the only deletions and they are the object of the change |
| Personal data | **0** raw mailbox or public-IPv4 values in this record or anywhere in the diff; only GitHub logins and roles, per the existing docs/adr/ practice |
| Deliberate non-claim | a green TruffleHog/Gitleaks run says nothing about the exposure documented in JOL-PII-20261230-01; those scanners returning 0 findings across the whole history is that record's control finding |
| Final head | **not quoted in this file**: a commit hash covers this file's own bytes. It is pinned by --match-head-commit, named in the bypass comment, and provable from refs/pull/364/head plus the merge commit |

## 5. Pattern, precedent and what acceptance does not settle

- This is the **fifth** owner-override record and the **sixth** merge-gate control sample, all six under ruleset
  history version 64536539. Plain squash has succeeded once (#360) and been refused five times (#319, #361, #362,
  #363, #364).
- ADR-012's own accumulation trigger - several override records for ordinary documentation work is itself the
  finding - fired at #362, deepened at #363, and is **strengthened** by this merge: the org has now accepted an
  ADR whose practical effect was measured and recorded only because four consecutive merges could not pass the
  gate it documents. Accepting the record does not fix the gate.
- **The BLOCKED cause remains unexplained.** No API surface has ever named the rule for any of the five
  refusals, and accepting ADR-012 adds no cause. Two enabled candidates
  (required_review_thread_resolution, require_extra_approval_for_unattributed_changes) stay **untested rather
  than disproved**; they cannot explain the #360-versus-rest variance because the ruleset has not changed since
  2026-12-24T23:38:12Z and #360 merged plain under these same values.
- A new observation, recorded without a conclusion: on 2026-12-30 the open PRs older than this one reported
  mergeStateStatus **UNKNOWN** while #361-#364 reported **BLOCKED**. Nothing in this record explains why, and no
  inference is drawn from it.
- After this merge, no document in the repository may any longer cite the Proposed-versus-merged inconsistency as
  an excuse; the next override must justify itself on its own facts, and if the gate still refuses a plain squash
  for a documentation-only PR, the finding to escalate is the gate, not the record.
- Repairing branch protection remains a **separate change class** and is not authorised by this record.
- ADR-008 (Proposed) and ADR-009 (Proposed (owner decision)) are untouched; accepting them is not implied here,
  and ADR-009 explicitly awaits an owner decision.

## 6. Rollback

Revert the squash commit. That removes the acceptance and this record together and restores **Proposed** in both
status surfaces at once - they were deliberately co-landed in one commit precisely so a revert cannot leave the
file and the index disagreeing. Recovery of the branch content uses refs/pull/364/head, which is retained after
the auto-delete. No data migration, host action or credential rotation is implicated.

## 7. References

- docs/adr/ADR-012-single-operator-change-control.md - Decisions 1-4; the Acceptance section appended by this PR.
- docs/adr/README.md - the status index that had to move with it.
- changes/CHG-org-single-operator-governance.md - the drafting record, now carrying a dated forward pointer.
- docs/compliance/evidence/owner-override-jol-pr361-20261230.md, -pr362-20261230.md, -pr363-20261230.md - the
  three records whose apology paragraphs are the reason this merge is worth authorising.
- docs/compliance/evidence/pii-exposure-operator-contact-20261230.md - JOL-PII-20261230-01, whose section 7
  determination is still OPEN and is owed by the owner.
