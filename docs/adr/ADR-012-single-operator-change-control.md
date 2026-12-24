# ADR-012: Single-Operator Change Control (Supersedes the Enforced-Four-Eyes Claim)

**Status**: Proposed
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
2. **The normal merge path is structurally unusable.** GitHub evaluates a `code_scanning` rule against
   the named tool's push-protection status. With CodeQL configured as required and never uploading an
   analysis, the requirement is permanently unsatisfied, so **every** PR reads `blocked` regardless of
   its quality. The only functional route to `main` is the admin bypass.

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
