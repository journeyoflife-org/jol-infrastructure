# Change Record — Governance Record: Single-Operator Change Control

**Change ID**: JOL-GOV-20261224-01
**Date**: 2026-12-24
**Type**: documentation of control state (ADR + index + erratum pointer + CHANGELOG)
**Hosts touched**: **none**
**GitHub settings touched**: **none** — deliberately, see §4
**Authority**: issue #200 (controls decaying to absent while asserting PASS)
**Depends on**: nothing; supersedes in part `change-record-dual-account-four-eyes-20260916.md`

## 1. Why

An instruction to "merge PR #312 under four-eyes review" could not be reconciled with the measured
gate. Reading the ruleset directly rather than trusting the `BLOCKED` badge showed the badge has
nothing to do with review. Reporting that accurately required a record, because the repository's own
compliance evidence says the opposite.

## 2. What changed

- `docs/adr/ADR-012-single-operator-change-control.md` — new, **Proposed**.
- `docs/adr/README.md` — index row co-landed, so no dead link exists at any commit.
- `docs/compliance/evidence/change-record-dual-account-four-eyes-20260916.md` — a dated pointer note
  above the fold; body untouched, append-only erratum precedent.
- `CHANGELOG.md` — one row.
- `changes/CHG-org-single-operator-governance.md` — this record.

## 3. Evidence relied on

All values read live on 2026-12-24 from `gh api` against `journeyoflife-org/jol-infrastructure`:
ruleset 18809087 parameters; `/code-scanning/analyses` tool census (`Trivy×10, Checkov×10`, no CodeQL);
`.github/workflows/` listing (5 files, no CodeQL); check-runs on head `0831e0f` (10, no CodeQL);
`/orgs/.../members/IterVitae` → 204; `pulls/312` → `merged_by=@JourneyOfLife`;
`pulls/313` `mergeable_state=blocked` with all four required checks SUCCESS.

Residual unknown, stated not smoothed: the API does not name **which** rule blocks a given PR. The
CodeQL conclusion is drawn from the rule being present, the tool never having reported, and every
other candidate being measured out. Confirmation is a single look at Settings → Branches →
`protect-main`, which is why the ADR asks for it rather than asserting it.

## 4. Explicitly NOT done

- No ruleset, branch-protection, CODEOWNERS or workflow edit. Changing them while a `Proposed` ADR is
  unmerged would be enforcement-by-document-draft.
- No merge, no bypass, no self-approval.
- No claim that single-operator mode is *acceptable long term* — only that it is the *current state*.
- No removal of the four-eyes record; its rationale is preserved for when a reviewer exists.

## 5. Verification

- `docs/adr/README.md` links resolve to existing files; ADR-012 row present exactly once.
- `python3 scripts/maintenance/check-record-stamps.py --self-test` passes (stamps derive from
  measured UTC, not a wall clock).
- No new personal data introduced: only GitHub logins and roles, per GDPR Art. 5(1)(c) practice
  already used across `docs/adr/`.

## 6. Rollback

`git revert` the single commit. Reverting restores the prior documentation state only; it changes no
setting and no host. If reverted, the `BLOCKED`-means-review misreading remains live, which is the
condition being corrected.

---

## 7. Status change after drafting (2026-12-30)

Section 2 recorded this ADR as **Proposed**, which was correct on 2026-12-24 and is now superseded: the owner
accepted ADR-012 on 2026-12-30, so its Status line and its `docs/adr/README.md` index row read
**Accepted (2026-12-30)** and the ADR carries an appended `## Acceptance (2026-12-30)` section. Sections 1-6
above are left verbatim as the drafting record.

Two statements above should be read against that change. Section 4's "Changing them while a `Proposed` ADR is
unmerged would be enforcement-by-document-draft" no longer describes the ADR's status, and its constraint now
rests on a firmer basis: Decision 4 forbids the enforcement edit regardless of status, so gate repair remains a
separate change class needing its own owner decision. Section 4's "No merge, no bypass, no self-approval" still
describes *this* change record accurately; the merges that have since happened under ADR-012 are documented in
`docs/compliance/evidence/owner-override-jol-pr361-20261230.md`, `-pr362-20261230.md` and
`-pr363-20261230.md`.

Acceptance decided none of the three `TODO(owner)` items in the ADR's Open items section; that section already
classified them as implementation-time rather than acceptance gates.
