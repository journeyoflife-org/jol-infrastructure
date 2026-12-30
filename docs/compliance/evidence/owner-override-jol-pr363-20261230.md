# Owner merge-authorisation record - journeyoflife-org/jol-infrastructure PR #363

| Field | Value |
|---|---|
| Record ID | JOL-OWNEROVR-20261230-03 |
| Date | 2026-12-30 |
| Authority | docs/adr/ADR-012-single-operator-change-control.md, Decision 2 (that ADR still reads Status: Proposed on main although the PR carrying it, #314, is merged - cited as authority with that inconsistency stated, not silently resolved) |
| Applies to | PR #363 only. Not reusable for any other PR. |
| Action authorised | gh pr merge 363 --squash --admin --delete-branch, i.e. bypass of branch protection on main |
| Actor | JourneyOfLife (user id 227570927), measured repository permission: admin |
| Independent review | **NOT OBTAINED** - see section 5 |

## 1. What was measured, before any bypass was used

Attempt order was: plain squash first, administrator bypass only if that failed. It failed.

| Item | Measured value |
|---|---|
| Plain squash | **refused**, exit code **1**, captured directly from the command (not through a pipe), at 2026-12-30T21:45:36Z |
| Refusal text, verbatim | "X Pull request journeyoflife-org/jol-infrastructure#363 is not mergeable: the base branch policy prohibits the merge." followed by two advisories offering --auto and --admin |
| REST state after the attempt | merged=false, merged_at=null, merged_by=none, state=open |
| main after the attempt | fae1ed9a62b805a16f1b4c62a287339b7add2afc - unchanged |
| merge_commit_sha on the still-open PR | a68a23dc1cb0714bfc61a10e3920309e462134bb - **not** evidence of a merge; it is GitHub's predicted test-merge OID for an unmerged PR and is recorded here only so a later reader cannot mistake it for one |
| PR head / base | head ba4efa8659a732236f329047239717bdacfb7914, base fae1ed9a62b805a16f1b4c62a287339b7add2afc |
| Diff shape | 2 files, +76 / -0, 2 commits, **zero deletions** |
| Required status checks | **10 of 10 SUCCESS** on the head, including the four ruleset-required contexts |
| Reviews / reviewDecision | reviews = 0, reviewDecision empty |
| mergeStateStatus | **BLOCKED** |

### 1.1 Gate configuration, read from both enforcement surfaces

Ruleset "protect-main" (id 18809087, enforcement active, updated_at 2026-12-25T01:38:12.588+02:00 = 2026-12-24T23:38:12Z, newest history version 64536539):

| Rule | Values |
|---|---|
| pull_request | required_approving_review_count = **0**; required_reviewers = []; require_code_owner_review = false; require_last_push_approval = false; required_review_thread_resolution = true; require_extra_approval_for_unattributed_changes = **true**; dismiss_stale_reviews_on_push = true; allowed_merge_methods = ["squash"] |
| required_status_checks | strict = false; 4 required contexts: TruffleHog Secret Scan, Gitleaks Content Scan, Tracked-Artifact Secret Guard, CC8.1 Record + Gate Fixtures - **all green on this head** |
| other rules present | deletion, non_fast_forward, required_linear_history, required_signatures, update, code_scanning (CodeQL high_or_higher + errors; Security alerts high_or_higher + errors), code_quality (severity errors) |
| bypass_actors | one entry: actor_id 5, actor_type RepositoryRole, bypass_mode always |
| current_user_can_bypass | **always** - the token can bypass; this names a capability and says nothing about why the plain merge was refused |

Classic branch protection on main, read separately: enforce_admins = **true**, required_signatures = **true**, required_linear_history = **true**, allow_force_pushes = false, allow_deletions = false, block_creations = false, lock_branch = false, required_conversation_resolution = false; the response carries **no** required_status_checks key and **no** required_pull_request_reviews key.

Satisfied-by-construction checks measured on this branch: the branch is linear (0 merge commits in origin/main..HEAD) and every commit in it carries a **Good** GPG signature, so required_linear_history and required_signatures are met by the content and cannot be the cause of BLOCKED for this PR.

## 2. Scope

Exactly one pull request: #363, "docs(compliance): dated erratum to JOL-PII-20261230-01 section 13". Its whole diff is two markdown files under docs/compliance/evidence/ and CHANGELOG.md, appended only. **No production surface is touched**: no host, VM, storage, network device, backup job, rule, secret or setting. The record below (this file) and one CHANGELOG row are the third and second-newest additions to that diff.

## 3. Why an override, and why the justification is weak

The content argument is thin and is stated as such.

- **Nothing blocked depends on it.** PR #363 corrects a phrase in a record and adds a convenience section. No deployment, no incident, no deadline, and no other PR waits on it. Merging it later, or through a repaired gate, costs nothing.
- **The argument for merging now is only consistency of the record set.** PR #362's record says the personal-data record and its own errata belong on main; leaving #363 open for a long time is what produced the staleness this PR is correcting. That is a maintenance preference, not an operational necessity, and it is recorded as such.
- **Waiting is not an available remedy.** required_approving_review_count = 0 and no required_pull_request_reviews object exist, so no quantity of approvals can clear BLOCKED, and the designated second account cannot approve in this configuration. "Wait for review" would be advice that no setting on this repository can satisfy.
- **Repairing the gate is not authorised by this ADR.** ADR-012 Decision 4 states that fixing the enforcement configuration is outside what Decision 2 permits. So the bypass is used and the gate fault is escalated separately, which is what section 5 does.

Therefore: **authorised, and not necessary.** A reader must not take the existence of this record as evidence that the merge had to happen.

## 4. Compensating verification actually executed

| Check | Result |
|---|---|
| Table structure, post-commit | rc=0, 267 data rows, 0 new ticket-placeholder violations; --self-test rc=0 with **15** ok lines (a PASS is meaningless until the self-test is seen) |
| Stamp gate, post-commit | rc=0, verdict read from **line 1** of check-record-stamps.py --git, not from the trailing exemption review list: `STAMP CHECK PASS (245 file(s), every Z-labelled stamp is a real past instant + commit-bound for 1194 of 1194 stamped l` |
| Documented-claim gate | rc=0, shrink-only debt counters A=1 B=8 C=1 D=1 unchanged |
| Tracked-artifact secret guard | rc=0 |
| Append-only proof | git diff --numstat origin/main HEAD reports `2 0` - rows **added**, and **zero deletions anywhere in the diff**, so no historical ledger row was rewritten |
| Locator re-resolution | the subject row of CHANGELOG.md sits at **__:PH_LOCATOR__** on this head; every locator quoted in the record being amended was re-resolved by content against named commits, and the amended sections name the revision each figure belongs to |
| Personal-data containment | **0** raw mailbox or public-IPv4 values in this record, in the amended record, in the CHANGELOG rows or in the posted PR body and comment |
| Deliberate non-claim | a green Gitleaks/TruffleHog run is **not** evidence about the exposure in JOL-PII-20261230-01: those scanners report 0 findings over 363 commits with every locator present, which is the control finding that record documents. The two must not be conflated by a later reader |
| In-place amendments on the unmerged branch | three statements in sections 13 and 14 became false the moment this record's own CHANGELOG row was added (they asserted "1 0" and ":221"). They were amended **before** merging, with the superseded wording preserved in the same sentences, following the precedent set on PR #361: a false sentence must not reach docs/compliance/evidence/ when it can be prevented before landing |
| Final head | **not quoted in this file**, for the reason given by the record it authorises: a commit hash covers this file's own bytes. It is pinned by --match-head-commit, named in the bypass comment, and provable from refs/pull/363/head plus the merge commit |

## 5. Precedent, pattern and escalation

- This is the **fourth** owner-override record in the repository and the **third on 2026-12-30**: owner-override-jol-pr312-20261224.md, -pr361-20261230.md, -pr362-20261230.md and this file. ADR-012's own accumulation trigger - several override records for ordinary documentation work is itself a finding that the change-control gate is inoperable - fired at PR #362 and is now deepened, not resolved.
- Under the same ruleset version 64536539 (2026-12-24T23:38:12Z, still the newest), plain squash has now: succeeded on **#360**; refused **#319**, **#361**, **#362** and **#363**. This is the **fifth** data point and the first refusal on a PR whose diff adds **no configuration rows at all** - two markdown appends - which removes "the changed content tripped a path-sensitive rule" as a candidate explanation.
- Killed or excluded as causes, with the measurement that killed them: ruleset drift (no version postdates the compared merges); required_status_checks (all four contexts green, strict=false); review requirements (count 0, reviewers [], code-owner review false, last-push approval false); signatures (every commit Good, required_linear_history satisfied, 0 merge commits); merge queue (#363 isInMergeQueue false in earlier reads of the same configuration); classic required_status_checks and required_pull_request_reviews (keys absent from the response). **Still unresolved: the API never names the rule that produced BLOCKED, and this record does not pretend otherwise.** The only surface that has ever named it is the authenticated web merge box, which no scripted client can read.
- Untested candidates, stated rather than asserted away: required_review_thread_resolution=true and require_extra_approval_for_unattributed_changes=true are both enabled and were never falsified individually. They cannot explain the **#360 vs #319/#361/#362/#363** variance, because the ruleset has not changed since 2026-12-24T23:38:12Z and #360 merged plain under these same values - so either the variance comes from something outside this configuration snapshot, or #360's plain merge is the outlier.
- Repairing branch protection is a **separate change class** and is not authorised by this record.

## 6. Rollback

Revert of the squash commit on main, which restores CHANGELOG.md and both records; the branch is auto-deleted, so recovery uses refs/pull/363/head, retained after deletion. Because the diff is append-only markdown, no data migration, no host action and no credential rotation is implicated. A revert cannot un-publish the personal data documented in JOL-PII-20261230-01, which remains on main by design until the owner's determination.

## 7. References

- docs/adr/ADR-012-single-operator-change-control.md - Decision 1 (one effective approver; four-eyes must not be described as enforced), Decision 2 (this record), Decision 3 (BLOCKED must not be reported as "awaiting review"; no cause may be written as established when the API does not expose one), Decision 4 (gate repair not authorised here).
- docs/compliance/evidence/pii-exposure-operator-contact-20261230.md - JOL-PII-20261230-01, the record PR #363 amends.
- docs/compliance/evidence/owner-override-jol-pr361-20261230.md and -pr362-20261230.md - the two prior overrides of the same day, whose pattern section 5 escalates.
- docs/compliance/evidence/owner-override-jol-pr312-20261224.md - the append-only erratum precedent.
