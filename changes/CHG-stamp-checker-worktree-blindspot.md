# CHG-stamp-checker-worktree-blindspot — rule 2 of the stamp checker did not run inside a git worktree

Record class: CI/governance control correctness. One repo tool is repaired; no host, VM,
storage, switch or backup object is touched, and no production behaviour changes. Written against
`main` at `bf98c3c`. Finding number **F-49** (F-48 is already occupied by
`docs/audit/self-audit-control-effectiveness-20261105.md:548`; `check-doc-claims.py` carries F-47).

## 1. Executor role

Platform engineer (agent-driven, human-reviewed) with write access to
`journeyoflife-org/jol-infrastructure`.

## 2. Approver role

Repository owner. Under the interim single-operator model there is no independent approver;
the owner's instruction to make this fix is the authorisation, and it is recorded in the PR thread.

## 3. Target environment and device list

Repository only:

- `scripts/maintenance/check-record-stamps.py` (378 → 555 lines)
- `CHANGELOG.md` (one ledger row)
- `changes/CHG-stamp-checker-worktree-blindspot.md` (this record)

**Devices: none.** No `pbs01`, `hv01`, `hv02`, `mikrotik` or `prox01` action, read or write. The
checker itself is read-only software: it opens ledger files and runs `git blame`.

## 4. Maintenance window and expected duration

No window required. Nothing in the estate executes this file on a schedule. The only automated
invocation is the local `record-stamps` pre-commit hook, and that runs `--self-test`, never `--git`,
so the changed rule-2 path is not on any commit's critical path beyond the self-test.

## 5. Pre-flight checks (all measured before editing)

| Probe | Command | Result |
| --- | --- | --- |
| Defect reproduced in a fresh worktree | `python3 scripts/maintenance/check-record-stamps.py --git` in `/tmp/stampfix` at `bf98c3c` | **rc=0 `STAMP CHECK PASS (… + commit-bound)`** — a PASS claiming a bound it never evaluated |
| Same commit, plain clone | same command in a clone | rc=1, names `CHANGELOG.md:144 stamp 2026-11-23T14:40:00Z is future of its own commit (2026-11-23T12:26Z)` |
| Both trees identical | `git rev-parse <both>:CHANGELOG.md` | `d3db593a9a3a` in both, so the divergence is not content |
| Single occurrence of the guard | `grep -rn 'isdir' scripts/maintenance/*.py` | one hit, line 204; no other script keeps a `.git`-shape assumption |
| Does CI run this checker? | `grep -rn 'check-record-stamps' .github/ Makefile` | **no**: only `.pre-commit-config.yaml:100`, and that is `--self-test` |
| git supports the replacement call | `git --version` | 2.53.0 (`--absolute-git-dir` exists since 2.13) |
| Finding number free | repo-wide `git grep -oE '\bF-[0-9]+\b'` | max is 48 → this one is F-49 |

## 6. Apply steps

1. Branch `fix/stamp-checker-worktree-blindspot` from `bf98c3c` in a throwaway worktree.
2. Add `git_dir(cwd)`, which asks git for `rev-parse --absolute-git-dir` — one answer for a primary
   checkout, a linked worktree and a submodule — and `git_env()`/`_git()` helpers that strip every
   inherited `GIT_*` pointer before invoking git.
3. Make `commit_times(path, cwd)` **raise** `RuleTwoUnavailable` instead of returning `{}`, because an
   empty map is indistinguishable from "nothing is committed yet".
4. `scan()` takes a `cwd` and returns status `"nogit"` when rule 2 cannot run.
5. `main()` fails closed: with `--git` and no resolvable repository it prints the reason and returns
   **2**; a per-file `"nogit"` produces `STAMP CHECK INCOMPLETE` and 2, outranking both PASS and FAIL.
6. Add `self_test_checkout_shape()` (nine cases) and wire it into `self_test()`. The ninth case is
   the reason the deliberate no-repository scan runs inside `contextlib.redirect_stderr`: the fixture
   must still *produce* its error text, but a passing hook run must not leak the word `ERROR` to the
   operator's terminal, where it would read as a real failure.
7. Document the defect in the module docstring and extend the `Exit:` line with the new code.

No behaviour on the rule-1 path changes: a run without `--git` still returns 0 on the same input.

## 7. Verification and success criteria

