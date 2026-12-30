# Erratum — whether an admin override was REQUIRED (estate-wide, PRs #312, #313, #319-#323)

**Record ID**: JOL-ERRATUM-20261229-02
**Recorded**: 2026-12-29T23:45:53Z (all times UTC)
**Revised**: 2026-12-30T12:16:41Z, pre-merge. Five statements in the first version were inaccurate; they are corrected
in place and the superseded wording is preserved verbatim in section 12, because this record had not yet
landed on `main` when the error was found.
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

- **untested** for #313, #320, #321, #322, #323 (and #359, outside the requested scope but scored in
  section 8) — no record contains a plain-squash control, so necessity was never established either way;
  and **unrecorded** for #312, whose surviving artifacts never state the command that was run at all;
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
| #312 PR comment 8046465077 (21:10:58Z) | "…so an `--admin` merge by this author would most likely **succeed technically**. It is not done…" plus "This PR is **not merged by its author**"; the command it prints is `gh pr merge 312 … --merge`. | **Contradicted by the merge itself.** REST: `merged_at=2026-12-24T21:19:58Z` (9 min later), `merged_by=JourneyOfLife` — the author; 0 reviews ever submitted; `allowed_merge_methods=["squash"]` makes the printed `--merge` unusable. **No artifact states the command actually run.** |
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
2026-12-24T23:38:12Z and 2026-12-29. Measured **by rule type**, today's live ruleset equals the committed 2026-12-24 snapshot
(`protect-main-ruleset-pre-change-20261224.json`) on every rule and every parameter: a recursive diff
yields **0 differing paths**. The raw `rules` *array* is not byte-equal — the `update` entry sits at
index 6 live and index 8 in the snapshot — and rule order carries no semantics. A plain list compare
reports "rules differ"; that is exactly how this was first mis-read, so the comparison is declared
explicitly as type-keyed:

| Field | snapshot | live 2026-12-29 |
| --- | --- | --- |
| `bypass_actors` | `[{actor_id: 5, RepositoryRole, always}]` | identical |
| rule types (9) | code_quality, code_scanning, deletion, non_fast_forward, pull_request, required_linear_history, required_signatures, required_status_checks, update | identical |
| `required_approving_review_count` | 0 | 0 |
| `allowed_merge_methods` | `["squash"]` | `["squash"]` |
| `require_code_owner_review` | false | false |
| `strict` | unset | unset |
| required contexts (4) | TruffleHog, Gitleaks, Tracked-Artifact Secret Guard, CC8.1 Record + Gate Fixtures | identical |

Merge instants against that timeline. **#312 merged 2026-12-24T21:19:58Z and eight ruleset versions
postdate it** (22:00:19Z – 23:38:12Z): the `code_scanning` apply-and-revert experiments. GitHub's
history API exposes only `version_id` and a timestamp, never the content of a version, so #312's exact
configuration is **not recoverable from repo-side data**. `changes/CHG-org-protect-main-drop-codeql.md`
records those experiments as reverted with verified restoration ("Net estate effect zero"), which makes
same-content likely — that is an inference from a neighbour's record, not a measurement.
#313, #319–#323 merged 2026-12-25T20:23:21Z–21:09:26Z and #359/#360 merged 2026-12-29: **zero ruleset versions postdate any of those eight**, which all therefore sit on the identical final
version `64536539`.

So #319 refused a plain squash and #360 accepted one, with **no repo-side ruleset change in between**.
The refusal on 2026-10-31 (#117, and #125/#127 the same day) is *not* comparable: `protect-main` then
required eleven contexts including three emitted by jobs that no longer exist (`tfsec Security Scan`,
`Qodana Code Quality`, `Status check timeout`) with `require_code_owner_review` active — a genuinely
unsatisfiable set that no longer describes this repository.

**The variance is unexplained, and four candidate explanations were tested and killed on 2026-12-30.**

- *Ruleset drift* — **not it**: zero versions postdate either merge (timeline above).
- *Classic protection's required contexts* — **absent**: `/branches/main/protection` returns only
  `allow_deletions`, `allow_force_pushes`, `allow_fork_syncing`, `block_creations`, `enforce_admins`,
  `lock_branch`, `required_conversation_resolution`, `required_linear_history`, `required_signatures`.
  There is **no `required_status_checks` key** and its sub-endpoint answers 404 "Required status checks
  not enabled", so a stale-context list cannot separate #319 from #360. (This is why a
  ruleset-bypass-exempts-classic argument also fails: classic imposes no check requirement here.)
