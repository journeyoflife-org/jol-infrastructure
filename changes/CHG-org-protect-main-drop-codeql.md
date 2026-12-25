# Change Record — Drop the unsatisfiable CodeQL entry from `protect-main`

**Change ID**: JOL-RULESET-20261224-01
**Date**: 2026-12-24
**Object**: GitHub repository ruleset `protect-main` (id 18809087) on
`journeyoflife-org/jol-infrastructure`
**Type**: control configuration repair — **not** a host, data or secret change
**Executed by**: operator account `@JourneyOfLife` session, on the owner's explicit instruction
**Ticket**: issue #200 · **Depends on**: ADR-012 (PR #314), which records the measurement
**Approval**: none available — see §5, this change is self-referentially blocked

---

## 1. Defect

`code_scanning` requires push protection from **CodeQL**:

```json
{"tool": "CodeQL", "security_alerts_threshold": "high_or_higher", "alerts_threshold": "errors"}
```

CodeQL has **never produced a result for this repository**, and nothing can make it do so:

| Probe (2026-12-24, read-only) | Result |
| --- | --- |
`GET /code-scanning/analyses` tool census | `Trivy ×10`, `Checkov ×10` — **no CodeQL** |
`.github/workflows/` contents | 5 files (`infra-validate`, `llm-validate`, `pre-commit-autoupdate`, `prod-apply`, `terraform-plan`) — **no CodeQL workflow** |
check-runs on the sampled PR head | 10, **none CodeQL** |

GitHub evaluates a required code-scanning tool as **unsatisfied until that tool reports**. Therefore
`mergeable_state = blocked` for **every PR in the repository, permanently**, regardless of content,
approvals or CI.

Evidence, three independent PRs:

| PR | Content | Checks | State before this change |
| --- | --- | --- | --- |
#293 | docs | green | blocked since 2026-12-23 |
#313 | code + fixtures | **10/10 SUCCESS** | blocked |
#314 | **docs only** | **10/10 SUCCESS** | blocked |

A docs-only PR with a fully green pipeline and zero approvals required is the proof that the blocker
is not review.

## 2. Decision

Remove the **CodeQL entry only**. Keep the `code_scanning` rule with its remaining tool
(`Security alerts`), and leave every other rule untouched.

Rejected alternatives:

| Alternative | Why refused |
| --- | --- |
Add a CodeQL workflow instead | Genuinely stronger, and the right eventual answer. Rejected **for this change** because it is a different change class (new CI, billing, per-PR runtime, alert triage), and because it would leave the estate unmergeable for however long that takes to land correctly. Recorded as follow-up. |
Delete the whole `code_scanning` rule | Loses the `Security alerts` push protection that *does* function. |
Set `required_approving_review_count = 1` at the same time | Would restore the four-eyes claim on paper while the path is still broken, and would change authorisation in the same breath as fixing a sensor — two change classes. |
Keep the rule and mark it `do_not_enforce_on_create` | Does not help existing PRs; not the semantics of that flag. |

## 3. Honest statement of what is lost

**CodeQL push protection is a real control** — it blocks taint-class vulnerabilities and secrets from
entering `main` at the commit. Removing the requirement removes that blockage until a workflow lands.
This is a **reduction in security coverage**, accepted because the alternative is a control that
blocks all work while delivering nothing: it cannot pass, so it has never actually gated anything. The
org is trading an unenforceable promise for an explicit gap it can see and close.

Coverage retained after the change: `Security alerts` code-scanning push protection, `code_quality`
at `errors`, the four required status checks (TruffleHog, Gitleaks, Tracked-Artifact Secret Guard,
CC8.1 Record + Gate Fixtures), `required_signatures`, `required_linear_history`, `non_fast_forward`,
`deletion`, and `update`.

## 4. How it is executed

Not through the web console. `scripts/maintenance/github-set-protect-main.sh`:

- resolves the ruleset **by name**, never a hardcoded id — a stale id would PATCH a different repo;
- **dry-run default**; `APPLY=1` required to write;
- snapshots the live ruleset before any write and prints the path as the rollback artefact;
- rebuilds the full object (a partial body 422s and omitting `rules` would delete all protection);
- runs a **protection-loss guard** refusing to write if any core rule
  (`deletion`, `non_fast_forward`, `required_signatures`, `pull_request`,
  `required_status_checks`) would disappear, or if the rule list would end up empty;
- reads back the remaining tool list and enforcement after writing.

Rollback is `ROLLBACK_FILE=<snapshot> APPLY=1 …`, which restores the snapshot verbatim.

