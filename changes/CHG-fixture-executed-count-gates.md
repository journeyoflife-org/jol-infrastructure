# CHG-fixture-executed-count-gates - every gate fixture now proves its assertions ran

Superseded: nothing. Depends on: `CHG-pve-rotate-vanished-assertion` (#349, which established the
gate shape reused here) and `CHG-gate-fixture-zero-coverage` (#348, whose runner floor this rides under).

Recorded 2026-12-27T15:20:28Z by @JourneyOfLife (agent), workstation `/opt/projects/journeyoflife/repos/jol-infrastructure`.

## 1. Executor role

Platform/on-call engineer role (single operator at present). The agent authored, measured and tested
the change; no human executes anything, because the change touches no host and no deployed script.

## 2. Approver role

Repository owner, approving through the dated owner-override record on the pull request. Approval is
of the change, not of the numbers: the numbers are reproducible by running `make test-gates`.

## 3. Target environment and device list

None. Seventeen shell files under `scripts/maintenance/tests/`, this record, and one `CHANGELOG.md`
row. No host, no service, no inventory entry, no secret reference.

## 4. Maintenance window and duration

No window required: the fixtures read only repository content and run inside throwaway temporary
directories. Whole-suite CI cost stays under two minutes.

## 5. Pre-flight checks

Measured on `ed50d43` before any edit, from a clean worktree, using the invocation CI uses:

- Every fixture exited 0 and **none emitted a bash runtime error**, so this change closes a latent
  hole rather than fixing a live failure. Stated plainly because a record that implies found bugs
  where none existed would misrepresent the estate.
- Each fixture prints one result line per assertion, and those marker counts equal the totals each
  fixture reports (15, 22, 21, 28, 39, 66, 30, 11, 26, 13, 15, 17, 21, 9, 15, 101, 30, 47), so no
  fixture was already under-reporting.
- Two consecutive runs per fixture produced byte-identical output, and every loop in these files
  iterates a list written in the file itself: none iterates a glob, a `find`, or `git ls-files`.
  **This test was not sufficient**, and section 15 records what it missed: repeating a run on the
  same machine proves the count is not random, not that it is portable. Counts that depend on the
  enclosing repository, the user id, or the presence of a device need a different check.
- Three fixtures - `test-pbs01-fresh-derivation.sh`, `test-pbs01-gate4-readstate.sh`,
  `test-pbs01-gate5b.sh` - define `pass()` as a bare `printf` that **never increments anything**.
  Their summaries read `ALL PASS` / `ALL FIXTURE CHECKS PASSED` with no number at all: 13, 17 and
  21 assertions executed with zero counted evidence in either direction.

## 6. Apply steps

One uniform block appended immediately before each fixture's summary line, using the counter names
and the measured total that file actually uses:

```bash
EXPECTED_ASSERTIONS=15
executed=$((PASS + FAIL))
if (( executed != EXPECTED_ASSERTIONS )); then
    printf '  FAIL  vanished-assertion: %d of %d assertions executed (pass=%d fail=%d)\n' "$executed" "$EXPECTED_ASSERTIONS" "$PASS" "$FAIL"
    FAIL=$((FAIL + 1))
fi
printf 'assertions: %d/%d executed\n' "$executed" "$EXPECTED_ASSERTIONS"
```

For the three counter-less fixtures, additionally: `PASS=0` beside `FAIL=0`, and `pass()`
increments before it prints, so their tally becomes real. Nothing else changed - no assertion was
added, removed, reordered or re-expressed, and no `&&`/`||` chain was rewritten.

## 7. Verification and success criteria

- All 18 fixtures exit 0 and print `assertions: N/N executed`.
- `make test-gates` reports `coverage: 18 fixture(s) matched, floor 16` and `ran=18 fixture(s); failures: none`.
- Forced-fire: raising each `EXPECTED_ASSERTIONS` by one in place turns that fixture red with the
  real numbers, 18 of 18.
- Injection: replacing one live assertion argument with an invalid expansion, as #349 documented.
- `shellcheck -S style` clean on all 18; `check-changelog-table.py`, `check-record-stamps.py --git`
  and `check-doc-claims.py` pass.

## 8. Stop conditions

- A fixture whose count could not be reproduced across two runs was to be left un-gated rather than
  given a guessed number. None needed this.
- If `make test-gates` matched fewer than 18 fixtures, stop: the suite moved underneath.
- If a count differed between environments, the gate had to carry every measured value or the
  fixture stayed un-gated. Two files do now: section 11 (user id) and section 15 (live worktrees).
  This condition was written before the fact and was exercised for real by the first CI run.

## 9. Recovery path

`git revert` of the single squash commit. No deployed script references these fixtures, so recovery
involves no host action and no restore; Git history is the backup.

## 10. Rollback owner and deadline

Rollback owner: the same platform/on-call role that applied it. Deadline: none. Nothing downstream
consumes these counts, and a false RED here blocks only `make test-gates`, which is itself the
signal to raise the number deliberately.

## 11. The defect, and how it is worse than the one #349 fixed

An expansion error inside an assertion does not merely drop that assertion. Bash prints the error,
skips the command, and **carries on**. An assertion written `cmd && ok "..." || bad "..."` runs
neither branch; and because the print and the increment are skipped together, the reported tally
stays internally consistent, `FAIL` stays 0, and the exit status stays 0. When the error is inside a
shared helper such as `check()`, *every* call to it runs neither branch while the script still
reaches its summary and prints a normal-looking result.

Measured on the unpatched files: one injected invalid expansion per fixture, "lost" being assertions
that stopped executing while the fixture still exited 0.

| Fixture | Gated at | Ran after injection | Silently lost |
| --- | --- | --- | --- |
| `test-backup-timer-units.sh` | 15 | 1 | -14 |
| `test-doc-claims.sh` | 22 | 7 | -15 |
| `test-fleet-health-pull-count.sh` | 21 | 15 | -6 |
| `test-fleet-health-timer-unit.sh` | 28 | 1 | -27 |
| `test-gate-coverage.sh` | 39 | 1 | -38 |
| `test-home-migration.sh` | 66 | 62 | -4 |
| `test-hv02-alert-rules.sh` | 30 | 18 | -12 |
| `test-hv02-erase-proof.sh` | 11 | 1 | -10 |
| `test-installer-guard.sh` | 26 | 1 | -25 |
| `test-pbs01-fresh-derivation.sh` | 13 | 1 | -12 |
| `test-pbs01-gate3.sh` | 15 | 7 | -8 |
| `test-pbs01-gate4-readstate.sh` | 17 | 1 | -16 |
| `test-pbs01-gate5b.sh` | 21 | 1 | -20 |
| `test-pve-rotate-verify.sh` | 15 | 9 | -6 |
| `test-workstation-capacity.sh` | 101 | 38 | -63 |
| `test-worktree-fence.sh` | 30 | 1 | -29 |
| `test-write-bench.sh` | 47 | 1 | -46 |

`test-home-migration.sh` printed `migration fixtures: 4 passed, 0 failed` and exited 0 with 62 of 66
assertions unexecuted; `test-fleet-health-pull-count.sh` printed `6 passed, 0 failed` having lost 15
of 21. The runner's `ran=18` and `failures: none` cannot see this, nor can any check on exit status:
the surviving counts add up. #349 caught one lost assertion in one fixture; the identical mechanism
here silently removed most of a suite.

`test-home-migration.sh` is the largest collapse in the table. Across the 17 files gated here, 526 assertions are
now counted, and every one of them is covered by an expectation that fails loudly when a check stops
executing.

`test-workstation-capacity.sh` and `test-worktree-fence.sh` are the fixtures whose count is
machine-dependent; the fence case is documented in section 15, which is how it was found.

Before section 15, the text below said `test-workstation-capacity.sh` was the *only* one. That was
wrong, and the pull request's first CI run proved it. Its gate6 case
makes a directory mode 000; root bypasses that check, so three assertions (a text match, an absence
check and a CRITICAL count) collapse into one `NOT EXERCISED` report. Its gate therefore carries
101 unprivileged and 99 as root. **101 was measured; 99 is derived** from the three-to-one collapse
at lines 434 to 442 and was not measured, because no root run was performed. The derivation is
written into the file next to the number.

## 12. Defects in this change's own first version, disclosed

Both were bugs in the guard, and both sat in the branch that runs *only* when the guard fires - the
same unexecuted-code failure this record exists to close.

1. The generated increment line read `FAIL=$((` with literal braces around the variable name, because
   the generator nested brace escaping incorrectly, so the arithmetic was invalid. The repository's
   `shellcheck` pre-commit hook caught this and refused the commit (SC1073).
2. The generated message passed the counter *names* as strings where the `%d` conversions needed
   their values; a `$` was dropped. shellcheck cannot see it, because the syntax is legal: it would
   surface only as `printf: invalid number`, in the failure path, which a green run never reaches.
   The forced-fire test caught it, precisely because that test asserts on the rendered digits rather
   than only on a non-zero exit code.

## 13. What this does not close

- A fixture that exits or returns before reaching the gate still reports nothing. Each gate sits at
  the end of its file, as #349's does.
- Replacing a real assertion with one that always passes preserves the count and loses the check.
  Only review guards that.
- `EXPECTED_ASSERTIONS` can be bumped carelessly to get green. The message names the file and both
  counts, so the change is deliberate and visible in the diff.
- **Runtime errors on stderr are still discarded by the runner.** The cheapest general control for
  this class is for `make test-gates` to capture each fixture's stderr and fail on any
  `bad substitution`, `command not found` or `integer expression expected` line. That is a Makefile
  change which reaches every PR through `main`, so it belongs in its own change, not folded here.
- `test-pbs01-gate10.sh` and `test-home-migration-e2e.sh` exist only in the operator working tree and
  are not on `main`; they were neither gated nor verified, and need landing first.
- No claim is made that these fixtures *test the right things*. This change makes the count of
  assertions hard to lose silently; it does not assess coverage.

## 14. Alternatives rejected

A shared helper sourced by each fixture would delete 17 copies of this block, and was rejected:
`scripts/maintenance/tests/` cannot hold a non-`test-*.sh` file without tripping the stray-file
branch of the #348 zero-coverage guard; a path that resolves wrongly would fail all 18 at once; the
counters are named four different ways (`PASS`/`FAIL`, `pass`/`fail`, `PASS`/`FAILED`, `pass`/`bad`),
so a helper would need namerefs; and each file would still carry its own number. Self-containment
also matches #349, already merged in this shape.

A floor (`executed >= N`) instead of an equality was rejected because equality also catches the loss
of a single assertion, and the determinism measurements in section 5 show equality is safe here.

## 15. The first CI run went red, and the gate was right to do it

The pushed head failed `CC8.1 Record + Gate Fixtures` with `assertions: 28/30 executed` from
`test-worktree-fence.sh`, while the same fixture reported `30/30` locally. Two independent
reproductions on the workstation - a fresh single-worktree clone and a shallow clone - gave the CI
answer, so the difference was the environment, not the runner.

Cause: fixture group 7 runs the detector against the **real repository** and adapts to it.

```bash
LIVE_WT="$(git -C "$REPO" worktree list --porcelain 2>/dev/null | grep -c '^worktree ' || true)"
if (( LIVE_WT < 2 )); then
    ok "live check skipped - only $LIVE_WT worktree(s), no second to compare against"
else
    ...three live assertions...
fi
```

The operator checkout has two live worktrees; a CI checkout and any fresh clone have one. So the
fixture legitimately executes 30 assertions in one environment and 28 in the other. My gate pinned
30, which is a false RED of exactly the kind a good guard must avoid.

The count the CI runner saw (28) and the count the two-worktree checkout saw (30) are both measured,
so the gate now mirrors the fixture's own `LIVE_WT < 2` predicate instead of inventing a floor. Both
figures are re-verified after the change: `30/30` in `/tmp/sweep` (two worktrees) and `28/28` in a
single-worktree clone.

Worth stating plainly, because it cuts both ways: the gate did its job on its first run outside the
machine that authored it, and what it caught was not a vanished assertion but **an assumption in the
gate itself**. The remaining 16 fixtures were re-run in a fresh clone and matched their expectations,
so this was the only environment-dependent count in the suite - on the axes tested.

The dependency predates this change and was already recorded, unlabeled: `docs/compliance/evidence/pbs01-ipmi-hardware-20261112.txt:1134` captured `fence fixtures 30 / 0` on 2026-11-12. That line was true on the machine that produced it and is left as written, per the convention applied to the dated records in `CHG-pve-rotate-vanished-assertion`. What it could not say was which environment produced 30, because nothing in the suite reported the expectation alongside the result. It does now.

## 16. What this change makes harder to do by accident

A fixture that wants to skip work based on ambient state can no longer do it silently: it either
states the alternative count, as the two machine-dependent files now do, or it turns the suite red.
Previously both were invisible - `fence fixtures: 28 passed, 1 failed` is the shape a *correct* run
produces only because the gate names what it saw.