- *`required_signatures`* — **not it**: every commit on all nine PRs reports
  `verification.verified = true`.
- *`required_linear_history`* — **not it**: zero merge commits in any PR's commit list.

Remaining candidates that no repo-side artifact can separate: the non-versioned state of classic
protection at the instant of each attempt (GitHub keeps no history for it), per-PR mergeability
recomputation timing — `mergeable_state` is lazily computed, a fact this repository already
documents, and #319's own record calls the block "unresolved"), or a GitHub-side behaviour change.
Naming the claim false would be as unsupported as naming it true.

## 5. The real defect this exposes

Not a wrong verdict — an **untested** one. Six of these records state the privileged method without
recording whether the least-privilege method was attempted, and the seventh — #312 — states no method at
all, which is worse: not even the action under review is on the record. Two did record a control (#319 in
session notes only, #117/#125/#127 properly in the CHANGELOG, with the refusal quoted verbatim and the
PR's post-refusal state read back). The six December override comments record none. The 2026-12-24
CHANGELOG row then generalized a single untested observation into a standing rule ("every merge needs its
own dated override record") — a rule that, on today's evidence, may be unnecessary most of the time and
cannot be applied without a fresh control.

Two further asymmetries, measured 2026-12-30:

- **`reviews = 0` on all nine PRs** (`/pulls/N/reviews`; positive control — the same token returns
  `1 review, GoodWay4You:APPROVED` for hub PR #68, so the zeros are measurements, not an API failure).
  `IterVitae` was *requested* on #312 and #313 and never responded; nothing was requested on the other
  seven. No approving review ever gated any of these merges, consistent with
  `required_approving_review_count = 0`. The four-eyes control these records exist to protect was never
  technically in the merge path: each record authorises a **policy** exception, not a gate refusal.
- **#319's override comment (8075635585) postdates its own merge by 37 s** (comment `2026-12-25T20:23:58Z`
  vs `merged_at 2026-12-25T20:23:21Z`). It is the only one of the seven December records that does; the
  other six precede their merges by 3–20 s. This weakens the "record before merging" convention
  that ADR-012's row states as settled.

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
| #312 | 2026-12-24T21:19:58Z | **not recorded** | no | **No artifact states the command run.** Its comment undertakes that an `--admin` merge "is not done" and that the PR is "not merged by its author"; REST shows the author merged 9 min later with 0 reviews, as squash `5e68c18` (single parent) — the undertaking was not kept, and the printed `--merge` was unusable under squash-only. `CHANGELOG.md:43` asserts "merged via `--admin`" with no primary source behind it. Availability inference already withdrawn by that record's section 8.1. |
| #313 | 2026-12-25T20:30:02Z | yes | no | **Untested.** |
| #319 | 2026-12-25T20:23:21Z | yes | yes, in the negative | **Bypass WAS required as observed**: plain `--squash` refused. Control not committed to the record — a documentation gap, corrected here. Its override comment was posted **37 s after** the merge (section 5). |
| #320 | 2026-12-25T20:28:31Z | yes | no | **Untested.** |
| #321 | 2026-12-25T20:57:20Z | yes | no | **Untested.** |
| #322 | 2026-12-25T21:05:08Z | yes | no | **Untested.** |
| #323 | 2026-12-25T21:09:26Z | yes | no | **Untested.** |
| #359 | 2026-12-29T20:38:59Z | recorded as yes | no | **Untested.** Record left unedited; see JOL-ERRATUM-20261229-01. |
| #360 | 2026-12-29T23:30:56Z | **no** | yes, in the negative | **Not required. Measured.** |

"Untested" is not "unnecessary". **Seven of the nine rows establish nothing either way** — #313,
#320, #321, #322, #323 and #359 never ran the least-privilege control at all, and #312 does not record the
command that was run — so its flag usage is unknown, not absent. Any of those seven may have landed
without the flag; the estate simply does not know. That absence is the finding. Only two rows are
measured: #319 (flag required, as observed) and #360 (flag not required).

## 9. Verification of this record

Each value was read on 2026-12-29 immediately before this file was written, not carried from memory or
from the records quoted above: ruleset `18809087` (`enforcement=active`, `updated_at`
2026-12-25T01:38:12+02:00 = 2026-12-24T23:38:12Z) and its 14-entry history; the committed snapshot
`docs/compliance/evidence/protect-main-ruleset-pre-change-20261224.json` diffed by rule type against
live (0 differing paths; only the rule array's order differs); classic protection (`enforce_admins=true`, `required_signatures=true`,
`required_linear_history=true`, `required_conversation_resolution=false`,
`has_review_block=false`); REST `pulls/N` for merged state of #312, #313, #319-#323, #359, #360;
GraphQL `viewerCanMergeAsAdmin=false` on #357 and #360; `collaborators/JourneyOfLife/permission = admin`;
and `orgs/journeyoflife-org/audit-log` **HTTP 404**, so no platform-side record of a role or
protection change is obtainable from this token and section 4's variance stays open rather than being
papered over. Re-verified on 2026-12-30, when this PR was reviewed: `/pulls/N` for all nine PRs (every `merged_at`, `merged_by`, head and merge SHA in section 8 matched); `/pulls/N/commits` (merge-commit and signature scan); `/pulls/N/reviews` (all zero, positive control above); `/rulesets/18809087/history` (14 `version_id` + timestamp pairs, UTC-normalised: 8 postdate #312's merge, 0 postdate #319's or #360's); `/branches/main/protection` (key list, no `required_status_checks`; its sub-endpoint answers 404); and the type-keyed snapshot diff. Also measured: `IterVitae` holds `permission = read` here today — whether it could have approved on 2026-12-24 is not recoverable from repo-side data and is not asserted.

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

## 12. Pre-merge revision history

This record was opened as PR #361 on 2026-12-29 and re-checked before merging. Five statements in the
first version did not survive that check. They are corrected **in place**, and quoted here, rather than
left standing with an erratum attached: the record had not yet landed on `main`, and shipping a known false
sentence into `docs/compliance/evidence/` to preserve the appearance of append-only discipline would put
the form above the function. The append-only rule continues to apply to every record this file amends.

1. Section 4 read *"Field-for-field, today's live ruleset equals the committed 2026-12-24 snapshot."* Overstated:
   the rule **array order** differs (`update` at index 8 in the snapshot, index 6 live); compared by rule
   type the content is identical (0 differing paths).
2. Section 4 read *"#312 merged … before the last ruleset edit, so its configuration is not even the
   snapshotted one, and no claim about it can be made from today's read."* **Wrong reasoning.** Eight versions
   postdate #312's merge, but they are the apply-and-revert experiments recorded as net-zero. The real limit
   is evidentiary: the history API returns no per-version content, so #312's configuration is unrecoverable.
3. Section 8 read *"#312 — Admin flag used: yes (`--admin`)"*. **Unsupported, and partly contradicted** by the
   #312 comment's own "It is not done" / "not merged by its author". The assertion traced back to a
   `CHANGELOG.md:43` paraphrase and to ADR-012 inferring flags from `merged_by` — the flags-from-identity
   fallacy this record's section 5 names.
4. Section 8's #319 row omitted that its override comment postdates the merge it authorises.
5. The accompanying `CHANGELOG.md` row repeated both withdrawn phrases — "field-for-field" and the grouping of
   #312 with "never ran the control at all". Corrected in the same commit as this section, since that row is
   part of this unmerged PR and is not yet on `main`.

Nothing was removed that the conclusion depended on. The #319/#360 invariance now rests on the version
timeline (zero versions after either merge) instead of on the snapshot file, which is a stronger basis; and
the variance statement gained four tested-and-killed candidates rather than a generic list.