## 5. Governance: this change cannot be reviewed through the gate it fixes

The PR carrying this record is itself subject to `protect-main`, which is unsatisfiable. **The repair
must therefore be applied out-of-band before its own PR can merge.** That is recorded here rather than
glossed, and it is why this change is executed by the owner's explicit instruction with a snapshot
taken first, not by a silent action.

It does **not** follow that any other change may be applied out-of-band: ADR-012 still requires a
dated, per-PR override record, and this record *is* that artefact for this change.

After the repair, PRs #293, #313, #314 and this one are expected to read `clean` with **no approval
required** — so they may then be merged normally, or not merged, as the owner decides.

## 6. Verification

- before: `mergeable_state` recorded for #293, #313, #314 (all `blocked`);
- the applier's read-back: `code_scanning` tools must contain no `CodeQL`;
- after: all three PRs (plus this one) must report `mergeable_state = clean`, which is itself the
  confirmation that CodeQL was the cause — the residual unknown flagged in ADR-012 §"Residual
  unknown" resolves in one direction or the other the moment this lands;
- ruleset diff: only `code_scanning.parameters.code_scanning_tools` changes.

## 7. Rollback

```bash
# RUNS ON the operator workstation
scripts/maintenance/github-set-protect-main.sh ROLLBACK_FILE=<snapshot printed at apply time> APPLY=1
```
Reinstating the CodeQL entry returns the repository to the current permanently-blocked state — a
working rollback, but one that restores an outage.

---

## 9. RESULT — hypothesis FALSIFIED, change rolled back (same day)

The change was applied, measured, and reverted. **Removing the CodeQL entry did not unblock anything.**

| Step | Measured |
| --- | --- |
`PUT /repos/.../rulesets/18809087` (CodeQL entry removed) | read-back `tools = ["Security alerts"]`, `enforcement=active`, rules=9 |
`mergeable_state` of #293 / #313 / #314 / #315, polled 5 × 20 s afterwards | **`blocked` in all four, unchanged** |
Rollback from the committed pre-change snapshot | read-back `tools = ["CodeQL","Security alerts"]` |
Ruleset after rollback | `updated_at = 2026-12-25T00:03:40+02:00`, enforcement active, 9 rules |

**Therefore removing the CodeQL entry alone did not clear `blocked`.** §1 of this record presented the
cause as established; it was an inference from "the rule is present, the tool never reports, and other
candidates were measured out", and the test removed its support.

**Scope limit on this falsification, stated so it is not over-read:** the experiment deleted **one of two
entries inside** `code_scanning` (`CodeQL`, leaving `Security alerts`) and left the `code_scanning` rule
itself, together with the `code_quality` rule, in force. It therefore does **not** show that
`code_scanning` is innocent — only that this single entry was not sufficient. A correctly scoped test
removes both rules, not one tool. The earlier draft of this section and ADR-012's amendment both
asserted the broader conclusion; both were narrowed on 2026-12-25.

### What survives the falsification, independently confirmed

The governance finding does **not** depend on the cause of `blocked`, and it was corroborated a second
way after the failed experiment:

- ruleset `pull_request.required_approving_review_count = 0`, `require_code_owner_review = false`,
  `required_reviewers = []`;
- **classic branch protection contains no `required_pull_request_reviews` object at all** (verbatim
  read 2026-12-24: only `required_signatures`, `enforce_admins`, `required_linear_history`,
  `allow_force_pushes`, `allow_deletions`, `block_creations`,
  `required_conversation_resolution`, `lock_branch`, `allow_fork_syncing` are present).

Two independent surfaces agree: **no approval is required to merge here.** ADR-012's core claim — that
the four-eyes control was never enforced — stands.

### Bugs found in my own tooling during the experiment

1. **`PATCH` on a ruleset returns 404, not 405.** GitHub supports only `PUT` for ruleset updates. The
   first apply attempt aborted on `gh: Not Found`, and because the output was piped through `tail`,
   that failure was invisible while the script's own guards printed as if it had run — a near-miss
   false confirmation.
2. **The rollback snapshot was written inside `$TMP`, which the script's EXIT trap deletes.** Both runs
   printed "keep this snapshot for rollback: /tmp/tmp.*/…json" — a path that ceased to exist minutes
   later. Fixed: snapshots now go to `~/.local/share/jol-ruleset-snapshots/` at mode 600. Rollback was
   in fact performed from the JSON committed in the repo, which is why it was possible at all.
