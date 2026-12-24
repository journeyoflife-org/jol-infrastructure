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