| # | Check | Measured |
| --- | --- | --- |
| 1 | `--self-test` green on the fixed file, run **from a linked worktree** | rc=0, 42 case lines, 9 of them F-49, 0 FAIL, **stderr 0 bytes**, 0.12 s |
| 2 | Forced fire A — restore the old `os.path.isdir(".git")` enable test, run from a worktree | **rc=1, 4 F-49 cases FAIL** (clone catch, worktree catch, `nogit` status, `nogit` reason text) |
| 3 | Forced fire B — keep the fix but swallow `RuleTwoUnavailable` into `times = {}` | **rc=1, 1 F-49 case FAIL** (`no repository -> status 'nogit'`) |
| 4 | Shape independence, real files | pre-fix: primary rc=1 / worktree rc=0. fixed: **rc=1 / rc=1 with byte-identical verdict text** |
| 5 | Fail closed outside a repository | `--git` → rc=**2** + explicit ERROR; same dir without `--git` → rc=0 |
| 6 | Hostile inherited `GIT_DIR=/tmp/gdir` (bogus) | rc=1, same verdict as the clean run — the env scrub took effect |
| 7 | `python3 -m py_compile` on the edited file | clean |
| 8 | Surrounding gates | `make test-gates`, `check-changelog-table.py`, `check-doc-claims.py`, and the pre-commit hook set re-run after the edit; results in §13 |
| 9 | A green run emits no `ERROR` string anywhere in its output | 0 occurrences in stdout, 0 bytes on stderr (re-measured after the capture was added) |

Success criterion: case 4 is the load-bearing one. A checker whose answer depends on which
directory shape invoked it cannot be cited as evidence, which is exactly how the false claim in §16
was made.

## 8. Stop conditions

- If either forced-fire mutation leaves `--self-test` green, the new case is vacuous: stop and fix
  the case rather than the claim.
- If the fixed checker's finding count on `main` differs from the pre-fix count when run from the
  **primary** checkout, the refactor changed semantics beyond the enable test: stop.
- If any fixture in `make test-gates` changes verdict, this diff has reached outside its scope.
- If `--self-test` starts depending on network, credentials or the operator's git identity: stop,
  the fixture is not hermetic.

## 9. Recovery path

One `git revert` of the single commit. The checker has no persisted state, no host footprint and no
dependency from other scripts (`grep` shows `check-doc-claims.py` and `check-changelog-table.py`
mention it only in comments), so reverting restores the previous behaviour exactly — including the
blind spot, which is why revert is a fallback and not a plan.

## 10. Rollback owner and deadline

Repository owner. Deadline: any `--git` result produced after this lands that disagrees with a
clone-run of the same commit must be reverted and re-examined before it is cited in evidence.

## 11. The defect, as measured

```python
# scripts/maintenance/check-record-stamps.py:204 (before)
times = commit_times(path) if use_git and os.path.isdir(".git") else {}
```

In a linked worktree `.git` is a **file** (`gitdir: /…/.git/worktrees/<name>`), so `isdir` is false,
`times` is `{}`, no line gets a commit time, and the `elif no in times` branch never runs. Two rules
were advertised, one ran, and the exit line still read `+ commit-bound`. The same is true of a
submodule checkout. The old `commit_times` made it worse: on any git failure it wrote a `WARN` to
stderr and returned `{}`, so even a genuinely broken git invocation degraded to rule-1-only rather
than failing.

The tell, which is how this was diagnosed rather than guessed: `grandfathered=N` exemptions can only
be produced inside the rule-2 branch. The clone answer reported `grandfathered=2`; the worktree
answer reported none.

## 12. What changes for callers

- `--git` outside a repository, or where `git blame` cannot run, is now **exit 2** with a stated
  reason. Previously it looked like a clean pass.
- Every git call strips ambient `GIT_DIR`/`GIT_INDEX_FILE`/`GIT_WORK_TREE`/`GIT_COMMON_DIR` and
  friends, then uses `git -C <cwd>`. pre-commit exports those into hook processes; honouring them
  would have the checker audit the wrong repository.
- Verdicts no longer depend on the caller's checkout shape, so a run from a worktree is citable.
- Rule 1 output is unchanged, including the exemption census.
- The hook's `--self-test` run stays quiet: the text written by the fail-closed path is asserted
  inside the fixture rather than printed, so `ERROR` appears only when something is really broken.

## 13. Enforcement status, stated plainly

