# ADR-012: Single-Operator Change Control (Supersedes the Enforced-Four-Eyes Claim)

**Status**: Accepted (2026-12-30) - see the section "Acceptance" at the foot of this file
**Date**: 2026-12-24
**Deciders**: the operator account `@JourneyOfLife` (org owner role)
**Supersedes in part**: `docs/compliance/evidence/change-record-dual-account-four-eyes-20260916.md`
**Related**: issue #200, `docs/compliance/evidence/owner-override-jol-pr312-20261224.md`, ADR-011
**Review by**: 2027-06-24 (six months — shortened from the usual twelve because this record exists to
describe a live control failure)

## Context

`jol-infrastructure` protects `main` with the ruleset `protect-main` (id 18809087, enforcement
**active**). On 2026-12-24 the ruleset was read directly from the API rather than inferred from a
PR's `BLOCKED` badge. Measured parameters:

| Rule | Measured value |
| --- | --- |
`pull_request.required_approving_review_count` | **0** |
`pull_request.require_code_owner_review` | **false** |
`pull_request.required_reviewers` | `[]` |
`pull_request.require_last_push_approval` | false |
`pull_request.required_review_thread_resolution` | true |
`pull_request.allowed_merge_methods` | **`["squash"]`** only |
`required_status_checks` | 4 contexts (TruffleHog, Gitleaks, Tracked-Artifact Secret Guard, CC8.1 Record + Gate Fixtures) |
`code_scanning` | requires **CodeQL** at `security_alerts_threshold: high_or_higher`, `alerts_threshold: errors` |
`bypass_actors` | `[{actor_id: 5, actor_type: RepositoryRole, bypass_mode: always}]` |
Classic `enforce_admins` | enabled, but classic required-approvals are **null** |

Against that configuration, the observed state of the open PRs is:

- All four required status checks report **SUCCESS** on PR #313; nothing is pending; the head commit
  is signed (`%G?` = `G`), verified, and attributed to a GitHub account.
- `mergeable_state` is nevertheless **`blocked`**, and has been for PR #293 since 2026-12-23 and for
  PR #313 since opening.
- **CodeQL has never uploaded an analysis to this repository.** The code-scanning analyses on record
  are `Trivy` (10) and `Checkov` (10) only; there is no CodeQL workflow among the five in
  `.github/workflows/`, and no CodeQL check-run appears on any sampled commit.
- PR #312 reached `main` with `merged_by = @JourneyOfLife`, i.e. through the ruleset's admin
  `bypass_actors` entry, not through a satisfied gate.
- The second identity `@IterVitae` is an **active org member** (`GET /orgs/.../members/IterVitae`
  returns `204 No Content`; `memberships` returns `state=active`), but has **zero** authored commits,
  zero comments and zero reviews anywhere in this repository.

Two conclusions follow, and they are different from what the repository's own documentation asserts.

1. **Four-eyes is not enforced.** A ruleset requiring zero approvals and no code-owner review cannot
   be defeated by a missing approval. Requesting `@IterVitae` is a courtesy, not a gate.
2. **The normal merge path is unusable -- and the cause stated below was not proven.**
   This section originally attributed the permanent `blocked` state to the `code_scanning` rule
   requiring CodeQL, which had never reported. On 2026-12-24 the CodeQL entry was removed live and
   **all four open PRs stayed `blocked`**, so **removing that entry alone did not clear the block**.
   That is the full extent of what the test showed: the `code_scanning` rule was left in place with a
   second tool entry, so the rule itself was never tested and remains a live candidate. The change was
   rolled back; the ruleset is in its documented original state. The observation that `blocked` occurs
   with green checks and zero required approvals stands; no explanation for it is established here.
   See the amendment below, which also records the 403/404 feature-availability evidence. The only
   demonstrated route to `main` so far is the admin bypass.

The org therefore has been operating as **single-operator with admin bypass** all along, while its
compliance evidence states the opposite — that a dual-account control was activated and "replac[ed]
the procedural owner-admin-bypass pattern". Both halves of that sentence are contradicted by the
measured configuration.

This is issue #200's thesis applied to the governance layer itself: *a documented control that decays
to absent while still asserting PASS.* It is the most consequential instance found in this cycle,
because the control in question is the one that is supposed to catch all the others.