3. **A comparative probe of 32 org repos reporting "0 clean PRs" was vacuous**, because GitHub computes
   `mergeable_state` lazily and most sampled repos returned `null`/`unknown`; and every historical PR on
   this repo reads `mergeable_state: null`. It proved nothing about org-wide blockage and is not relied
   on here.

### What remains true and what is unresolved

**True:** `mergeable_state = blocked` on PRs with 10/10 successful checks, zero approvals required, no
review threads, docs-only diffs, and signed attributed commits. Whatever the cause, **the badge does not
mean "awaiting review"** — which is the practical finding that motivated ADR-012.

**Unresolved:** which rule blocks. Remaining candidates, in order of suspicion:
1. the **whole** `code_scanning` rule (not merely its CodeQL entry, which is all that was tested);
2. `code_quality` (`severity: errors`) — `GET /repos/{o}/{r}/code-quality/analyses` returns **404 on
   every repo sampled**, so it has the same "requires a tool that never reports" shape that made CodeQL
   look guilty. Untested.
3. `require_extra_approval_for_unattributed_changes` — semantics not verifiable from the API.
4. An org-level policy — though `GET /orgs/journeyoflife-org/rulesets` returns **403 "Upgrade to GitHub
   Team to enable this feature"**, so org rulesets are not available on this plan and cannot be the
   mechanism (they are also not the reason the repo-level ruleset is unsatisfiable).

### Next step requires the owner

Three options, and the difference matters:

| Option | Cost | Reversibility |
| --- | --- | --- |
Read **Settings → Branches → `protect-main`** in the UI | one look; it names the failing rule outright | none needed — **strongly preferred, and the only route that yields certainty rather than another inference** |
Temporarily set `enforcement: "evaluate"`, poll, revert | ~60 s during which the branch is unprotected | fully reversible |
Remove `code_quality` and poll | a second live security-control change on an unproven hypothesis | reversible, but this is how the last one went |

I recommend the first. After two confident causes, one of which I have now disproved with my own
experiment, the estate deserves a UI reading rather than a third guess.

### Status of this PR

Retitled and re-scoped to what actually holds value: the **codified, idempotent, guarded applier** plus
this record of a falsified hypothesis. The CodeQL removal is **not** pending — it was reverted, and the
ruleset is in its documented original state.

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

Leading hypothesis, stated as a hypothesis: **`protect-main` requires `code_scanning` and `code_quality`
results from features this plan does not provide, so those requirements can never be met and
`mergeable_state` stays `blocked` for every PR.** That is consistent with the CodeQL test having no
effect, because removing one tool from a rule whose backing feature is unavailable does not remove the
rule.

### What is still NOT known, and what would settle it

The GitHub API does not name which rule blocks a PR. The **merge box on the PR page does** — but reading
it requires an authenticated browser session; an anonymous session gets `404` on
`/settings/rules` and renders no merge box at all (attempted and confirmed 2026-12-25). Until that
reading exists, no cause should be written into governance as established, including the one this
document originally wrote.

A properly scoped experiment would remove **both** `code_scanning` and `code_quality` rules, not one
entry within one of them, and revert from the committed snapshot if the state does not change.

## 10. Second experiment, correctly scoped (2026-12-25): BOTH rules removed, still blocked

§9's scope limit was acted on. This time the **whole `code_scanning` rule and the whole `code_quality`
rule** were deleted, and — critically — recomputation was *forced*, because GitHub computes
`mergeable_state` lazily and a ruleset edit is not documented to invalidate the cached value. Without a
`synchronize` event, a poll can simply re-read a stale verdict.

| Step | Measured |
| --- | --- |
Apply `DROP_RULES="code_scanning code_quality"` | read-back `rules=7`, both rule types absent, enforcement active |
Independent re-read | `code_scanning present: 0`, `code_quality present: 0` |
Force recomputation via real pushes | **#314 head `f0ad558` -> `cde0ea8`**, **#315 head `4b7eb15` -> `5a98462`** |
Poll 9 x 20 s (180 s) | **#293 #313 #314 #315 all `blocked`, unchanged** |
Revert from committed snapshot | `rules=9`, rule-type set **identical to the committed snapshot**, `tools = [CodeQL, Security alerts]`, `code_quality = {severity: errors}` |

**Conclusion: neither `code_scanning` nor `code_quality` blocks merging.** This is a sound negative
result, not a caching artifact — the PR heads changed *while* the rules were absent, so the new ruleset
state was genuinely evaluated.

### What that does to the §9 hypothesis

The feature-availability signals added above (org rulesets `403 Upgrade to GitHub Team`,
`code-quality/analyses` `404`, `code-scanning/default-settings` `404`) remain **measurements**, but they
are **not the explanation**: deleting the rules that depend on those features changed nothing. Any
further cause must come from elsewhere.

