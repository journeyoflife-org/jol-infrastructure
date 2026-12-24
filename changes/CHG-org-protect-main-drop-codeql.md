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

**Therefore CodeQL was not the cause of `blocked`** — or not the only cause. §1 of this record presented
it as established; it was an inference from "the rule is present, the tool never reports, and other
candidates were measured out", and the decisive test refutes it. The inference was wrong and this
record says so rather than being quietly rewritten.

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
1. `code_quality` (`severity: errors`) — `GET /repos/{o}/{r}/code-quality/analyses` returns **404 on
   every repo sampled**, so this rule has the same "requires a tool that never reports" shape that made
   me suspect CodeQL. Untested.
2. `require_extra_approval_for_unattributed_changes` — semantics not verifiable from the API.
3. An org-level policy outside both surfaces readable here.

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