## Decision

1. **Record the operating model honestly as single-operator change control.** Until the ruleset is
   repaired, `journeyoflife-org` has one effective approver and merges proceed by admin bypass. No
   document in this org may describe four-eyes review as an enforced control while
   `required_approving_review_count` is 0 and the `code_scanning` rule is unsatisfiable.
2. **Every bypass must be a dated, in-org record** in the form of
   `owner-override-jol-pr312-20261224.md`: scope (one named PR), why an override rather than a fix,
   measured compensating evidence, and an explicit statement that no independent review occurred.
   An override is **per-PR**; carrying one forward is prohibited.
3. **`BLOCKED` must not be reported to a human as "awaiting review".** Agents and operators reading a
   blocked PR must state the measured cause. This record exists partly because that misreading nearly
   caused an unnecessary override, and earlier caused the opposite: a real bypass being presented as a
   review step.
4. **Repairing the gate is a separate, prioritised change, and is NOT authorised by this ADR.** Two
   valid fixes exist and choosing between them is an owner decision with different cost:
   - add a working CodeQL workflow so the required tool actually reports, or
   - remove the CodeQL entry from the `code_scanning` rule (and keep Trivy/Checkov, which do report).
   If the org wants genuine four-eyes, additionally set `required_approving_review_count` to 1 and
   confirm a second account is monitored.
5. **The four-eyes evidence record is superseded in part, not deleted.** Its design rationale stands;
   its claim of activation and of replacing admin bypass does not. A pointer note is added at its head;
   the body is left verbatim as history, per the append-only erratum precedent used for the N2048
   port-table and the X509/K53SJ correction.

## Consequences

**Positive**
- An auditor reconstructing change control from this repo gets a statement that matches the
  configuration, which is the property SOC 2 CC8.1 actually tests.
- Overrides become deliberate, scoped and countable instead of incidental.
- The real defect (an unsatisfiable `code_scanning` rule) becomes visible instead of hiding behind a
  plausible-looking "needs review" message.

**Negative, stated rather than minimised**
- This is a **weakening** of assurance, made visible rather than introduced. Independent review is no
  longer merely unattended; it is documented as absent.
- A single account holds author, approver and bypass authority. Compensating controls are the override
  records, CI, and the requirement that destructive production actions stay in change plans.
- It could be read as licensing bypass generally. It does not: §2 still requires a per-PR record, and
  §4 keeps the repair outstanding.

**Compliance mapping**: SOC 2 CC8.1 (change authorisation), CC4.1 (monitoring of controls),
ISO/IEC 27001 A.6.1.4 / A.8.32 (segregation of duties, change management), GDPR Art. 5(1)(d)
accuracy — the record layer must not assert a control that is not operating.

## Reversal

Revert this ADR to `Proposed` and restore the four-eyes claim only when **all three** are demonstrated
with API reads, not inference:
1. `code_scanning` is satisfiable (CodeQL analyses present, or the entry removed) **and** a PR reaches
   `mergeable_state = clean` **without** an admin bypass;
2. `required_approving_review_count >= 1` **or** the org explicitly retains single-operator mode;
3. a second account has submitted at least one review in this repository.

## Alternatives considered

| Option | Verdict |
| --- | --- |
Keep asserting the dual-account control | **Rejected.** It is contradicted by the ruleset parameters, and the discrepancy is itself the audit finding. |
Silently set `required_approving_review_count = 1` | **Rejected for this PR.** It would make every open PR permanently unmergeable while CodeQL stays broken, converting a documentation lie into an operational outage; also a settings change is not authorised by an ADR draft. |
Remove branch protection entirely | **Rejected.** Loses the real protections that do work here (deletion, force-push, linear history, signatures, the four status checks). |
Record single-operator reality and fix the gate as a follow-up | **Chosen.** Accurate now, non-blocking, and leaves the repair as a visible owner decision. |

## Open items (implementation-time, not acceptance gates)

- TODO(owner): decide CodeQL workflow vs. removing the `code_scanning` entry.
- TODO(owner): confirm whether `@IterVitae` is monitored; if not, name who is.
- TODO(owner): whether `required_linear_history` + squash-only should be stated in CONTRIBUTING.md,
  which currently says "Squash merge to keep history clean" but not that other methods are blocked.