This fix hardens a tool that **nothing enforces**. Measured at `bf98c3c`: no `.github/workflows/`
job invokes the checker, `make lint-stamps` does not exist, and the pre-commit hook runs only
`--self-test`. That is finding **F-44**, which remains open and is deliberately not closed here —
wiring a gate into CI is a different change class with a different reviewer and a different failure
mode (it would start failing PRs). What this change removes is the possibility of citing a
worktree-run `--git` as evidence of a commit-bound check.

## 14. Pre-existing debt the repaired rule now surfaces

The violation the fixed checker finds on `main` — `CHANGELOG.md:144`, stamp
`2026-11-23T14:40:00Z`, own commit `2026-11-23T12:26Z` — **predates this change**: it reproduces on
`ed50d43` at line 143, and `git log -L` blames the row to `0ae2b32` (2026-11-23, PR #164/#165). Line numbers here are stated for the commit each was measured at — `bf98c3c` reads 144, and this record's own ledger row moves it to 145 — so cite the stamp value, never the line number.

It is left unfixed, on purpose:

- Correcting it requires the true instant. There is no artifact here that proves one, and inventing a
  timestamp in a SOC 2 CC8.1 ledger is the exact failure this checker hunts. TODO(owner): recover the
  real instant from the 2026-11-23 mikrotik runbook evidence, or relabel the row without a Z suffix.
- Adding it to `STAMP_DEBT_BASELINE` would silence the finding while conceding nothing, and that list
  is documented as **shrink-only**.

So a `--git` run on `main` is red today and stays red after this change. That is the honest state,
not a regression introduced here.

## 15. Not closed by this change

1. CI wiring for the checker (F-44).
2. The 2026-11-23 row above.
3. `stamp-quoted` remains an honour-system exemption; the count is printed every run by design.
4. `DEFAULT_FILES` is a hardcoded eight-path corpus while the hook's `files:` pattern matches every
   `docs/**.md` — the F-44 scope mismatch, untouched.
5. No shell fixture in `scripts/maintenance/tests/` covers this tool. Deliberate:
   `test-gate-coverage.sh` pins the fixture count, and this repair belongs with the checker it tests.

## 16. Disclosures about this change's own making

1. **I am the author of the false claim this fixes.** On PR #350 I recorded "`check-record-stamps.py
   --git` … green" in §5 while having run it in `/tmp/sweep`, a linked worktree. The run was real,
   its rc was real, and its verdict was worthless. Corrected append-only in comment `8128494783` on
   that PR; this record is the durable fix.
2. **My first forced-fire harness was wrong and I did not accept its result.** I reconstructed "the
   old code" by restoring only the enable test while keeping the new raising `commit_times`; from the
   primary checkout the mutant then **crashed** on the non-repository fixture (uncaught
   `RuleTwoUnavailable`), which I had predicted would read green. Reporting that limb as proven would
   have been a fabricated result. I replaced the reconstruction with the real pre-fix file extracted
   by `git show bf98c3c:scripts/maintenance/check-record-stamps.py` and re-measured; §11 quotes the
   original line for exactly that reason.
3. **My first finding-number probe was too narrow.** Restricting `grep` to `changes/` and
   `docs/compliance/` reported F-42 as the maximum; a repo-wide probe found F-48 in use, so this
   finding is F-49.

## 18. Addendum — 2026-12-27, found while implementing the follow-up this record's review asked for

The self-review of #351 reserved F-50 and F-51; implementing them exposed **F-52**, which is larger
than F-49. It does not contradict anything above, but it bounds it: the blame parser required the
optional group-size field that `git blame --line-porcelain` prints only on a group's FIRST line, so
only one line per blame group ever received a commit time — 135 of 261 headers on `CHANGELOG.md` at
`76d26eb`. Consequences for a reader of this record:

- Everything in §7 and §8 was measured through a parser that judged roughly half the stamped lines.
  The clone-versus-worktree conclusions still stand (both shapes agreed, and both were equally blind,
  in a different way); what changes is that rule 2 was weaker than the record implies on *both* sides
  of that comparison.
- The §9 statement that the pre-existing 2026-11-23 row is "deliberately left red" is understated.
  With the parser fixed, `--git` over the default corpus reports **8** violations instead of 1: seven
  pre-existing rows that the group-size bug hid, six of them September back-fill of exactly the class
  `STAMP_DEBT_BASELINE` exists for. They remain red here by choice, not by oversight.
- Fix, evidence and the owner decisions queued by it: `changes/CHG-stamp-rule2-claims.md`, branch
  `fix/stamp-rule2-claims`. This paragraph is the only change to this record; nothing above is edited.
