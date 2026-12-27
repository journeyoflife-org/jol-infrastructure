# CHG-pve-rotate-vanished-assertion — `test-pve-rotate-order.sh` reported a green run while one assertion executed in neither direction

Superseded: nothing. Depends on: `CHG-gate-fixture-cwd-guard` (#347, which moved this file's
lines and added the cwd/stdin guards referenced below).

Recorded 2026-12-27T14:35:02Z by @JourneyOfLife (agent), workstation `/opt/projects/journeyoflife/repos/jol-infrastructure`.

## 1. Executor role

Platform/on-call engineer role (single operator at present). The agent authored, measured and
tested the change; a human executes nothing here because the change touches no host.

## 2. Approver role

Repository owner. Under the interim single-operator model there is no independent approver, so
the merge carries a dated owner-override comment rather than a review — see §9.

## 3. Target environment and device list

**None.** Scope is one file in `scripts/maintenance/tests/`, which CI executes as a fixture.
No production host, no Proxmox node, no PBS datastore, no switch is read or written by this
change. The fixture itself inspects `scripts/maintenance/pve-rotate-cipassword.sh` as text via
`git show`/path, never against a live credential or a running guest.

## 4. Maintenance window and duration

No window required: repository-only, effective on merge. Estimated apply time 0 minutes beyond
the CI run (roughly 2 minutes observed for the `changelog-guard` job).

## 5. Pre-flight checks

All run on the workstation immediately before authoring; each output is quoted, not assumed.

| Check | Command shape | Result |
| --- | --- | --- |
| `main` tip | `git rev-parse --short origin/main` | `38e6d15` |
| fixture line count on main | `git show origin/main:… \| wc -l` | 105 |
| the offending line | `grep -n 'mismatch reported'` | line 87 |
| other risky expansions in the file | `grep -n '\${'` | 7 lines / 9 occurrences; only line 87 is unexpandable, the rest are legitimate (`${1:-…}`, `${L_SNAP:-none}`) |
| baseline behaviour of main's copy | `bash` the file from repo root | `result: 8 passed, 0 failed`, exit 0, **and** `bad substitution` on stderr |
| shellcheck gate | `shellcheck -x <file>` | rc=0, no SC2015 finding |
| suite baseline | `make test-gates` | `coverage: 18 fixture(s) matched, floor 16`, `ran=18; failures: none` |

## 6. Apply steps

Idempotent, ordered, reversible:

1. Reword the assertion message at line 87 so no dollar-brace appears inside a double-quoted
   string: `(character counts, never the value)`.
2. Insert an executed-assertion gate immediately before the summary print (§12).
3. Add this record and one `CHANGELOG.md` row.

No other assertion was rewritten. The `&&`/`||` chain shape was deliberately left alone (§12,
last paragraph) so that the diff stays one change class.

## 7. Verification and success criteria

| Criterion | Measured |
| --- | --- |
| the recovered assertion actually runs | `assertions: 9/9 executed`, `result: 9 passed, 0 failed`, rc=0 |
| no expansion error remains | `grep -c 'bad substitution'` on the run output = 0 |
| ok/FAIL line counts agree with the summary | 9 ok-lines, 0 FAIL-lines |
| the new gate is not decorative | §13 negative test: rc=1 |
| full suite still green | `make test-gates` → `ran=18; failures: none`, rc=0 |
| lint and governance | `shellcheck -x` rc=0; table, stamp and doc-claim checkers rc=0 |

## 8. Stop conditions

- If the fixed fixture reports anything other than 9/9, stop: an assertion site is being skipped
  for a reason this record has not identified.
- If the negative test fails to go red, stop: the guard is vacuous and must not be merged.
- If any other fixture in the suite turns red, stop and re-measure; this change touches one file.

## 9. Recovery path

`git revert <squash-commit>`. Worst case is a fixture that returns to reporting 8 of 9 checks,
i.e. the pre-existing state; no host is left in an unrecoverable condition because no host is
involved. Merging is gated on a dated owner-override comment posted before the action, since
`journeyoflife-org` has no independent reviewer and ADR-0008 is hub-only.

## 10. Rollback owner and deadline

Rollback owner: repository owner. Deadline: none for safety, but §14's class of defect should be
swept across the remaining fixtures before the next CI-tooling change, not left indefinitely.

## 11. The defect

`test-pve-rotate-order.sh:87` passed a message containing a literal dollar-brace sequence to
`ok()` inside double quotes. Bash treats `${#` as the start of a length expansion, so the word
could not be expanded:

```
scripts/maintenance/tests/test-pve-rotate-order.sh: line 87: mismatch reported with LENGTHS
  only (${#…}, never the value): bad substitution
```

The consequence is larger than a missing line of output. An expansion failure of this kind
aborts the command **before** `ok()` is entered, and it terminates the entire `&&`/`||` list —
so the `|| bad "mismatch-message" …` fallback is skipped as well. Verified against a minimal
reproducer: after the failing line both counters read zero (`pass=0 fail=0`) and the script
continues. The assertion therefore executed **in neither direction**: it could not report
success, and it also could not report failure. The fixture printed `8 passed, 0 failed` and
exited 0, so `make test-gates` was green and CI passed 10/10 on the head that contains it.