---

## Amendment (2026-12-24, corrected 2026-12-25): the CodeQL causation in Context section 2 is withdrawn as unproven

After this ADR was opened, the proposed repair was actually executed to test it.

| Step | Measured |
| --- | --- |
CodeQL entry removed from `code_scanning` via `PUT` | read-back `tools = ["Security alerts"]`, 9 rules, enforcement active |
`mergeable_state` of #293, #313, #314, #315 | **`blocked` in all four**, polled 5 x 20 s after the change |
Rollback from the committed snapshot | read-back `tools = ["CodeQL","Security alerts"]` |
Result | **Removing the CodeQL entry alone did not clear `blocked`.** Scope of this claim: the
`code_scanning` rule was RETAINED with its second tool entry, so neither that rule nor
`code_quality` was tested. |

### What this ADR still asserts, and why it survives

The governance conclusion never depended on identifying the blocker. It rests on two independent reads
that both agree:

1. ruleset `protect-main`: `required_approving_review_count = 0`, `require_code_owner_review = false`,
   `required_reviewers = []`;
2. classic branch protection on `main`: **no `required_pull_request_reviews` object exists at all** --
   the response contains only `required_signatures`, `enforce_admins`, `required_linear_history`,
   `allow_force_pushes`, `allow_deletions`, `block_creations`,
   `required_conversation_resolution`, `lock_branch`, `allow_fork_syncing`.

**No approval is required to merge into this repository.** The four-eyes control was never enforced, and
PR #312 still reached `main` through the ruleset's admin `bypass_actors` entry. Decision sections 1-3 and
5 are unchanged by the falsification.

### What changed in Decision section 4

The named repair there ("remove the CodeQL entry from `code_scanning`") is **not a fix for the block** and
must not be presented as one. It would still remove a control that has never gated anything, in exchange
for removing CodeQL push protection. Repairs now reduce to: identify the actual blocking rule, then either
make it satisfiable or remove it deliberately.

### Method lesson recorded for the org, and for issue #200

