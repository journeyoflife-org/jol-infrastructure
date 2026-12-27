# CHG-gate-fixture-zero-coverage — `make test-gates` could not tell an empty suite from a broken one

Record class: CI/governance control hardening. No host is touched by this change; it
alters a Makefile target and adds a fixture. It is written against `main` at `0b3195b`.

## 1. Executor role

Platform engineer (agent-driven, human-reviewed) with write access to
`journeyoflife-org/jol-infrastructure`.

## 2. Approver role

Repository CODEOWNER for `Makefile` and `scripts/maintenance/**`. Squash merge only,
under the standing owner-override convention for this organisation.

## 3. Target environment and device list

| Target | What changes |
| --- | --- |
| `Makefile`, `test-gates` target | guard added before the fixture loop |
| `scripts/maintenance/tests/test-gate-coverage.sh` | new fixture, 39 assertions |
| CI `changelog-guard` job (`infra-validate.yml:67`) | inherits the new behaviour, no workflow edit needed |
| hosts | none |

## 4. Maintenance window and duration

No window required. Merging changes nothing on any host; the effect begins at the next
CI run.

## 5. Pre-flight checks

All measured on `ubuntu` (workstation) in a throwaway worktree off `origin/main`:

1. `make test-gates` on pristine `origin/main` -> `ran=16 fixture(s); failures: none`, rc=0.
2. `git ls-tree origin/main:scripts/maintenance/tests/` -> 16 entries, all matching
   `test-*.sh`, zero strays, zero non-`.sh` files.
3. Bash glob semantics measured directly, not assumed: with `nullglob` unset an unmatched
   pattern expands to **itself**, so the loop takes one iteration and `ran` becomes 1.
4. CI invocation confirmed as `make test-gates` at `infra-validate.yml:67`, job
   `changelog-guard` (display name "CC8.1 Record + Gate Fixtures").
5. `CLASS_B_DEBT` in `check-doc-claims.py` holds **no** Makefile entry (ratcheted away
   2026-11-30), so the Makefile has a zero allowance for permanence claims; the new
   comment text was written to avoid the `PERMANENCE` pattern and re-verified by running
   the live scan.