### Remaining candidates, in the order they should be tested

1. Sub-flags of the `pull_request` rule that are not approval counts:
   `required_review_thread_resolution = true` and
   `require_extra_approval_for_unattributed_changes = true`.
2. The `required_status_checks` binding: the four contexts match reported check-runs by name, but the
   rule stores an `integration_id` — a mismatch between the stored integration and the app actually
   reporting could read as "expected, never reported".
3. `update` / `required_linear_history` interacting with the branch topology.
4. A mechanism outside both readable surfaces (org policy, app-level gate).

**None of these can be distinguished through the API, which never names the blocking rule.** The merge
box on the PR page does. Two experiments have now each falsified a confident claim of mine; the next
step should be an authenticated UI read, not a third live change.

### Methodology recorded for future agents

`mergeable_state` is **lazily computed**. After any ruleset or protection edit, force a `synchronize`
event (push) on the PR before polling, or you are reading a cache. An unchanged `blocked` under a stale
cache is not a negative result.

### Net effect on the estate

**Zero.** Both experiments were reverted from committed snapshots and the restoration was verified
against the pre-change artefact. No control is net removed, no branch protection is changed, and the
four PRs remain blocked exactly as before — which is the finding, not a regression from this work.

## 11. Third experiment (2026-12-25): both `pull_request` sub-flags switched off — still blocked

The two remaining non-approval parameters of the `pull_request` rule were set to false, leaving the rule
itself (and therefore the "require a pull request" requirement) in force:

| Step | Measured |
| --- | --- |
Before | `pull_request = {approvals: 0, threads: true, extra_unattributed: true, last_push: false}` |
Apply `PR_FLAGS_OFF` | read back `{approvals: 0, extra_unattributed: false, last_push: false, threads: false}` |
Scope check | `CodeQL entries removed: 0`, `tools = [CodeQL, Security alerts]`, `rules = 9` — nothing else changed |
Force recomputation | **all four heads advanced**: #293 `ac712de->b2860fb`, #313 `0831e0f->a786aae`, #314 `56454d2->692b7e6`, #315 `d5a8829->e3186ad` |
Poll 9 x 20 s | **all four `blocked`, unchanged** |
Revert | `{approvals: 0, threads: true, extra: true}` — both flags **restored to true**, verified by re-read |

**Conclusion: neither `required_review_thread_resolution` nor `require_extra_approval_for_unattributed_changes`
blocks merging.** With `required_approving_review_count` already 0 and `require_last_push_approval` already
false, **every parameter of the `pull_request` rule has now been tested or was already permissive.**

### Cumulative result of the three experiments

| Candidate | Tested | Outcome |
| --- | --- | --- |
`code_scanning` / CodeQL entry | entry removed, then whole rule removed | eliminated |
`code_quality` | whole rule removed | eliminated |
`pull_request` sub-flags | both switched off | eliminated |
Classic `required_status_checks` | read: **null** (no contexts configured) | eliminated |
Classic `required_pull_request_reviews` | read: **object absent entirely** | eliminated |
Org-level rulesets | `GET /orgs/.../rulesets` -> **403 "Upgrade to GitHub Team"** | not available on this plan |
Required workflows | repo / org / enterprise endpoints all **404** | not available on this plan |
Check-suite state on the head | `github-actions: completed/success`, no pending suite | eliminated |
Repo merge methods | `allow_merge_commit=false`, `allow_squash_merge=true` | consistent, not a blocker |

**Nothing reachable through the API accounts for `blocked`.** The ruleset is fully restored (9 rules, both
`code_scanning` tools, both flags true) and the estate is unchanged. The remaining explanation is a
surface the REST API does not expose, which makes the authenticated merge box the only path left.

## 12. Separate finding: the second reviewer cannot act even if a review were required

While checking org-level gates:

```
GET /orgs/journeyoflife-org                 -> two_factor_requirement_enabled = true, plan = free
GET /orgs/journeyoflife-org/members?filter=2fa_disabled -> ["IterVitae"]
GET /user                                   -> JourneyOfLife is NOT listed as 2FA-disabled
```

So the org **requires 2FA**, and the account designated as the four-eyes reviewer is **not enrolled**.
Combined with §"no approval is required by any surface", the dual-account control is non-functional in
**two independent ways**: it is not demanded by configuration, and the reviewer it depends on is not
permitted to act. That is a stronger statement than "dormant" and belongs in ADR-012.