The error was committing to a cause derived by elimination ("rule present, tool never reports, all other
candidates measured out") and writing it into governance documents **before running the one experiment
that could refute it**. The experiment was cheap and reversible. Agents and humans here should treat an
elimination-based cause as a hypothesis, and note that `mergeable_state = blocked` carries no information
about *which* rule blocks -- the GitHub API does not name it, and the UI does.

Open candidates for the real cause, explicitly unresolved: `code_quality` (its analyses endpoint returns
404 on every repo sampled, so it shares the shape that made CodeQL look guilty), the
`require_extra_approval_for_unattributed_changes` rule, or an org-level policy not readable through the
endpoints used here.

### Feature-availability evidence (2026-12-25, read-only)

Three endpoints independently indicate that the gates this ruleset demands are **not available to this
org or repository at all**, which would make them permanently unsatisfiable regardless of which tool
entry is removed:

| Probe | Result |
| --- | --- |
`GET /orgs/journeyoflife-org/rulesets` | **403 — "Upgrade to GitHub Team to enable this feature."** Org-level rulesets are not on this plan |
`GET /repos/{o}/{r}/code-quality/analyses` | **404**, on `jol-infrastructure` and on every other repo sampled |
`GET /repos/{o}/{r}/code-scanning/default-settings` | **404** — code-scanning push protection is not configured for this repository |
`GET /repos/{o}/{r}/commits/<#314 head>/status` | `state: pending`, `statuses: []` |
`GET /repos/{o}/{r}/commits/<#314 head>/check-runs` | 10 runs, all `completed/success`, **none generated by a ruleset rule** |
`GET /repos/{o}/{r}/branches/main/protection` | no `required_pull_request_reviews` object exists |

This section previously offered a leading hypothesis -- that `protect-main` demands `code_scanning`
and `code_quality` results from features this plan does not provide, making them permanently
unsatisfiable. **That hypothesis has now been tested and rejected.** On 2026-12-25 both rules were
deleted outright (read back: 7 rules, both types absent), recomputation was forced by pushing new
commits to the PR branches (because `mergeable_state` is computed lazily and a ruleset edit does not
invalidate the cache), and all four PRs stayed `blocked` across 180 s. The change was reverted and the
rule-type set verified identical to the committed pre-change snapshot. The 403/404 signals above remain
true measurements of what is licensed, but they are **not** the explanation for the block.

### What is still NOT known, and what would settle it

The GitHub API does not name which rule blocks a PR. The **merge box on the PR page does** — but reading
it requires an authenticated browser session; an anonymous session gets `404` on
`/settings/rules` and renders no merge box at all (attempted and confirmed 2026-12-25). Until that
reading exists, no cause should be written into governance as established, including the one this
document originally wrote.

A properly scoped experiment would remove **both** `code_scanning` and `code_quality` rules, not one
entry within one of them, and revert from the committed snapshot if the state does not change.

### Second correction (2026-12-25)

The amendment above narrowed the CodeQL claim. A second, properly scoped experiment then removed the
entire `code_scanning` **and** `code_quality` rules and forced recomputation via pushes; all four PRs
stayed `blocked`, and the ruleset was reverted with the rule-type set proven identical to the committed
snapshot. See `changes/CHG-org-protect-main-drop-codeql.md` §10 for the full measurement table.

**The governance finding of this ADR is unaffected and does not depend on the cause:** no approval is
required to merge (ruleset `required_approving_review_count = 0`, and classic protection has no
`required_pull_request_reviews` object at all), so the four-eyes control was never enforced, and merges
proceed only through the admin bypass entry.

**Method rule added:** after any protection or ruleset edit, push to the PR before polling
`mergeable_state` — otherwise the value read is a cache, and a "no change" result is meaningless.

### Third correction (2026-12-24): the block is not explained by anything the API exposes

A third experiment switched off both remaining `pull_request` sub-flags
(`required_review_thread_resolution`, `require_extra_approval_for_unattributed_changes`) while keeping the
rule itself, forced recomputation by pushing to all four PR branches (heads advanced: #293 `ac712de->b2860fb`,
#313 `0831e0f->a786aae`, #314 `56454d2->692b7e6`, #315 `d5a8829->e3186ad`), and polled 9 x 20 s. All four
stayed `blocked`. The ruleset was reverted and the restoration verified field by field.

Cumulative eliminations: `code_scanning` (entry and whole rule), `code_quality`, every `pull_request`
parameter, classic `required_status_checks` (null), classic `required_pull_request_reviews` (absent),
org-level rulesets (403 upgrade-required), required workflows (404 at every level), and check-suite state
(`github-actions: completed/success`). **No surface readable through the API accounts for the block**, and
three of my four asserted causes have now been falsified by my own experiments. The authenticated merge
box remains the only known way to name it, and an anonymous session does not render it.

### New finding: the second reviewer is barred by the org's own 2FA requirement

```
GET /orgs/journeyoflife-org                              -> two_factor_requirement_enabled = true, plan = free
GET /orgs/journeyoflife-org/members?filter=2fa_disabled  -> ["IterVitae"]
```

The account named as the four-eyes reviewer is **not enrolled in 2FA in an org that requires it**. So the
control is non-functional twice over: no surface demands an approval, **and** the reviewer who would give
one is not permitted to act. This strengthens Decision 1 rather than weakening it, and it means restoring
four-eyes requires enrolling `@IterVitae` in 2FA first — not merely flipping a ruleset number.

---

## Acceptance (2026-12-30)

**Accepted by the owner.** `@JourneyOfLife` (org owner role - the account named in **Deciders** above)
instructed that this record be accepted and that its own status inconsistency be closed rather than carried.
This section is appended: **no sentence in Context, Decision, Consequences, Reversal, Alternatives considered,
Open items or the three dated corrections has been edited**, so the reasoning as drafted on 2026-12-24 stays
readable next to the state of the evidence at acceptance.

### What was re-measured before accepting, not recalled

| Item | Read on 2026-12-30 |
|---|---|
| Ruleset | `protect-main` id 18809087, `enforcement=active`, newest history version **64536539**, unchanged since **2026-12-24T23:38:12Z** - no configuration step has been taken since this ADR was drafted |
| Review parameters | `required_approving_review_count=0`, `allowed_merge_methods=["squash"]`, `require_code_owner_review=false`, `required_review_thread_resolution=true`, `require_extra_approval_for_unattributed_changes=true` |
| Bypass surface | `current_user_can_bypass=always`; classic protection exposes **no** `required_pull_request_reviews` and **no** `required_status_checks` key |
| Merge-gate sample | five controls under that one ruleset version: plain squash **succeeded** on #360 and was **refused** on #319, #361, #362 and #363 (`rc=1`, "the base branch policy prohibits the merge", `merged=false` proven from REST each time) |
| Override records | **4** on `main` - `owner-override-jol-pr312-20261224.md`, `-pr361-20261230.md`, `-pr362-20261230.md`, `-pr363-20261230.md`, three of them on 2026-12-30 |
| Second reviewer | `two_factor_requirement_enabled=true` for the org with `@IterVitae` listed under `filter=2fa_disabled`, so the named reviewer cannot act |

Decision 1's claim - that the org runs single-operator with admin bypass while its evidence asserted a
dual-account control - is **more** strongly supported at acceptance than at drafting. The two measurements that
would have falsified it have not occurred: no ruleset change, and no plain merge succeeding on a PR that
subsequently needed `--admin`.

### What acceptance changes, and what it pointedly does not

- **Changes.** Decisions 1-4 become this organisation's governing record rather than a proposal, and the
  repository's own consistency rule is satisfied: no document may describe four-eyes review as an enforced
  control while it is not, and no record should cite an ADR as authority while its status contradicts its use.
- **Does NOT authorise any enforcement change.** Accepting this ADR does not permit editing the ruleset,
  branch protection, `CODEOWNERS` or any workflow. Decision 4 said so while the record was `Proposed` and says
  so now; gate repair remains a separate change class requiring its own owner decision.
- **Does NOT mean the gate works.** The `BLOCKED` cause remains **unexplained**: no API surface has ever named
  the rule, and this acceptance supplies no new cause. Five data points, four candidates killed, and two
  enabled candidates (`required_review_thread_resolution`, `require_extra_approval_for_unattributed_changes`)
  stay **untested rather than disproved**.
- **Does NOT relax the per-PR record requirement.** Every future bypass still needs its own dated
  `JOL-OWNEROVR-` record committed on the branch. This acceptance is not an override and carries no merge
  authority: landing *this* PR requires a new record under Decision 2.
- **Does NOT endorse single-operator mode as a target state.** The drafting change record limits the claim to
  the *current state* (`changes/CHG-org-single-operator-governance.md`: "No claim that single-operator mode is
  *acceptable long term*"), and acceptance does not upgrade that.
- **Does NOT close the open items.** The three `TODO(owner)` entries under "Open items (implementation-time,
  not acceptance gates)" remain open; that heading already declared them out of scope for acceptance, and
  accepting this record decides nothing about CodeQL, about whether `@IterVitae` is monitored, or about
  CONTRIBUTING.md.
- **Does NOT rewrite the dated records that said `Proposed`.** Several tracked locations still read that way and
  remain true as of their own dates: two `CHANGELOG.md` rows (the 2026-12-24T21:49:15Z drafting row and the
  2026-12-30T21:45:36Z row), `changes/CHG-org-single-operator-governance.md`, and
  `docs/compliance/evidence/owner-override-jol-pr361-20261230.md` and `-pr362-20261230.md`. They are append-only
  evidence and are left intact; this section is the forward pointer. The index row and the status line above are
  the only places that stated the status as *current* state, and both are updated in this commit.
- **Reversal is unchanged.** The three conditions under "Reversal" still govern a return to `Proposed`, and
  acceptance weakens none of them. `**Review by**: 2027-06-24` is unchanged - **176 days** remain, and
  accepting the record does not reset that clock.

### Verification an auditor can re-run

    gh api repos/journeyoflife-org/jol-infrastructure/rulesets/18809087/history?per_page=1 --jq '.[0].version_id'
    gh api repos/journeyoflife-org/jol-infrastructure/rulesets/18809087 --jq '.current_user_can_bypass'
    git show HEAD:docs/adr/ADR-012-single-operator-change-control.md | sed -n '3p'
    git show HEAD:docs/adr/README.md | sed -n '16p'
    git ls-tree --name-only HEAD docs/compliance/evidence/ | grep -c owner-override-
