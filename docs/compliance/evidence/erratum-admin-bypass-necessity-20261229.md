# Erratum — whether an admin override was REQUIRED (estate-wide, PRs #312, #313, #319-#323)

**Record ID**: JOL-ERRATUM-20261229-02
**Recorded**: 2026-12-29T23:45:53Z (all times UTC)
**Repository**: `journeyoflife-org/jol-infrastructure`
**Covers**: `docs/compliance/evidence/owner-override-jol-pr312-20261224.md` (JOL-OWNEROVR-20261224-01)
and the in-PR override comments on #313 (8075747837), #319 (8075635585), #320 (8075720246),
#321 (8076258899), #322 (8076404722), #323 (8076486734), plus #359 (8199162689).
**Also amends**: JOL-ERRATUM-20261229-01 (comment 8203582785 on #359) and JOL-OWNEROVR-20261229-02
(comment 8203485122 on #360), both posted by this same session on 2026-12-29 — see section 7.
**Authority**: repository owner's instruction of 2026-12-29 to draft an estate-wide erratum "stating
that admin bypass was not required on those merges" and open it as a PR.
**Executed by**: the owner's automation session. Docs only. **No merge, no ruleset change, no
protection change, no host, no credential touched by this record.**

---

## 1. The requested statement could not be written as given

The instruction asked this record to state that an admin bypass **was not required** on #312 and
#313/#319-#323. Measured against the estate's own artifacts, that claim is:

- **untested** for #312, #313, #320, #321, #322, #323 (and #359, outside the requested scope but scored in section 8) — no record contains a plain-squash control, so
  necessity was never established either way;
- **contradicted** for #319 — a plain `--squash` was attempted there and refused with
  `the base branch policy prohibits the merge`, and only `--squash --admin` landed it. That refusal
  is recorded in the operator's session notes and **was never committed to the PR record**, which
  states only "Method: `gh pr merge 319 --squash --admin`";
- **established for exactly one merge, #360 (2026-12-29)**, where no admin argument was passed at all.

A compliance record may not generalize one measured case across six unmeasured ones, and it may not
contradict a directly observed refusal. What follows is the defensible version.

## 2. What each record actually asserts

| Record | Words used | Does it claim the bypass was *required*? |
| --- | --- | --- |
| #312 section 1 | "That last row is why an admin merge was **technically available**. Technical availability was not treated as authorisation." | No. It claims availability, and expressly refuses to treat that as authority. |
| #312 section 8.1 (from #316) | Withdraws the availability inference: `viewerCanMergeAsAdmin=false` on #293/#313/#314/#315. | It goes the **opposite** way — it said bypass looked *unavailable* while the flag nonetheless worked. |
| #313 / #320 / #321 / #322 / #323 | "Method: `gh pr merge N --squash --admin`." | Silent. Method is not necessity. |
| #319 | "Method: … `--admin` (squash is the only allowed method)" + "Contradiction noted: `viewerCanMergeAsAdmin=false` yet the `--admin` bypass succeeded." | Silent on necessity; the session did run the control and it failed. |
| ADR-012 and its 2026-12-24 CHANGELOG row | "the normal merge path is currently unsatisfiable for anyone … every merge needs its own dated override record." | **Yes** — this is the only committed assertion of necessity. |

## 3. What was measured on 2026-12-29

**PR #360** merged at **23:30:56Z** through

```
mutation { mergePullRequest(input: { pullRequestId: ..., mergeMethod: SQUASH,
    expectedHeadOid: "26d0b4f040c5838072990b0b4dedaf335ea2e33b" }) }
```

with **no `admin` argument of any kind**, while `mergeStateStatus = BLOCKED` and
`viewerCanMergeAsAdmin = false`. Landed as squash `3754399a9f70123b84003a7b90ef285a46c210c6`,
parent `c6db439`, `merged_by = JourneyOfLife` (author). `permission = admin` for this token.

## 4. Why that does not license the retroactive claim

**The ruleset was never touched between the two events.** `GET /rulesets/18809087/history` returns
14 versions; the **newest is 64536539 at 2026-12-24T23:38:12Z**. There is no version between
2026-12-24T23:38:12Z and 2026-12-29. Field-for-field, today's live ruleset equals the committed
2026-12-24 snapshot (`protect-main-ruleset-pre-change-20261224.json`):

| Field | snapshot | live 2026-12-29 |
| --- | --- | --- |
| `bypass_actors` | `[{actor_id: 5, RepositoryRole, always}]` | identical |
| rule types (9) | code_quality, code_scanning, deletion, non_fast_forward, pull_request, required_linear_history, required_signatures, required_status_checks, update | identical |
| `required_approving_review_count` | 0 | 0 |
| `allowed_merge_methods` | `["squash"]` | `["squash"]` |
| `require_code_owner_review` | false | false |
| `strict` | unset | unset |
| required contexts (4) | TruffleHog, Gitleaks, Tracked-Artifact Secret Guard, CC8.1 Record + Gate Fixtures | identical |

Merge instants against that timeline: **#312 merged 2026-12-24T21:19:58Z — *before* the last ruleset
edit (23:38:12Z)**, so its configuration is not even the snapshotted one, and no claim about it can be
made from today's read. #313, #319-#323 merged 2026-12-25T20:23:21Z–21:09:26Z and #360 merged
2026-12-29T23:30:56Z — **all eight under the identical, final configuration.**

So #319 refused a plain squash and #360 accepted one, with **no repo-side ruleset change in between**.
The refusal on 2026-10-31 (#117, and #125/#127 the same day) is *not* comparable: `protect-main` then
required eleven contexts including three emitted by jobs that no longer exist (`tfsec Security Scan`,
`Qodana Code Quality`, `Status check timeout`) with `require_code_owner_review` active — a genuinely
unsatisfiable set that no longer describes this repository.

**The variance is unexplained.** Remaining candidates that no artifact in this repository can separate:
classic `main` protection (which carries `enforce_admins = true` and has **no version history API**),
per-PR mergeability recomputation timing, or a GitHub-side behaviour change. Naming the claim false
would be as unsupported as naming it true.

## 5. The real defect this exposes

Not a wrong verdict — an **untested** one. Every one of these records states the privileged method
without recording whether the least-privilege method was attempted. Two did record a control (#319 in
session notes only, #117/#125/#127 properly in the CHANGELOG, with the refusal quoted verbatim and the
PR's post-refusal state read back). The six December override comments record none. The 2026-12-24
CHANGELOG row then generalized a single untested observation into a standing rule ("every merge needs its
own dated override record") — a rule that, on today's evidence, may be unnecessary most of the time and
cannot be applied without a fresh control.

This is the same failure class the repository has been filing errata about all month: a conclusion
recorded in the voice of a measurement, where the measurement was an inference.

## 6. Standing rule adopted

1. Before invoking any privilege, **attempt the least-privilege merge** — `mergeMethod: SQUASH`, head
   pinned with `expectedHeadOid`, no admin argument — and **quote the refusal verbatim in the record
   if it occurs**, including the PR's state afterwards.
2. A `BLOCKED` badge on this repository means *no clean merge path is advertised*, not *a bypass is
   required*, and not *a bypass will work*. Today it was wrong in the permissive direction; on
   2026-12-25 it was wrong in the restrictive one.
3. Never cite `viewerCanMergeAsAdmin` either way. It reports `false` for a token holding
   `permission = admin` on #357 and #360 today, exactly as it did on 2026-12-25, while both a bypassed
   merge (#319) and an unbypassed merge (#360) succeeded under it.
4. The dated-record requirement **is not relaxed**: a change that lands on `main` with zero approving
   reviews still needs a record naming the authority, because none was obtained. That obligation is
   independent of which flags were technically necessary.

## 7. Correction to two artifacts this session wrote today, and to their framing

- Comment **8203485122** on #360 (section 1) states the classic-protection discovery as newly measured:
  "Cause identified 2026-12-29 … which explains what #359's record could only describe as unexplained."
  **ADR-012 already records it**, in the section "What this ADR still asserts, and why it survives":
  "classic branch protection on `main`: **no `required_pull_request_reviews` object exists at all**",
  verbatim-read 2026-12-24 and reproduced again in `changes/CHG-org-protect-main-drop-codeql.md`.
  The finding is a **re-confirmation**, not a discovery, and the earlier records were not silent on it.
- Comment **8203582785** on #359 (section 4) repeats the same overstatement, and its section 2 asserts
  that the two halves "were re-read live before this erratum was written" — true, but it does not say
  the values were already in the repository. Both comments are left **unedited**; this section is the
  correction.
- Neither artifact is withdrawn. Their central measurement — #360 merged with no admin argument — stands,
  and #359's own section 5 was right that "technical availability is not authorisation".

## 8. Per-record verdict, as supported by evidence

| PR | Merged (UTC) | Admin flag used | Necessity established? | Verdict |
| --- | --- | --- | --- | --- |
| #312 | 2026-12-24T21:19:58Z | yes (`--admin`) | no | **Untested**, and its ruleset predates the last edit — not assessable today. Availability claim already withdrawn by section 8.1. |
| #313 | 2026-12-25T20:30:02Z | yes | no | **Untested.** |
| #319 | 2026-12-25T20:23:21Z | yes | yes, in the negative | **Bypass WAS required as observed**: plain `--squash` refused. Control not committed to the record — a documentation gap, corrected here. |
| #320 | 2026-12-25T20:28:31Z | yes | no | **Untested.** |
| #321 | 2026-12-25T20:57:20Z | yes | no | **Untested.** |
| #322 | 2026-12-25T21:05:08Z | yes | no | **Untested.** |
| #323 | 2026-12-25T21:09:26Z | yes | no | **Untested.** |
| #359 | 2026-12-29T20:38:59Z | recorded as yes | no | **Untested.** Record left unedited; see JOL-ERRATUM-20261229-01. |
| #360 | 2026-12-29T23:30:56Z | **no** | yes, in the negative | **Not required. Measured.** |

"Untested" is not "unnecessary". **Seven of the nine rows above are untested** — #312, #313,
#320, #321, #322, #323 and #359 — and any of them may have landed without the flag. The estate has
no evidence either way for those seven, and that absence is the finding. Only two rows are measured:
#319 (flag required, as observed) and #360 (flag not required).

## 9. Verification of this record

Each value was read on 2026-12-29 immediately before this file was written, not carried from memory or
from the records quoted above: ruleset `18809087` (`enforcement=active`, `updated_at`
2026-12-25T01:38:12+02:00 = 2026-12-24T23:38:12Z) and its 14-entry history; the committed snapshot
`docs/compliance/evidence/protect-main-ruleset-pre-change-20261224.json` diffed field-for-field against
live; classic protection (`enforce_admins=true`, `required_signatures=true`,
`required_linear_history=true`, `required_conversation_resolution=false`,
`has_review_block=false`); REST `pulls/N` for merged state of #312, #313, #319-#323, #359, #360;
GraphQL `viewerCanMergeAsAdmin=false` on #357 and #360; `collaborators/JourneyOfLife/permission = admin`;
and `orgs/journeyoflife-org/audit-log` **HTTP 404**, so no platform-side record of a role or
protection change is obtainable from this token and section 4's variance stays open rather than being
papered over.

## 10. What this record does not change

No merge is repudiated. No override authority is retroactively withdrawn; each of those merges was
instructed by the owner, which is where the authority came from. The `protect-main` ruleset is untouched,
including the unsatisfiable `code_scanning` (`CodeQL`, `Security alerts`) and `code_quality` entries
that `changes/CHG-org-protect-main-drop-codeql.md` documents as open. ADR-012's governance conclusion —
**no approval is required to merge here, so the four-eyes control was never enforced** — is unaffected and
is independently confirmed by today's read.

## 11. Rollback

Revert this commit through a new PR, then append a dated note here if any statement is later
contradicted. Documentation only: no system state depends on it. If a future merge records its own
control result, that record supersedes the "Untested" rows in section 8 for that PR.