What is lost is not a trivial check. The suppressed assertion is the one verifying that the
password-mismatch path reports **lengths only and never the value** — a secret-handling claim
about a script that rotates a VM password. A green suite was certifying it while nothing tested
it.

## 12. The fix

Two edits, both inside the fixture:

1. **Remove the trigger.** The message no longer contains a dollar-brace. Rewording rather than
   escaping was chosen deliberately: `"\${#…}"` does print the intended literal and was verified
   to work, but a backslash that must survive every future edit is a weaker guarantee than
   prose that carries no expansion hazard.
2. **Make the class undetectable-to-pass impossible.** `EXPECTED_ASSERTIONS=9` plus a check that
   `pass + fail` equals it, printed as `assertions: N/M executed`. A vanished assertion now
   produces a FAIL line naming the cause and exit 1. This guards the *consequence* rather than
   the *pattern*, which is the right layer: the dangerous construct is not just this one literal
   but any runtime error inside an assertion, and a static regex for "unexpandable `${`" would
   have to re-implement bash's grammar and would false-positive on the legitimate
   `${L_SNAP:-none}` forms in the same file.

The `&&`/`||` chains were **not** converted to `if`/`then`/`else`. That refactor is a different
change class, it would obscure a one-line correctness fix in ~40 lines of restructuring, and it
would not close this hole by itself: an expansion error inside an `if` body skips that branch
just as completely.

## 13. Evidence

The guard was observed to fail, as this repository's own test convention requires.

| Test | Output | rc |
| --- | --- | --- |
| fixed fixture, run from repo root | `assertions: 9/9 executed` / `result: 9 passed, 0 failed` | 0 |
| main's copy, same invocation | `bad substitution` at line 87 / `result: 8 passed, 0 failed` | **0** — the bug |
| negative test: defect re-injected in place | `FAIL vanished-assertion: 8 of 9 assertions executed (pass=8 fail=0)` / `result: 8 passed, 1 failed` | **1** — the fix works |

The negative test copy was created inside `scripts/maintenance/tests/` under a non-`test-*`
name and deleted afterwards; `git status` shows only the intended modification. Its first
attempt was run from `/tmp` and returned rc=2, which proves nothing — the file under test had
aborted in #347's missing-target guard before reaching any assertion. Recorded because a probe
that fails for an unrelated reason looks identical to a passing one unless the output is read.

## 14. Prior reporting of this finding, and what this change adds

This finding was raised twice before, and the two accounts differ. Re-reading the cited
artifacts rather than trusting memory of them corrected a misattribution in this record's own
first draft, which is recorded here because that draft reached the branch as head `d9586d1` before any PR existed; `d9586d1` is the superseded draft and was replaced under `--force-with-lease` rather than quietly edited away.

| Artifact | What it actually says | Status |
| --- | --- | --- |
| `changes/CHG-gate-fixture-zero-coverage.md` §"Not done here, deliberately" (PR #348's record), and this ledger's `2026-12-27T13:51:34Z` row | "line 67 emits `bad substitution` and **silently skips one assertion**… The suite still reports `8 passed, 0 failed` because the skipped assertion never registered" | The line number was **correct on the file of that date** (line 67 on `d0b44a9`, before #347 merged); on `38e6d15` the site is line 87. "Skips one assertion" **understates** the failure. |
| PR #347 owner-override comment, §5 "Open defect this PR does not fix" (id 8122564103, created 2026-12-27T14:25:23Z) | "bash throws `bad substitution`, **does not run the assertion at all**, does not increment the failure counter, and continues to exit 0… Nine assertions are attempted; only eight are counted" | **Correct**, including the line number. This record does not amend it. |

What §11 adds to both accounts is the **second half of the mechanism**: the expansion abort
terminates the whole `&&`/`||` list, so the `|| bad "mismatch-message"` fallback is skipped
with it. The check was not merely uncounted - it enforced nothing in either direction, and a
counter of `ok` calls alone could never have surfaced it. That is why §12 counts executed
assertions rather than passing ones.

Three dated records still show this fixture at `8 passed` and will read as stale after this
change: `changes/CHG-gate-fixture-cwd-guard.md` §"Two failure modes" (healthy-path cell),
`changes/CHG-pbs01-watchdog-read-state.md` §12 (suite-count list) and
`docs/audit/self-audit-control-effectiveness-20261105.md` (which also marks the file
UNTRACKED, true on 2026-11-05, false since #347). Each was accurate when measured, so none is
rewritten here; the fixture now prints `assertions: 9/9 executed` and `result: 9 passed, 0 failed`.

Follow-up exposed, not performed here: the same `&&`/`||`-aborts-both-branches mechanism applies
to every fixture written in that style. The other 17 files in `scripts/maintenance/tests/` have
not been audited for it in this change; a sweep should either add the same executed-count gate
where it fits or convert those fixtures to a form where a skipped assertion cannot pass
silently.