6. Blast radius: the three open non-dependabot PRs (#347, #346, #328) were each listed
   through the contents API — 16/17/16 matching fixtures, zero strays. None trips a guard.

## 6. Apply steps

1. Add `GATE_MIN_FIXTURES ?= 16` above the target.
2. Rewrite the recipe to resolve the fixture set with `nullglob` into an array **before**
   running anything, then assert three structural preconditions and exit 2 on any of them.
3. Keep the 2026-12-12 anti-fail-fast logic byte-for-byte in behaviour: every fixture runs,
   failures accumulate, exit 1 if any failed.
4. Keep the `--- gate summary: ran=N fixture(s); failures: ... ---` line format unchanged.
5. Add `scripts/maintenance/tests/test-gate-coverage.sh`.
6. Row in `CHANGELOG.md`, stamp from a `date -u` reading at write time.

## 7. Verification and success criteria

- `make test-gates` still exits 0 on the merged tree and prints `coverage: N fixture(s)`.
- `find scripts/ -name '*.sh' -exec shellcheck -x {} +` exits 0 (CI's exact invocation).
- The new fixture passes, and it **observes** each abort branch firing rather than asserting
  the source text only.
- Every previously open PR stays green under the new guard (pre-flight 5.6).

## 8. Stop conditions

- Stop if any open PR turns red; the guard's floor or stray rule was set without surveying
  the tree it will be applied to.
- Stop if `shellcheck -x` reports anything at info severity — this repo's hook rejects it, so
  an info finding is a build failure, not a style note.
- Stop if the fixture cannot demonstrate a FAIL; a guard that has never been observed to
  reject anything is decoration.

## 9. Recovery path

`git revert` the merge commit. The target degrades to its previous behaviour (run what the
glob matches, exit 1 on any failure), which is still a working suite. No host state exists
to recover.

## 10. Rollback owner and deadline

Same CODEOWNER as approval, exercisable until the next CI run proves the target green on
`main`. No time-based deadline because nothing on a host depends on it.

## 11. The defect, as measured

`make test-gates` is the single enforcement point for the whole watchdog fixture suite. The
target itself was unguarded, but **not in the way this author first claimed** — see §14.
Measured behaviour of the pre-change target against an empty `scripts/maintenance/tests/`:

```
GATE FAILURE is reported, but as:
  -> scripts/maintenance/tests/test-*.sh
bash: scripts/maintenance/tests/test-*.sh: No such file or directory
--- gate summary: ran=1 fixture(s); failures: scripts/maintenance/tests/test-*.sh ---
GATE FAILURE(S) above - not a pass
make: *** [Makefile:71: test-gates] Error 1
```

Three distinct weaknesses, only two of which were loud:

1. **Loud but misdiagnosed (empty glob, missing directory).** The run fails, so CI does not
   go green, but it fails as *a fixture that broke*. An operator reading the log cannot
   distinguish "gate 4 regressed" from "the fixture directory was renamed", and the printed
   `ran=1` asserts a count of a fixture that does not exist.
2. **Silent (a `.sh` in the directory that does not match `test-*.sh`).** Renaming a fixture,
   or dropping a shared helper into the suite directory, leaves the target **green** while
   that file never runs. The suite is smaller than it appears and nothing says so.
3. **Silent (partial deletion).** Dropping fixtures from 16 to 1 still prints
   `ran=1 ... failures: none` and exits 0 provided the survivor passes.

## 12. The fix

The fixture set is resolved into an array before anything executes, and three structural
states abort with rc=2 and their own message, each naming what to do about it:

| State | Message | Exit |
| --- | --- | --- |
| directory absent | `GATE ABORT: ... is missing - the fixture suite cannot be measured, so it is not a pass` | 2 |
| glob matches nothing | `GATE ABORT: zero-coverage - ... An empty suite is not a green suite.` | 2 |
| `.sh` outside the glob | `GATE ABORT: N .sh file(s) ... do not match test-*.sh, so the glob skips them: <names>` | 2 |
| count under the floor | `GATE ABORT: only N fixture(s) matched, the floor is GATE_MIN_FIXTURES=16 ...` | 2 |
| a fixture actually failed | `GATE FAILURE(S) above - not a pass` (unchanged) | 1 |

`make` exits 2 for *any* recipe failure, so the abort/failure distinction is carried by the
printed line and by make's own `Error N` suffix, not by `make`'s exit status alone. The
fixture asserts on that suffix, which is the observable part.

`GATE_MIN_FIXTURES` is a **floor, not an expected count**: it is set at today's total so that
adding a fixture never requires an edit, while wholesale deletion does. It is overridable
(`make test-gates GATE_MIN_FIXTURES=3`), and the fixture proves the knob is real.

## 13. Evidence

Sandbox replay of the patched target (all seven states observed, 24/24 probe assertions):

```
A dir absent   -> GATE ABORT ... is missing            Error 2   no "gate summary"
B glob empty   -> GATE ABORT: zero-coverage            Error 2   no "No such file", no ran=
C stray .sh    -> GATE ABORT: 1 .sh file(s) ... gate-helper.sh   Error 2
D 1 of 16      -> GATE ABORT: only 1 fixture(s) matched          Error 2
E 16 passing   -> coverage: 16 ... / ran=16; failures: none      rc 0
F 2 failing    -> failures: test-stub11.sh test-stub3.sh / Error 1, no GATE ABORT
G floor=3      -> coverage: 3 ... floor 3                          rc 0
```

On the merged tree: `make test-gates` -> `coverage: 17 fixture(s) matched, floor 16`,
`ran=17 fixture(s); failures: none`, rc=0. `shellcheck -x` over all of `scripts/` rc=0.
`test-gate-coverage.sh` reports 39 passed, 0 failed, including a transcribed replay of the
pre-change recipe that confirms it produced `ran=1` and a `No such file or directory` line
and offered no zero-coverage diagnosis — so the defect stays testable after the fix lands.

Two self-caught errors during authoring, both fixed before commit rather than shipped:
- the fixture's "healthy path" case was seeded with a deliberately failing stub copied from
  the failure case, so it reported rc=2; the fixture caught its own author, which is the
  intended behaviour of a non-vacuous test.
- a `printf` with no format specifier silently dropped its argument (SC2182) and four
  `SC2016` info findings, which this repo's hook treats as failures, were scoped with a
  commented `shellcheck disable` limited to the Makefile-literal transcription block.

## 14. Retracted premise, and what remains open

The statement made verbally on 2026-12-26 while offering this work — that "a glob that
matched nothing would still exit 0" and that "nothing enforces a non-zero `ran=`" — was
**not measured and is withdrawn**. Measured behaviour is in §11: the empty case already
exited non-zero. It was never written into any merged file or any open PR body, so no
correction is needed on `main` or on #346; the retraction lives here only.

The accurate framing, which is what this change implements: the old target failed **closed
but unintelligibly** on an empty glob, and failed **open** on a stray `.sh` and on partial
deletion. Fixing diagnosis is not the same as fixing a missing gate, and the record should
not claim otherwise.

Not done here, deliberately:
- `test-pve-rotate-order.sh` line 67 emits `bad substitution` and **silently skips one
  assertion** (`${#…}` inside a double-quoted string). The suite still reports
  `8 passed, 0 failed` because the skipped assertion never registered. Real defect, separate
  change class, and that file is already modified by #347 — fixing it here would collide.
- The `$(GREEN)`/`$(NC)` colour variables print as literal `\033[...m` because the recipes use
  `echo` without `-e` (or `${VAR}` expansion). Cosmetic, pre-existing, out of scope.
