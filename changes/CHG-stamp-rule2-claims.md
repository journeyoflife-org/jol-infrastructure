# CHG-stamp-rule2-claims — the commit-bound claim must be a measurement, not a caption

Record for: `scripts/maintenance/check-record-stamps.py` (the CC8.1 stamp gate).
Opened: 2026-12-27. Branch: `fix/stamp-rule2-claims`, base `76d26eb` (the merge of #351).
Executor: `@JourneyOfLife (agent)`. Approver: repository owner. Environment: **repo only** —
no host, VM, storage, switch, backup or credential is touched by this change or needed by it.

## 1. Summary

#351 made rule 2 *run* in every checkout shape. This record covers five defects that were still
inside rule 2 afterwards — four found while implementing the two follow-ups the owner asked for, and
one of them (F-52) turns out to have been silently halving rule 2 since the checker was written on
2026-11-01. All five are the same class as F-49: **the checker reports more than it verified.**

F-52 is the one that matters. `git blame --line-porcelain` prints a header line for **every** line of
the file, but the group-size field — the fourth one — only on a group's **first** line. The parser
required that field, so it learned a commit time for one line per blame group. On `CHANGELOG.md` at
`76d26eb`: 261 headers, 135 matched. Every other line was treated as "not blamed", so rule 2 skipped
its comparison and the run still printed `STAMP CHECK PASS (… + commit-bound)`.

## 2. Findings

| ID | Defect | Class | Reproduced |
| --- | --- | --- | --- |
| F-50 | `--git` printed `+ commit-bound` when `blame` returned **no** commit times (file staged but never committed, or every stamped line edited since) | false claim | rc=0 `PASS … + commit-bound` on a staged-only file, merged #351 |
| F-51 | `STAMP_DEBT_BASELINE` keys were built from the path **as spoken**, so `./CHANGELOG.md` and `CHANGELOG.md` were different files to the checker | inconsistent verdict | 1 finding + `grandfathered=2` vs 3 findings + no grandfathered, same commit |
| F-52 | the blame header regex required the optional group-size field, so only the **first line of each blame group** got a commit time | silent under-check (false PASS) | class-B stamp on line 2 of a one-commit file → `PASS … + commit-bound`; 135 of 261 headers matched on the real ledger |
| F-53 | when blame refused (untracked path), `scan()` returned **empty** finding and exemption lists — rule 1 never ran either, and the file was labelled "no repository" | lost findings + wrong label | new file with a stamp 3 days ahead of now: the bad stamp was never printed |
| F-54 | `scan()` resolved a relative `path` against the **process** cwd for `open()`/`exists()` but against `cwd` for `git -C` | latent trap | relative spellings answered `missing` while the absolute one answered `ok` |

F-50 and F-51 were raised in the author self-review of #351 (comment `8129050740`), which also
reserved the numbers; F-52…F-54 are new. Highest finding number in use across the records on the
remote refs was measured as F-49 before taking these.

## 3. Root cause, in one sentence each

- **F-50** — the PASS line was assembled from `if use_git`, a flag, rather than from what rule 2
  actually bound. A boolean was used where a measurement belonged.
- **F-51** — a *repository coordinate* (the baseline key) was built from a *shell argument*.
- **F-52** — a regex written against one observed blame output shape, not against the documented
  format, and a fixture set that only ever committed single-line files, so every group had exactly
  one line and the optional field was always present. The test data hid the bug for 8 weeks.
- **F-53** — an error path returned the empty result of a rule that had not run, instead of the
  result of the rule that had.
- **F-54** — two path bases in one function.

## 4. What changed

1. `BLAME_HEAD` — a named, compiled pattern with the group-size field optional and a boundary caret
   accepted; `commit_times()` now keys every blamed line (F-52). Uncommitted lines carry the
   all-zero SHA (40 zeros, or 39 behind a caret), so the "is this committed" test is
   `any(c != "0" for c in sha)` rather than an equality against `UNCOMMITTED`.
2. `scan()` returns a 4-tuple `(findings, exemptions, status, (bound, stamped))`. `stamped` counts
   non-exempt `…Z` stamps — each one is an assertion about an instant — and `bound` counts those that
   have a commit time. Status is now `ok`, `missing`, `nogit` or `unbound` (F-50).
3. `scan()` on a blame refusal keeps `times` empty and **still runs rule 1**, then labels the file
   `unbound` when a repository is reachable and `nogit` when it is not (F-53). A file with no
   assertions is not "incomplete" — refusing it would turn the gate red on every stamp-free new
   document.
4. `repo_rel()` normalises the path to a repository-relative POSIX coordinate before the baseline
   lookup; the reported spelling stays as the user typed it (F-51).
5. Relative paths resolve against `cwd`, the same base `git -C` uses (F-54).
6. `main()` prints the ratio instead of the caption: `+ commit-bound for 533 of 533 stamped line(s)`
   on PASS **and** on FAILED, and `STAMP CHECK INCOMPLETE` now names each file and its cause
   (`not in any commit yet` / `no repository reachable for this path`).
7. INCOMPLETE no longer swallows the FAILED count: both lines print, exit stays 2. (This was minor 4
   of the #351 self-review; F-50 makes the two conditions co-occur routinely, so leaving it would
   have shipped a known bad interaction.)

## 5. Evidence — the self-test

`python3 scripts/maintenance/check-record-stamps.py --self-test` from `/tmp/f5051` at this commit:

```
rc=0   ok lines=58   FAIL lines=0   stderr=0 bytes   leftover temp dirs=0
```

42 before this PR (the F-49 set), 16 new case lines: F-50 ×5, F-51 ×3, F-52 ×3, F-53 ×4, reporting ×1.
Three consecutive runs produced identical counts and an empty stderr; no fixture directory survives
the `finally`. The new fixture builds four real repositories with one pinned commit date
(`GIT_*_DATE`, `GIT_CONFIG_GLOBAL=/dev/null`, `GIT_CONFIG_NOSYSTEM=1`, identity passed per call), so
the class-B stamps stay "past relative to now, future relative to their commit" whenever it runs.

Two cases exist specifically to stop the test being vacuous:

- `F-52: the fixture really puts the stamp on a continuation line` — asserts that blame emits a
  3-field header for line 2. If the fixture ever regresses to one line per commit, the case fails
  instead of quietly passing.
- `F-51 anti-vacuity` — asserts, **inside** the baseline patch, that the raw spellings
  (`./LEDGER.md:…`, `/abs/LEDGER.md:…`, `../LEDGER.md:…`) are *not* baseline keys while the
  normalised one is. Otherwise the census agreement could be attributed to the test data.

## 6. Evidence — forced fire

Each mutant is the current file with one fix reverted, run as `--self-test` in the same worktree.

| Mutant | rc | FAILs | Findings named |
| --- | --- | --- | --- |
| F-52 restored (group-size field required) | 1 | 5 | F-50, F-51, F-52 |
| F-50 restored (bare `+ commit-bound`) | 1 | 2 | F-50 |
| F-51 restored (key on the spoken path) | 1 | 1 | F-51 |
| F-53 restored (`return [], [], "nogit"` early) | 1 | 4 | reporting, F-53 |
| F-53 label inverted (untracked → "no repository") | 1 | 1 | F-53 |
| F-54 restored (no path resolution) | 1 | 1 | F-51 |
| over-refusal (`if unavailability:` without the stamp guard) | 1 | 1 | F-53 |
| ordering (INCOMPLETE returns before FAILED prints) | 1 | 3 | F-50, reporting, F-53 |
| **control, unmutated** | **0** | **0** | — |

No mutant produces a green run, and none fires for the wrong reason: each names the finding it
breaks. The F-52 mutant also reddens F-50/F-51 cases, which is expected — with one time per group,
the binding ratio and the census both change.

## 7. Evidence — A/B against the merged #351 file

Same fixtures, same machine, one run; "merged #351" is `git show 24758a4:scripts/maintenance/…`.

| Fixture | merged #351 | this PR |
| --- | --- | --- |
| class-B stamp on a blame continuation line | rc=0 `PASS … + commit-bound` | rc=1, names `LEDGER.md:2 … future of its own commit (2026-11-12T20:0XZ)` |
| stamped line staged but never committed | rc=0 `PASS … + commit-bound` | rc=2 `INCOMPLETE … not in any commit yet` |
| untracked new file, stamp 3 days ahead of now | rc=2, **finding never printed** | rc=2, `ERROR NEW.md:1 … future of now` **and** `STAMP CHECK FAILED: 2 stamp(s)` |
| `CHANGELOG.md` spelled 4 ways | 1 / 3 / 3 / 3 findings, grandfathered only for the bare spelling | 8 / 8 / 8 / 8 findings, `grandfathered=2` in all four |

## 8. Evidence — the real corpus

`--git` over the eight `DEFAULT_FILES`, measured in a fresh single-worktree clone of this commit (so
every line in the corpus is committed and the ratio sits at its maximum):

```
STAMP CHECK FAILED: 8 stamp(s) … + commit-bound for 533 of 533 stamped line(s)
(exempt: grandfathered=2, quoted=5, scheduler=13, superseded=21)
```

Before this PR the same command printed `1 stamp(s)` and no ratio at all. Measured mid-work, with this
PR's ledger row added but still uncommitted, the same corpus read `532 of 533` — the one unbound line
was that new row, which is precisely the F-50 case the checker now names instead of hiding.

The merged #351 reported **1**. The seven extra rows are pre-existing data, not new rules — rule 2
had simply never compared them because they sat on continuation lines:

```
CHANGELOG.md:145 2026-11-23T14:40:00Z  vs commit 2026-11-23T12:26Z   (0ae2b323)  known from #351
CHANGELOG.md:146 2026-11-23T13:50:00Z  vs 2026-11-23T12:26Z          (0ae2b323)  newly visible
CHANGELOG.md:187 2026-09-16T17:50:00Z  vs 2026-09-16T15:16Z          (aa66ae8b)  newly visible
CHANGELOG.md:190 2026-09-16T18:00:00Z  vs 2026-09-16T17:27Z          (35c70861)  newly visible
CHANGELOG.md:192 2026-09-16T18:45:00Z  vs 2026-09-16T18:02Z          (374ff70a)  newly visible
CHANGELOG.md:193 2026-09-16T19:00:00Z  vs 2026-09-16T18:02Z          (374ff70a)  newly visible
CHANGELOG.md:194 2026-09-16T19:30:00Z  vs 2026-09-16T18:02Z          (374ff70a)  newly visible
CHANGELOG.md:195 2026-09-16T20:00:00Z  vs 2026-09-16T18:02Z          (374ff70a)  newly visible
```

Line numbers are as of this commit, i.e. **after** this PR's ledger row was prepended — measured
before that row they were one lower (145, 146, 187, 190, 192-195). The stamps and commits are the
stable identifiers, so cite those, not the numbers.

Six of the seven are September back-fill rows — the exact population `STAMP_DEBT_BASELINE` was
created for ("rows inherited from back-filled September history whose stamp sits ahead of the commit
that carries them"). The baseline holds two entries; measured through the broken parser, whoever
built it could only ever have seen two. **This PR does not add to it**: the list is documented as
shrink-only and growing it is an owner decision, not a way to turn a gate green. `grandfathered=2`
is unchanged here, and the corpus stays red by design.

## 9. Gates run

| Gate | Result |
| --- | --- |
| `make test-gates` | rc=0, `gate summary: ran=18 fixture(s); failures: none` |
| `check-changelog-table.py --self-test` | rc=0 |
| `check-changelog-table.py --git CHANGELOG.md` | rc=0 |
| `check-doc-claims.py` | rc=0; output **byte-identical** to the same run in a pristine `76d26eb` worktree (`diff` → 0 lines), so no debt baseline shifted |
| rule-1-only `check-record-stamps.py` (what the hook and `make lint-stamps` do) | rc=0, text unchanged: `PASS (8 file(s) … exempt: quoted=5, scheduler=13, superseded=21)` |
| `pre-commit` on commit | all hooks pass: TruffleHog, CHANGELOG Table Structure, Record Stamp Integrity (`--self-test`), tracked-artifact secret guard, trailing-whitespace, end-of-file, merge-conflict, private-key, large-file |
| portability | fresh **single-worktree clone** of this commit: rc=0, 58 ok, 0 FAIL, stderr 0 bytes, run twice; **shallow clone** (`--depth 5`, so blame lands on boundary commits): rc=0, 58 ok, 0 FAIL — the boundary-caret branch is exercised, not just tolerated |
| git version | 2.53.0 |

## 10. What callers will see differently

- `--git` runs that used to print `+ commit-bound` now print a **ratio**. Expect ratios below 1 in a
  dirty working tree; that is the honest number, not a regression.
- A run where a stamped file is not committed yet exits **2**, not 0. `main()` already returned 2 for
  `nogit`, so no gate that was green becomes red except where rule 2 genuinely judged nothing.
- Rule 2 now sees ~2× the lines it used to. On this repository that turns 1 reported violation into 8
  (§8). **CI does not run `--git`** (finding F-44, still open), so no pipeline changes colour here;
  but F-44 must not be wired before §12 is decided, or every PR goes red on pre-existing rows.
- `STAMP_DEBT_BASELINE` matching is spelling-independent from now on, so an invocation from a
  subdirectory can no longer invent debt.

## 11. Deliberately not done

- **F-44** (CI runs neither `--git` nor `make lint-stamps`): separate change class, still open.
- **Growing `STAMP_DEBT_BASELINE`** with the six September rows: owner decision, see §12.
- **The `--self-test` skip asymmetry** (minor 3 of the #351 review: with git absent, `--self-test`
  skips and returns 0 while `--git` fails closed). The new fixture repeats the existing skip policy
  rather than inventing a second one; changing it alters hook behaviour on git-less boxes and belongs
  with F-44.
- The imprecise "git too old" sentence (minor 5 of that review), and `DEFAULT_FILES` being a
  hardcoded eight-path corpus (the F-49 record's own §11 item 4).

## 12. Decisions queued for the owner

1. The six September rows (stamps `2026-09-16T17:50/18:00/18:45/19:00/19:30/20:00Z`, at
   `CHANGELOG.md:188,191,193-196` in this commit): grandfather them with a written rationale
   (each records an event whose true instant is evidenced in its own artifact), or correct the stamps
   from those artifacts, or leave `--git` red. Not an agent call — the first grows a shrink-only list,
   the second needs instants I must not invent.
2. `CHANGELOG.md:146`/`:147` (the 2026-11-23 `14:40:00Z` and `13:50:00Z` rows): same shape as the #351 record's open item — the
   true instant of that run is unproven, so they stay red.
3. Merge order: this PR makes the corpus visibly redder. If F-44 is on a board, do it **after** 1.

## 13. Rollback

One `git revert` of the merge commit: the checker returns to claiming `+ commit-bound` unconditionally,
rule 2 goes back to one line per blame group, untracked files lose their rule-1 findings again, and the
grandfathered baseline becomes spelling-sensitive again. No data, no host, no credential is involved,
so reverting cannot strand anything; the two records and the ledger row revert with it.

## 14. Self-disclosures

1. **The corpus ratio is self-referential and my first draft of it was wrong by one.** `CHANGELOG.md`
   is in `DEFAULT_FILES`, so the act of writing a `…Z` stamp into this PR's ledger row adds one line to
   the denominator the record quotes. My first correction of §8 (citing the newly visible November row
   as `2026-11-23T13:50:00Z`) took the ratio from `533 of 533` to `534 of 534` while leaving the text
   saying 533. Caught by re-measuring after the amend, fixed by citing the row as "the 13:50 November
   row" — a quotation should either carry the `stamp-quoted` token or not be written in stamp form at
   all, and the second option keeps the record's numbers stable. Any future edit of a ledger row moves
   this count: it is a measurement of a commit, not a constant.
2. **Two bugs in my own new fixture, both found by running it, not by reading it.** The first draft
   assigned `STAMP_DEBT_BASELINE` without a `global`, so `--self-test` died with `UnboundLocalError`
   (it failed loudly, rc=1, which is the right behaviour for a broken checker but was not a passing
   test); and the anti-vacuity case asserted on the patched baseline *after* the `finally` restored it,
   so it could never have been true. Both corrected; the case now captures its verdict inside the patch.
3. **Scope grew from two findings to five.** The owner asked for F-50 and F-51. F-52/F-53/F-54 were
   found while implementing them, are in the same function and the same class, and shipping F-50 as
   written would have printed a ratio produced by the F-52 parser — i.e. a new accurate-looking claim
   resting on a broken count. Judgement: they cannot be split without leaving a known-false statement
   in the merged tree. If the owner prefers them split, the natural seam is F-52 alone (parser) with
   F-50/F-51/F-53/F-54 after it; the self-test cases are separable by finding prefix.
4. **The minor-4 reporting reorder is included although it was not requested**, because F-50 makes
   INCOMPLETE and FAILED co-occur, and the shipped code returned before printing the finding count.
   Minors 3 and 5 of the #351 review are NOT included (§11).

## 15. Reproduce it

```bash
# Runs on: ubuntu (workstation) — any clone of this branch
[ "$(hostname)" = ubuntu ] || { echo "WRONG HOST: $(hostname)"; exit 1; }
SC=scripts/maintenance/check-record-stamps.py
python3 "$SC" --self-test | tail -3                    # 58 ok, 0 FAIL, rc=0
python3 "$SC" --git CHANGELOG.md | tail -2             # 8 findings, + commit-bound for N of N
git show 24758a4:$SC > /tmp/old.py; python3 /tmp/old.py --git CHANGELOG.md | tail -1   # 1 finding
python3 -c "import re,subprocess;o=subprocess.run(['git','blame','--line-porcelain','--','CHANGELOG.md'],capture_output=True,text=True).stdout;print('headers',len(re.findall(r'(?m)^[0-9a-f]{40} \d+ \d+(?: \d+)?$',o)),'with-4th-field',len(re.findall(r'(?m)^[0-9a-f]{40} \d+ \d+ ',o)))"
```

The last line is the whole of F-52 in one measurement: **261 headers, 135 with the field the old
parser required.**
