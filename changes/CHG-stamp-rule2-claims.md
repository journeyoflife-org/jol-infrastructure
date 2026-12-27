# CHG-stamp-rule2-claims — the commit-bound claim must be a measurement, not a caption

Record for: `scripts/maintenance/check-record-stamps.py` (the CC8.1 stamp gate).
Opened: 2026-12-27. Branch: `fix/stamp-rule2-claims`, base `76d26eb` (the merge of #351).
Executor: `@JourneyOfLife (agent)`. Approver: repository owner. Environment: **repo only** —
no host, VM, storage, switch, backup or credential is touched by this change or needed by it.

## 1. Summary

#351 made rule 2 *run* in every checkout shape. This record covers twelve defects that were still
inside that gate afterwards: five in rule 2's own logic (F-50…F-54, found while implementing the two
follow-ups the owner asked for, F-52 having silently halved rule 2 since it was written), four in the
code this PR had already pushed (F-55…F-58, found by self-reviewing its own head `34f95a4`), two in
the evidence this record presented (F-59, F-60), and one — F-61 — found by carrying out the
portability measurement this record had promised and not yet made. All of them are one class, F-49's
class: **the control reports more than it verified.** F-59 and F-60 are the uncomfortable half of that
sentence — the class is not confined to python, because a change record can print a confident table
that was never measured against the thing it claims to describe. A thirteenth observation, F-62, came out of
the same pass and is **not** fixed here — §11 says why. F-61 is the sharpest of them: the
checker did not skip work, crash or guess, it asked git, git answered, and the answer described a
history that is not the repository's. Measured, it predates this PR — the merged #351 file run in the
same shallow clone prints `STAMP CHECK PASS (8 file(s), … + commit-bound; …)` with rc=0 and zero
findings — but this PR is what dresses that wrong answer in a measured ratio, which is exactly why a
claim in this record had to be executed rather than admired.

F-52 is the one that matters operationally. `git blame --line-porcelain` prints a header line for
**every** line of the file, but the group-size field — the fourth one — only on a group's **first**
line. The parser required a fourth field (the merged pattern is `^([0-9a-f]{40}) \d+ (\d+) `, with
the trailing space doing the requiring), so it learned one commit time per blame group. Measured on
`CHANGELOG.md` in this branch: **262 headers, 136 of them carrying the field the parser demanded**.
Every other line was treated as "not blamed", so rule 2 skipped its comparison and the run still
printed `STAMP CHECK PASS (… + commit-bound)`.

## 2. Findings

| ID | Defect | Class | Reproduced |
| --- | --- | --- | --- |
| F-50 | `--git` printed `+ commit-bound` when `blame` returned **no** commit times (file staged but never committed, or every stamped line edited since) | false claim | rc=0 `PASS … + commit-bound` on a staged-only file, merged #351 |
| F-51 | `STAMP_DEBT_BASELINE` keys were built from the path **as spoken**, so `./CHANGELOG.md` and `CHANGELOG.md` were different files to the checker | inconsistent verdict | 1 finding + `grandfathered=2` vs 3 findings + no grandfathered, same commit |
| F-52 | the blame header regex required the optional group-size field, so only the **first line of each blame group** got a commit time | silent under-check (false PASS) | class-B stamp on line 2 of a one-commit file → `PASS … + commit-bound`; 135 of 261 headers matched on the real ledger |
| F-53 | when blame refused (untracked path), `scan()` returned **empty** finding and exemption lists — rule 1 never ran either, and the file was labelled "no repository" | lost findings + wrong label | new file with a stamp 3 days ahead of now: the bad stamp was never printed |
| F-54 | `scan()` resolved a relative `path` against the **process** cwd for `open()`/`exists()` but against `cwd` for `git -C` | latent trap | relative spellings answered `missing` while the absolute one answered `ok` |
| F-55 | a `--git` target that exists but is not readable text raised straight out of `main()`: a directory gave `IsADirectoryError`, non-UTF-8 bytes gave `UnicodeDecodeError` | crash wearing a verdict | at `34f95a4`, `--git changes` → rc=1, **0 bytes on stdout**, 578 bytes of traceback; `--git bin.dat` → rc=1, 599 bytes. This branch: rc=2, 233 / 251 bytes of stdout, 95 / 123 bytes of stderr, no traceback |
| F-56 | a target that could not be read printed SKIP and was **still counted** in the PASS line (`len(paths)`), so a run that read nothing claimed a pass over one file | false green | at `34f95a4`, `--git does-not-exist.md` → rc=0, `SKIP (not found)` then `STAMP CHECK PASS (1 file(s) … + commit-bound for 0 of 0 stamped line(s))`. This branch: rc=2, `STAMP CHECK INCOMPLETE … not found`, no PASS line |
| F-57 | three different facts — no repository reachable, path not committed, path outside the repository — shared two labels, so a foreign path was called "not in any commit yet" | sends the operator to `git add` for a file that is not in any repository | git answered `fatal: '…/STRAY.md' is outside repository at '/tmp/f5051'`; `34f95a4` printed `STRAY.md: not in any commit yet`; this branch prints `outside this repository, so blame cannot reach it` |
| F-58 | the all-zero-SHA constant was left behind with nothing reading it | dead code, **introduced by this PR's own rewrite** | occurrences of `UNCOMMITTED`: `24758a4` = 2 (definition + use in `commit_times`), `34f95a4` = 1 (definition only, because #352's parser moved to a digit-wise test), branch = 0 |
| F-59 | §9 and §11 of this record, and the review comment posted on #352, name `make lint-stamps` as a caller of the checker | record asserts an unverified fact | `grep -ci stamp Makefile` = **0** targets. The absence is itself documented: `docs/audit/self-audit-control-effectiveness-20261105.md` states "**(c) `make lint-stamps` does not exist in HEAD**", and `changes/CHG-stamp-checker-worktree-blindspot.md:139` says so correctly. Only my new text got it wrong |
| F-60 | three evidence tables in this record did not reproduce against the code they describe | record asserts evidence it never measured | §8 cited lines `145,146,187,190,192-195` for a commit whose live output reads `146,147,188,191,193,194,195,196`; §6 claimed a 5-FAIL forced fire for F-52 — the verbatim merged pattern instead exits rc=1 with **0** FAIL lines (`IndexError: no such group`), and the semantic revert gives 6; §9 claimed a doc-claims diff of 0 lines, measured 2 |
| F-61 | in a shallow clone rule 2 reported a clean, fully-bound verdict computed from a **grafted** history: `git blame` succeeds, attributes the line to the boundary commit, and that commit's committer-time is the instant of the fetch | false green, and this PR's own improvement made it look more verified | one commit, three checkout shapes: fresh full clone rc=1 naming 8 findings, linked worktree byte-identical, `--depth 5` clone of the same object rc=0 `STAMP CHECK PASS (8 file(s) … + commit-bound for 533 of 533 stamped line(s); exempt: quoted=5, scheduler=13, superseded=21)`. `CHANGELOG.md:146` blames to `0ae2b323` committer-time `1795436804` in the full clone, to `ed50d43a` committer-time `1798383598` in the shallow one — 45 days newer, `parents=` empty, **no boundary caret**. The merged #351 file answers rc=0 with 0 findings in the same shallow clone, so the blind spot is inherited |
| F-62 | the `Record Stamp Integrity` hook is filtered to `files: ^(CHANGELOG\.md\|AGENTS\.md\|docs/\.\*\.(md\|txt))$`, so a commit that changes **the checker itself** does not run `--self-test` | a gate that does not run when the gate is edited | observed on this very change: with only `scripts/maintenance/check-record-stamps.py` and this record staged, `pre-commit run` printed `Record Stamp Integrity…(no files to check)Skipped` and `CHANGELOG Table Structure…(no files to check)Skipped`. Reconfirmed on `b295456`, a commit touching only `changes/`: both gates skipped it again. Not fixed here — §11 |

F-50 and F-51 were raised in the author self-review of #351 (comment `8129050740`), which also
reserved the numbers; F-52…F-54 were found while implementing them (highest number in use across the
records on the remote refs measured as F-49 at that point). F-55…F-58 came from self-reviewing the
head this PR had already pushed, and F-59/F-60 from re-running this record's own evidence tables
before asking anyone else to trust them. F-55 and above are taken by this record.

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
- **F-55** — the only failure mode considered for `open()` was *absent*, already handled by the
  `exists()` above it. Present-but-unreadable was left to the interpreter, and an uncaught exception
  exits 1, which is the code a caller reads as "the gate found something".
- **F-56** — the summary counted the *request* (`len(paths)`) instead of the *work* (`scanned`).
  Same original sin as F-50: a boolean or a length standing in for a measurement.
- **F-57** — the label was derived from `git_dir(cwd)`, a fact about the current directory, when the
  discriminating evidence was already sitting in the exception text git had produced.
- **F-58** — a rewrite that replaced how a fact is tested without deleting the old test's name.
- **F-59** — a caller list written from intention ("what the hook and `make lint-stamps` do") instead
  of read from the Makefile. The mistake is in the sentence, not in the code.
- **F-60** — tables written once from an intermediate run, then edited in place as the work moved
  under them. Evidence that is typed rather than pasted goes stale silently.
- **F-61** — "git answered" was read as "git answered truthfully". A graft boundary is a real commit
  with a real committer-time; it is just not the commit that carried the line, and nothing in the
  blame output separates the two. The comment this PR wrote for F-52 asserted the opposite — that a
  boundary commit is recognisable by its caret and its time is therefore usable — and that assertion
  was measured false: the shallow answer carried no caret at all. Pattern-matching blame text is not a
  history-integrity check; asking git `rev-parse --is-shallow-repository` is.

## 4. What changed

1. `BLAME_HEAD` — a named, compiled pattern with the group-size field optional and a boundary caret
   accepted; `commit_times()` now keys every blamed line (F-52). Uncommitted lines carry the
   all-zero SHA (40 zeros, or 39 behind a caret), so the "is this committed" test is
   `any(c != "0" for c in sha)` rather than an equality against `UNCOMMITTED`.
2. `scan()` returns a 4-tuple `(findings, exemptions, status, (bound, stamped))`. `stamped` counts
   non-exempt `…Z` stamps — each one is an assertion about an instant — and `bound` counts those that
   have a commit time. Status is now `ok`, `missing`, `unreadable`, `nogit`, `unbound`, `outside` or
   `shallow` (F-50, F-55, F-57, F-61).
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
8. `scan()` catches `OSError` and `UnicodeDecodeError` around the read, writes one sentence to stderr
   naming the path and the reason, and returns `unreadable` (F-55). `main()` prints
   `SKIP (not a readable text file): path`; under `--git` the file then joins INCOMPLETE and exits 2.
9. A `CAUSES` table holds one sentence per non-ok status, so `main()` cannot re-derive a cause from a
   boolean (F-50's original sin) and cannot invent a git target (F-49's). The PASS line now reports
   `scanned`, the number of files actually read, not the number of arguments spoken (F-56).
10. The blame refusal is classified from git's own words: `outside repository` → `outside`, otherwise
    repository reachable → `unbound`, otherwise `nogit` (F-57). Matching on text is deliberate — it is
    the only evidence that separates two of the three cases, and it is quoted from the child process
    rather than from a guess about the directory.
11. The dead constant is deleted and the comment says where the all-zero SHA is actually detected
    (F-58).
12. The exit-code contract in the module docstring was rewritten to match: an absent or unreadable
    `--git` target is now fail-closed (2), and the rule-1 path that the hook leaves running keeps its
    SKIP-plus-0 behaviour but counts only what it read.
13. `is_shallow()` asks git `rev-parse --is-shallow-repository`, falling back to the presence of a
    `shallow` graft list under `--git-common-dir` for a git too old for the question, and `scan()`
    refuses rule 2 for **every file** of a shallow repository while still running rule 1; `shallow`
    joins the `CAUSES` table and the INCOMPLETE statuses, so the answer is rc=2 naming the graft
    (F-61). The refusal is deliberately per file rather than an early `return 2` in `main()`: an early
    return would abandon rule 1 too, which is the F-53 mistake, and a shallow CI checkout would then
    catch nothing at all. Because it is a repository-level question it is shape-independent the way
    F-49 requires — a linked worktree of a shallow clone is shallow, and the answer comes from the
    common dir, not from the directory in front of the process.

## 5. Evidence — the self-test

`python3 scripts/maintenance/check-record-stamps.py --self-test` from `/tmp/f5051`. The checker has not
changed since `d5654a7`, which is the commit the run below belongs to; the same counts reproduce at
every later head of this branch, because record-only commits cannot touch it:

```
rc=0   ok lines=75   FAIL lines=0   stderr=0 bytes   leftover /tmp/stamp-* = 0
```

Composition, counted by case label in that run: F-49 ×9, F-50 ×5, F-51 ×3, F-52 ×3, F-53 ×4,
F-55 ×4, F-56 ×3, F-57 ×2, F-61 ×8, `reporting` ×1, F-26 ×4, F-27 ×5, and 24 cases whose label carries
no finding id (the original class A/B/exemption table plus the sanity check). The growth is measured at
every step rather than summed — `--self-test` printed **42** ok lines at `76d26eb`, **58** at
`34f95a4`, **67** at `dc99f7a` (the shipped commit's own previous state, re-extracted with `git show` and run
from outside any clone, so the count is the script's and not the tree's) and **75** at `d5654a7` and here,
each run rc=0 with 0 FAIL lines and 0 bytes of stderr.

Three consecutive runs produced byte-identical stdout, zero stderr bytes and zero surviving
`/tmp/stamp-*` directories; no fixture directory survives the `finally`. Every fixture builds real
repositories with pinned commit instants
(`GIT_*_DATE`, `GIT_CONFIG_GLOBAL=/dev/null`, `GIT_CONFIG_NOSYSTEM=1`, identity passed per call), so
the class-B stamps stay "past relative to now, future relative to their commit" whenever it runs.

Two cases exist specifically to stop the test being vacuous:

- `F-52: the fixture really puts the stamp on a continuation line` — asserts that blame emits a
  3-field header for line 2. If the fixture ever regresses to one line per commit, the case fails
  instead of quietly passing.
- `F-51 anti-vacuity` — asserts, **inside** the baseline patch, that the raw spellings
  (`./LEDGER.md:…`, `/abs/LEDGER.md:…`, `../LEDGER.md:…`) are *not* baseline keys while the
  normalised one is. Otherwise the census agreement could be attributed to the test data.
- `F-55 anti-vacuity` — asserts the fixture really is a directory (`os.path.isdir`) and the blob
  really raises `UnicodeDecodeError` when read as UTF-8, through a helper rather than through the
  checker's own code path. Without it, "no traceback" would be provable by a fixture that had quietly
  stopped being unreadable.

## 6. Evidence — forced fire

Each mutant is this branch's file with one fix reverted by an **exact string swap**: the shipped
expression quoted in §4, replaced by the pre-fix expression the same section names. Every mutant is
compiled before use, then run as `--self-test` in the same worktree; five load-bearing swaps are quoted
verbatim in §15. The table below is the harness output pasted, not retyped — that choice is the F-60
correction, and retyping it is what produced the previous revision of this section. A mutant that
does not compile is now reported as such instead of being scored: my first draft of the F-55 swap left
an `except` hanging off an `if`, and the resulting SyntaxError exited 1 with FAIL lines, which reads
exactly like a fired gate.

| Mutant (exact string swap) | rc | FAILs | Findings the FAILs name | shape |
| --- | --- | --- | --- | --- |
| F-49  git_dir blind to worktrees | 1 | 1 | F-49 | clean FAILs |
| F-50  bare '+ commit-bound' | 1 | 2 | F-50 | clean FAILs |
| F-50  no 'unbound' status | 1 | 2 | F-50 | clean FAILs |
| F-51  key on the spoken path | 1 | 1 | F-51 | clean FAILs |
| F-52  group-size field required | 1 | 6 | F-50,F-51,F-52,F-56 | clean FAILs |
| F-53  early return kills rule 1 too | 1 | 4 | F-53,F-57,reporting | clean FAILs |
| F-53  label inverted | 1 | 3 | F-49,F-53,F-57,both ways | clean FAILs |
| F-54  no path resolution | 1 | 1 | F-51 | clean FAILs |
| F-55  unreadable target raises out (pre-fix shape) | 1 | 1 | F-50,F-51,F-52 | clean FAILs |
| F-55  unreadable named as 'not found' | 1 | 3 | F-55 | clean FAILs |
| F-56  PASS counts arguments | 1 | 1 | F-56 | clean FAILs |
| F-56  skips never count | 1 | 4 | F-55,F-56 | clean FAILs |
| F-57  outside repo mislabelled | 1 | 1 | F-57 | clean FAILs |
| F-61  a graft trusted, refusal removed | 1 | 3 | F-61 | clean FAILs |
| F-61  over-refusal, every repository shallow | 1 | 11 | F-49,F-50,F-51,F-52,F-56,F-61,reporting | clean FAILs |
| F-61  the shallow question is never asked | 1 | 4 | F-61,anti-vacuity | clean FAILs |
| **control, unmutated** | **0** | **0** | — | clean |

Four rows have to be read rather than pasted:

- **The F-55 pre-fix row fires for the right family but not through my cases.** The swap reinstates the
  bare `open()`, so `IsADirectoryError` — an `OSError` — is caught by the section's own
  `except (OSError, RuntimeError, SubprocessError)` and the one FAIL line *is* the abort message,
  quoted from the run: `FAIL F-50/F-51/F-52: the claims fixture could not be built ([Errno 21] Is a
  directory: '/tmp/stamp-claims-…/bound/adir')`. That proves the shipped code really did raise and that
  the catch-all is load-bearing, but it is a fixture abort, not a discriminating assertion — the shape
  column says `clean FAILs` only because no traceback escaped. The row below it is the discriminator:
  change the status from `unreadable` to `missing` and exactly the three F-55 cases fail.
- **The F-53 label-inverted row reddens F-49 and F-57 too**, because the inverted expression is the one
  the outside-repo branch falls through to. One swap, three claims broken — expected.
- **The F-61 over-refusal row reddens 11 cases naming six findings**, which is the right behaviour for a
  checker that trusts no history: F-49/F-50/F-51/F-52/F-56 all assert *positive* verdicts measured from
  real clones, and none survive a refusal that fires everywhere.
- **The two discriminating F-61 mutants fail differently.** Deleting the refusal body fails 3 cases;
  making `is_shallow()` return the constant `False` (never asking git) fails 4, including both
  anti-vacuity cases. The second is the one that matters: a fixture that still went green while git was
  never asked would have proved nothing about shallow repositories.

No mutant produces a green run. The **verbatim merged pattern** (`^([0-9a-f]{40}) \d+ (\d+) ` dropped
into this branch unchanged, which is what a reader of the previous revision would have tried, since
that table said "F-52 restored") exits rc=1 with **0 FAIL lines** and `IndexError: no such group`: the
merged pattern has no named groups, so `head.group("sha")` cannot work against the new parser. An rc=1
with no FAIL lines is a crash, not a forced fire — which is why the F-52 row above reverts the pattern
*semantically* (keep the names, require the field) instead.

## 7. Evidence — A/B against the merged #351 file

One run of each file against the same freshly built fixtures on the same machine. "merged #351" is
`git show 24758a4:scripts/maintenance/check-record-stamps.py`. Fixture clock for this run: wall clock
`2026-12-27T21:00Z`, fixture commit `2026-11-12T21:00Z`, class-B stamp `2026-12-02T21:00Z`. The summary
lines quoted in the cells are pasted from that run, with `…` marking a cut inside a sentence.

| Fixture | merged #351 (`24758a4`) | this PR |
| --- | --- | --- |
| class-B stamp on a blame continuation line (2 lines, 1 commit) | rc=0 `STAMP CHECK PASS (1 file(s), every Z-labelled stamp is a real past instant + commit-bound; exempt: none)` — line 2 never compared | rc=1, `ERROR LEDGER.md:2 … future of its own commit`, `STAMP CHECK FAILED: 1 stamp(s) are not verifiable UTC instants + commit-bound for 2 of 2 stamped line(s)` |
| the only stamped line is staged, never committed | rc=0 `PASS … + commit-bound` | rc=2 `STAMP CHECK INCOMPLETE: rule 2 was not verifiable for 1 of 1 file(s) — LEDGER.md: not in any commit yet. …`, no PASS line |
| one committed stamp **plus** one staged stamp (partial binding) | rc=0 `PASS … + commit-bound`, no number | rc=0 `PASS … + commit-bound for 1 of 2 stamped line(s)` — still a pass, deliberately: §11, §12 item 4 |
| untracked file, stamp 3 days ahead of now | rc=2 `STAMP CHECK INCOMPLETE: rule 2 could not run for 1 of 2 file(s); reporting this as a pass would hide…` and **the bad stamp is never printed**, no FAILED line | rc=2: `ERROR NEW.md:1 … future of now`, `STAMP CHECK FAILED: 1 stamp(s) … + commit-bound for 1 of 2`, **and** `STAMP CHECK INCOMPLETE: rule 2 was not verifiable for 1 of 2 file(s) — NEW.md: not in any commit yet. …` |
| the real `CHANGELOG.md` spelled 4 ways (bare, `./`, absolute, `../` from `docs/`) | `1/gf2`, `3/gf-NO`, `3/gf-NO`, `3/gf-NO` | `8/gf2`, `8/gf2`, `8/gf2`, `8/gf2` |
| **F-61:** the real corpus in three checkout shapes of ONE commit — full clone, linked worktree, `--depth 5` clone | shallow: rc=0 `STAMP CHECK PASS (8 file(s) … + commit-bound; exempt: quoted=5, scheduler=13, superseded=21)`, **0 findings** | this limb landed as a correction, so the A/B is against the branch state before it rather than against `24758a4`: same script, same shallow tree — before rc=0 `PASS … + commit-bound for 533 of 533 stamped line(s)`; after rc=2 `STAMP CHECK INCOMPLETE: rule 2 was not verifiable for 8 of 8 file(s) — CHANGELOG.md: in a shallow clone, where blame sees a graft boundary instead of the commit that carried the line, … +4 more`, no PASS. The full clone and the linked worktree are **unaffected**: old vs new `diff` → 0 lines, rc=1 with the same 8 findings, and the two shapes byte-identical to each other |

`N/gfX` means: N finding lines matched the path-agnostic pattern `^ERROR \S*CHANGELOG\.md:`, and
whether the run reported `grandfathered=2`. Three harness traps are recorded here because each nearly
produced a false result: the checker echoes the path **as spoken**, so a counter anchored on
`^ERROR CHANGELOG` scored 0 for three of the four spellings and made the merged file look already fixed;
building the third spelling with `os.path.join(root, "/abs/path")` silently discards the left operand,
which turned cell 3 into a duplicate of cell 1 (it read `1/gf2` until the fixture was corrected to
`3/gf-NO`, the shape the F-51 row describes); and a checkout-shape comparison is only a checkout-shape
comparison if each run happens **inside** its own tree, because the checker takes its corpus from the
process working directory — running both shapes from one shell would have printed the same answer twice
and looked like proof of shape independence.

## 8. Evidence — the real corpus

`--git` with no arguments, i.e. the eight `DEFAULT_FILES`, measured in a fresh single-worktree clone of
`d5654a7`, so every corpus line is committed and the binding ratio sits at its maximum. `CHANGELOG.md`
has not changed on this branch since, and this record is not in `DEFAULT_FILES`, so the later
record-only commits on this branch cannot move these numbers:

```
STAMP CHECK FAILED: 8 stamp(s) are not verifiable UTC instants + commit-bound for 533 of 533 stamped
line(s) (exempt: grandfathered=2, quoted=5, scheduler=13, superseded=21)
```

The merged #351 file, same corpus on the same machine, printed `1 stamp(s)` and no ratio at all. The
seven extra rows are pre-existing data, not new rules — rule 2 had simply never compared them, because
they sat on blame continuation lines:

```
CHANGELOG.md:146 2026-11-23T14:40:00Z  vs commit 2026-11-23T12:26Z  (0ae2b323)  the one #351 could see
CHANGELOG.md:147 2026-11-23T13:50:00Z  vs 2026-11-23T12:26Z         (0ae2b323)  newly visible
CHANGELOG.md:188 2026-09-16T17:50:00Z  vs 2026-09-16T15:16Z         (aa66ae8b)  newly visible
CHANGELOG.md:191 2026-09-16T18:00:00Z  vs 2026-09-16T17:27Z         (35c70861)  newly visible
CHANGELOG.md:193 2026-09-16T18:45:00Z  vs 2026-09-16T18:02Z         (374ff70a)  newly visible
CHANGELOG.md:194 2026-09-16T19:00:00Z  vs 2026-09-16T18:02Z         (374ff70a)  newly visible
CHANGELOG.md:195 2026-09-16T19:30:00Z  vs 2026-09-16T18:02Z         (374ff70a)  newly visible
CHANGELOG.md:196 2026-09-16T20:00:00Z  vs 2026-09-16T18:02Z         (374ff70a)  newly visible
```

These are the numbers this branch prints, **after** this PR's ledger row was prepended. The same eight
stamps read in `git show 76d26eb:CHANGELOG.md` sit at lines `145,146,187,190,192,193,194,195` —
measured by `grep -n "^| <stamp> |"` in both copies, not assumed. The previous revision of this record
printed that second set inside a sentence describing the first, which is F-60's §8 limb: a stale table
plus a claim about which measurement it was. Stamps and commits are the stable identifiers; cite those.

Mid-work, with the ledger row present but still uncommitted, the same command reads
`+ commit-bound for 532 of 533` and names the unbound line — precisely the case the old caption hid
behind `+ commit-bound`. Two self-referential facts worth stating: `CHANGELOG.md` is in
`DEFAULT_FILES`, so editing a ledger row moves the count quoted above; `changes/` is **not** in
`DEFAULT_FILES`, so the stamps written in this record are convention, not gate-enforced.

Six of the seven are September back-fill rows — the exact population `STAMP_DEBT_BASELINE` was
created for ("rows inherited from back-filled September history whose stamp sits ahead of the commit
that carries them"). The baseline holds two entries; measured through the broken parser, whoever
built it could only ever have seen two. **This PR does not add to it**: the list is documented as
shrink-only and growing it is an owner decision, not a way to turn a gate green. `grandfathered=2`
is unchanged here, and the corpus stays red by design.

## 9. Gates run

| Gate | Result |
| --- | --- |
| `--self-test` (×3 consecutive runs) | rc=0, **ok=75, fail=0, skip=0**, stderr 0 bytes, stdout byte-identical across the three runs, `/tmp/stamp-*` left behind = 0 |
| `make test-gates` | rc=0, `gate summary: ran=18 fixture(s); failures: none` |
| `check-changelog-table.py --self-test` / `--git CHANGELOG.md` | rc=0 / rc=0 (`NOTE: 1 grandfathered non-strict stamp(s)`, unchanged) |
| `check-doc-claims.py` | rc=0, debt `A=1 B=8 C=1 D=1`. **Not** byte-identical to the same run in a pristine `76d26eb` clone: measured `diff` = 4 lines, i.e. two changed lines, `B debt CHANGELOG.md: 2 asserted permanence claim(s) at line(s) 155,214` → `… 156,215`. One prepended ledger row shifts every later line; the debt *set* is unchanged, which is the claim that mattered (F-60) |
| rule-1 output, base file vs this file, **same corpus** | rc=0 both, `diff` → **0 lines**. This is the exact text the pre-commit hook prints, and it is unchanged |
| rule-1 output, base file in a pristine `76d26eb` clone vs this file here | differs by **one line number**: the `stamp-quoted` review list reads `CHANGELOG.md:147` there and `:148` here. Not a behaviour change — the ledger row this PR prepended moved the corpus. The previous revision blurred these two comparisons, which is the third limb of F-60 |
| `--git` over the real corpus, three checkout shapes of one commit | fresh full clone: rc=1, 8 findings, `+ commit-bound for 533 of 533 stamped line(s)`, `exempt: grandfathered=2, quoted=5, scheduler=13, superseded=21`. Linked worktree of that clone: **byte-identical output**. `--depth 5` clone of the same commit: **before F-61** rc=0 with 0 findings and `PASS … + commit-bound for 533 of 533`; **with F-61** rc=2, `STAMP CHECK INCOMPLETE: rule 2 was not verifiable for 8 of 8 file(s)` naming the graft on every file and printing no PASS. Old vs new in the two trustworthy shapes: `diff` → 0 lines |
| who actually calls this checker | `.pre-commit-config.yaml` hook `Record Stamp Integrity` runs `--self-test` with `pass_filenames: false`; **`make lint-stamps` does not exist** (`grep -ci stamp Makefile` = 0) — the earlier citation of it was F-59; CI runs neither `--git` nor the checker (F-44, open) |
| `pre-commit` on `d5654a7`, the commit that ships checker, ledger row and record together | rc=0 with every applicable hook **Passed**: TruffleHog, Tracked-Artifact Secret Guard, trim trailing whitespace, fix end of files, check for merge conflicts, detect private key, don't commit to branch, check for added large files, and the two stamp gates **CHANGELOG Table Structure** and **Record Stamp Integrity** (the latter runs `--self-test`, so 75 cases ran inside the commit). Terraform/yaml/shellcheck hooks Skipped — no files to check. **F-62 observed twice in one PR**: with only this record staged in a later amend of the same commit, both stamp gates reported `(no files to check)Skipped`, so the commit that edits the checker can be the commit that never runs it. Third observation, on the published branch: the record-only follow-up commit `b295456`, which exists to repair this very table, printed verbatim `CHANGELOG Table Structure...............................(no files to check)Skipped` and `Record Stamp Integrity..................................(no files to check)Skipped`; every record-only commit since behaves the same way, including the one carrying this line |
| cost | `--self-test`, best of five, same machine: **0.10 s** at `76d26eb`, **0.25 s** at `dc99f7a`, **0.38 s** with the F-61 fixture — the increase is fixtures that build repositories, not scans. Corpus `--git`: 0.43 s → 0.44 s (rule 2 now asks one extra git question per file), rc=1 by design in both cases |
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
- A `--git` target that cannot be read now exits **2** with a sentence. At the pushed head a directory
  gave a traceback with rc=1 — which a caller reading only the exit code cannot distinguish from "the
  gate found a violation" — and an absent name gave rc=0 with a PASS line that had read nothing.
- The count in the PASS line is **files read**, not arguments spoken. Eight paths of which three are
  absent now prints `PASS (5 file(s) …)`: a smaller and correct number. Anything grepping that integer
  will see it change.
- A path outside the repository is described as outside the repository, so the operator is not sent to
  `git add` a file that is in no repository.
- **A shallow checkout of this repository can no longer pass rule 2.** `--git` there exits **2** with
  `rule 2 was not verifiable for N of N file(s) — …: in a shallow clone, where blame sees a graft
  boundary instead of the commit that carried the line`, and rule-1 findings still print above it. This
  is the caller-visible limb of F-61 and it is the one that decides F-44: `actions/checkout@v4` defaults
  to depth 1, and **19 of the 20** `actions/checkout` steps across the five workflow files do not override it — 17 SHA-pinned with an explicit `# v4` comment and 3 literal `@v4`, the only `fetch-depth: 0` being `.github/workflows/infra-validate.yml:80` — so wiring
  `--git` into CI as written would today produce rc=2 rather than the false green it produced before
  this fix (measured: the merged #351 file in a shallow clone printed rc=0 with zero findings).
- **Partial binding still passes.** A file whose stamped lines are partly uncommitted prints
  `+ commit-bound for 1 of 2` and exits 0; only a file where rule 2 bound *nothing* escalates to 2.
  That line is where F-50's fix stops and over-refusal begins, and §5 pins it with a case rather than
  leaving it incidental. Tightening it is an owner call — §12 item 4.

## 11. Deliberately not done

- **F-44** (CI runs neither `--git` nor this checker at all): separate change class, still open. The
  original F-44 wording named `make lint-stamps` as the second caller; there is no such target, which
  is F-59, so the finding is stated here without it.
- **Growing `STAMP_DEBT_BASELINE`** with the six September rows: owner decision, see §12.
- **The `--self-test` skip asymmetry** (minor 3 of the #351 review: with git absent, `--self-test`
  skips and returns 0 while `--git` fails closed). The new fixture repeats the existing skip policy
  rather than inventing a second one; changing it alters hook behaviour on git-less boxes and belongs
  with F-44.
- The imprecise "git too old" sentence (minor 5 of that review), and `DEFAULT_FILES` being a
  hardcoded eight-path corpus (the F-49 record's own §11 item 4).
- **Escalating per unbound *line* instead of per unbound *file*.** The ratio already discloses the
  count, and making every in-flight edit fail-close the gate would train people to reach for
  `--no-verify`, which is a worse control than the gap it closes. §12 item 4.
- **Anything that would exercise the F-55 UTF-8 limb against real data.** `git ls-files --eol` reports
  **0 binary files of 700 tracked paths**, so that half of the fix is proven by fixture only. The
  directory limb is live today — `--git changes` is the argument that hits it.
- **Per-line graft detection.** F-61 refuses the whole repository because the graft list says the
  history is truncated, not which lines it truncates. A finer answer would need blame to be compared
  against `git log` reachability per line, which is a second parser to get wrong, and the coarse refusal
  already turns the false green into a loud rc=2.
- **Making `is_shallow()` fail closed when git answers neither question.** A git older than 2.15 with no
  readable `--git-common-dir` answers `False`, i.e. the checker trusts the history it cannot prove
  complete. Measured irrelevant here (git 2.53.0 answers `--is-shallow-repository`), disclosed because
  it is the one place in this change where an unknown is resolved in the trusting direction.
- **Adding `fetch-depth: 0` to the CI checkout steps.** That is F-44's scope, and this record argues it
  must be part of that change (see §10, §12 item 3), not a follow-up to it.
- **Adding the `lint-stamps` target this record used to cite.** Its absence is F-44's scope, and
  deciding whether the checker should have a make entry point is not this PR's call; here F-59 is
  corrected in prose only.

## 12. Decisions queued for the owner

1. The six September rows (stamps `2026-09-16T17:50/18:00/18:45/19:00/19:30/20:00Z`, at
   `CHANGELOG.md:188,191,193-196`, stable on this branch since `d5654a7`): grandfather them with a written rationale
   (each records an event whose true instant is evidenced in its own artifact), or correct the stamps
   from those artifacts, or leave `--git` red. Not an agent call — the first grows a shrink-only list,
   the second needs instants I must not invent.
2. `CHANGELOG.md:146`/`:147` (the 2026-11-23 `14:40:00Z` and `13:50:00Z` rows): same shape as the #351 record's open item — the
   true instant of that run is unproven, so they stay red.
3. Merge order: this PR makes the corpus visibly redder. If F-44 is on a board, do it **after** 1, and
   with `fetch-depth: 0` on the checkout that runs the gate — F-61 makes a shallow CI checkout exit 2
   rather than pass, which is safe but useless: the depth fix is what turns that red into a signal.
4. Should a file with **some** unbound stamped lines exit 2 as well, or is printing
   `+ commit-bound for 1 of 2` on the PASS line sufficient disclosure? This PR chose the latter (§10,
   §11) because a hook that reddens on every uncommitted edit gets bypassed. If the owner wants the
   stricter rule it is a two-line change plus one case inversion in §5.

## 13. Rollback

One `git revert` of the merge commit returns the checker to: claiming `+ commit-bound` unconditionally,
learning one commit time per blame group, dropping rule-1 findings whenever blame refuses, a
spelling-sensitive grandfathered baseline, a traceback for an unreadable target, a PASS line that counts
arguments instead of files, one label shared by "no repository" and "outside the repository", and trust
in a shallow clone's blame verdict — the last of those is the one an operator is most likely to hit
without noticing, because every CI checkout is shallow. It
also returns this record to the F-59/F-60 text, which is the argument for keeping the corrections in
the same commit rather than a later cleanup pass. No data, no host and no credential is involved, so
reverting cannot strand anything; the two records and the ledger row revert with it. Nothing in the
repository depends on the new behaviour being present: rule 2 is advisory, CI does not call it (F-44),
and §8's eight findings are pre-existing rows that the old parser simply never looked at.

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
3. **Scope grew from two findings to five, then eleven, then twelve closed and one recorded.** The
   owner asked for F-50 and F-51; F-61 came from a deferred measurement and F-62 from running the hook.
   F-52/F-53/F-54 were found while implementing them, in the same function and the same class, and
   shipping F-50 as written would have printed a ratio produced by the F-52 parser — a new
   accurate-looking claim resting on a broken count. F-55…F-58 came from reviewing the head that scope
   had already pushed, and F-59/F-60 from trying to reproduce this record's own tables. Judgement: none
   of them can be split off without leaving a known-false statement in the merged tree. If the owner
   prefers them split, the natural seams are the parser (F-52 alone), then the reporting layer
   (F-50/F-51/F-53/F-54), then the input-handling layer (F-55/F-56/F-57/F-58); the self-test cases are
   separable by finding prefix, and the record's sections map to those seams one to one.
4. **The minor-4 reporting reorder is included although it was not requested**, because F-50 makes
   INCOMPLETE and FAILED co-occur, and the shipped code returned before printing the finding count.
   Minors 3 and 5 of the #351 review are NOT included (§11).
5. **F-59 is my own false statement, twice.** This record cited `make lint-stamps` as a caller in §9 and
   §11, and the review comment I posted on #352 repeated it. `grep -ci stamp Makefile` = 0. The rest of
   the repository already documents the target's absence — see
   `changes/CHG-stamp-checker-worktree-blindspot.md:139` — so the
   error was introduced by *writing prose about a tool instead of running it*. The posted comment is
   edited publicly with a visible note rather than quietly rewritten.
6. **F-60: three of this record's own tables did not reproduce.** §8's line numbers were the
   pre-prepend set presented as the post-prepend set; §6's F-52 row cannot be produced by the swap it
   describes (rc=1 with 0 FAIL lines, `IndexError: no such group`); §9's "byte-identical, diff 0 lines"
   measured 2 lines. Each was corrected by re-running and pasting, not by editing the row — which is
   the actual lesson, and the reason §8 now states both sets.
7. **The byte counts in my posted review (686 / 700) are not what a fresh measurement gives
   (578 / 599).** They came from an invocation with different traceback depth, so they were not wrong so
   much as unquotable. §2 now cites the stable facts — rc=1, zero bytes on stdout, a traceback — and the
   measured sizes from this run. Being patched in the comment.
8. **Five defects in my own evidence harness surfaced during this pass, and each one could have
   produced a false record entry:** (a) `$?` expanded *after* a `$(basename …)` in the same word, so
   every exit code in that block printed 0 and a traceback exit nearly got written up as a clean run;
   (b) the A/B finding counter was anchored on `^ERROR CHANGELOG`, which missed `./`, absolute and `../`
   spellings because the checker echoes the path as spoken — it reported 0 findings for the merged file
   and looked like proof it had already been fixed; (c) `os.path.join(root, "/abs/path")` discards
   `root`, so the absolute spelling silently became a duplicate of the bare one and the F-51 evidence
   disappeared; (d) the first F-55 mutant was syntactically invalid and its rc=1 was nearly recorded as
   a forced fire; (e) I built the wrong fixture for §7 row 2 (mixed binding instead of wholly unbound),
   "disproved" the record, and the record turned out to be right. (a)–(c) are measurement bugs, not
   typos: they fail in the direction of agreement, which is the direction a record must not trust.
9. **A second commit, not an amend.** `34f95a4` is cited by the review comment already posted on #352,
   so rewriting it would break the artifact that references it; nothing public is force-pushed and the
   history shows the correction as a correction. The second commit itself was then **amended** (once per
   verification round, never after a push): `dc99f7a` was never cited by any artifact, so replacing it
   breaks nothing, and the alternative — a third commit whose only job is F-61 — would leave a known
   false green in the branch history that a reviewer of the intermediate state could quote.
10. **F-61 exists because this record refused to write a number it had not measured.** §9 of the revision
   committed as `dc99f7a` carried two rows that said, literally, "filled in after the commit below". That
   is the only reason the shallow clone was ever run. Had §9 been written from the expectation that a
   clone, a worktree and a shallow clone agree — the claim the previous record made and that F-49 exists
   to police — the false green would have merged with a passing evidence table attached to it. Deferred
   measurements are therefore not neutral placeholders; they are the last honest step before a claim.
11. **The F-52 comment in this PR was false and F-61 disproved it.** `34f95a4` shipped the sentence that a
   caret-prefixed SHA marks "a boundary commit (history edge, e.g. a shallow fetch) whose time is real,
   so it is accepted". Two things were wrong: the shallow graft printed no caret, and its time, while
   real, is the wrong commit's. The comment is corrected in place rather than deleted, because a reader
   comparing the shipped pattern needs to know why accepting a caret is still the right call for a
   grafted-but-correctly-detected boundary.
12. **F-62 was found by running the gate, not by auditing it.** The hook output quoted in §9 is the
   evidence: the self-test that proves this checker can fail did not run for the commit that changed it.
   It is left unfixed for the same reason an earlier row of this ledger refused to bundle a Makefile
   change into a fixture change — see §11 — and because changing a `files:` filter alters what every
   commit in the repository runs, which needs its own blast-radius measurement.

13. **A fourth record defect, self-inflicted and shipped: section 9 had its header twice.** At
    `d5654a7` the line `| Gate | Result |` appears on 300 **and** 302; the same file at `34f95a4` and at
    `dc99f7a` has it once (counted per revision with `grep -c '^| Gate | Result |$'`, not remembered).
    Cause: the patcher that rebuilt the section pasted a table carrying its own header into a region
    whose header sat outside the replaced span. Measured, not assumed, that nothing could have caught
    it: `changes/` appears in no hook `files:` filter and in no workflow (grep over
    `.pre-commit-config.yaml` and `.github/workflows/` returns 0 hits), the two stamp gates are bound to
    `CHANGELOG.md`, `AGENTS.md` and `docs/**`, and the config's 18 hook ids include no markdown checker.
    It reached the published PR head and was found only by reading the whole file after the push. That
    is F-60 from the other side: an edited table can break structurally as well as numerically, and no
    rerun of a harness notices. Corrected by a follow-up commit, not an amend, because `d5654a7` is
    already this PR's published head and nothing public gets force-pushed (item 9's rule, applied in the
    other direction). The correcting commit is `b295456`; it touches only `changes/`, and its own `pre-commit` run
    printed `CHANGELOG Table Structure...............................(no files to check)Skipped` and
    `Record Stamp Integrity..................................(no files to check)Skipped` — a second live
    F-62, on the commit whose subject is this record's own integrity. The per-revision counts are
    `1 / 1 / 2 / 1` at `34f95a4` / `dc99f7a` / `d5654a7` / `b295456`. No new F-number: the defect is a typo inside an existing finding's family,
    and minting an id for it would inflate a taxonomy that exists to count control failures.

14. **A fourth stale number, and this one was in the published ledger row: "five of the six
    `actions/checkout@v4` steps".** It appears in §10 and in the CHANGELOG row, and it does not
    reproduce. Walking every `uses: actions/checkout@…` in `.github/workflows/*.yml` and reading
    the `fetch-depth` of the same step gives **20 steps in five files, 19 with no override**, the
    single exception being `fetch-depth: 0` at `infra-validate.yml:80`. The `@v4` half of the
    sentence was defensible — 17 pins carry an explicit `# v4` comment and 3 use the tag — but the
    count was off by more than a factor of three, and I cannot reconstruct the method that produced
    six, so there is no explanation to offer, only the recipe (§15) that produces the new number.
    The consequence is unchanged and directionally the same (a CI checkout is shallow), which is
    exactly how a wrong number survives a review: the claim around it is right.

## 15. Reproduce it

```bash
# Runs on: ubuntu (workstation) — any clone of this branch. No host, no credential, no mutation.
[ "$(hostname)" = ubuntu ] || { echo "WRONG HOST: $(hostname)"; exit 1; }
SC=scripts/maintenance/check-record-stamps.py
python3 "$SC" --self-test > /tmp/st.out 2>/tmp/st.err; echo "rc=$? ok=$(grep -c '^ok' /tmp/st.out) fail=$(grep -c '^FAIL' /tmp/st.out) err=$(wc -c </tmp/st.err)"
python3 "$SC" --git > /tmp/cor.out 2>&1; grep -E '^(ERROR|STAMP CHECK FAILED)' /tmp/cor.out | cut -c1-100
git show 76d26eb:$SC > /tmp/base.py; diff <(python3 /tmp/base.py 2>&1) <(python3 "$SC" 2>&1) >/dev/null \
  && echo "rule-1 output identical to the base file"
git show 34f95a4:$SC > /tmp/head.py                  # F-55/F-56 as shipped at the previous head
python3 /tmp/head.py --git changes >/dev/null 2>/tmp/h1.err; echo "head dir: rc=$? err=$(wc -c </tmp/h1.err)B traceback=$(grep -c '^Traceback' /tmp/h1.err)"
python3 /tmp/head.py --git does-not-exist.md >/tmp/h2.out 2>&1; echo "head absent: rc=$? $(tail -1 /tmp/h2.out | cut -c1-90)"
python3 "$SC" --git does-not-exist.md >/tmp/n2.out 2>&1; echo "branch absent: rc=$? $(tail -1 /tmp/n2.out | cut -c1-90)"
git show 24758a4:$SC > /tmp/old.py; python3 /tmp/old.py --git CHANGELOG.md | tail -1 | cut -c1-60
python3 - <<'PY'                                      # the whole of F-52 in one measurement
import re, subprocess
o = subprocess.run(["git", "blame", "--line-porcelain", "--", "CHANGELOG.md"],
                   capture_output=True, text=True).stdout
print("headers", len(re.findall(r"(?m)^(?:\^)?[0-9a-f]{7,40} \d+ \d+(?: \d+)?$", o)),
      "with-4th-field", len(re.findall(r"(?m)^(?:\^)?[0-9a-f]{7,40} \d+ \d+ \d+$", o)))
PY
```

That last line prints **262 / 136** in this branch and **261 / 135** at `76d26eb`. So 136 of 262 headers
carried the field the shipped parser demanded, and the remaining 126 lines — half the ledger — were
never compared to their own commit at all.

The §7 A/B and §6 mutant batteries build throwaway repositories under `/tmp`. The recipe, because the
harness itself is not committed: one commit dated 45 days ago holding two stamped lines so the second
is a blame *continuation* line; a third line appended and only `git add`-ed; a fourth file left
untracked carrying a stamp three days ahead of now. Run both the `24758a4` copy and this copy at it
with `--git`, with `GIT_CONFIG_GLOBAL=/dev/null`, `GIT_CONFIG_NOSYSTEM=1`, pinned `GIT_*_DATE`, and
every inherited `GIT_DIR`/`GIT_WORK_TREE`/`GIT_INDEX_FILE` variable **removed from the environment** — a
leaked pointer makes the fixture see the outer repository, which is F-49's own trap, and a harness that
falls into it reports green.

The F-61 geometry is reproducible without any harness, because the fixture is committed:

```bash
[ "$(hostname)" = ubuntu ] || { echo "WRONG HOST: $(hostname)"; exit 1; }
python3 - <<'PY'                                      # the shallow refusal, live, in two shapes
import subprocess, tempfile, os, shutil
tmp = tempfile.mkdtemp()
subprocess.run(["git", "clone", "-q", "--no-hardlinks", "file://" + os.getcwd(),
                os.path.join(tmp, "full")], check=True)
subprocess.run(["git", "clone", "-q", "--depth", "5", "--no-hardlinks", "file://" + os.getcwd(),
                os.path.join(tmp, "shallow")], check=True)
for shape in ("full", "shallow"):
    print(shape, "is-shallow =", subprocess.run(
        ["git", "-C", os.path.join(tmp, shape), "rev-parse", "--is-shallow-repository"],
        capture_output=True, text=True).stdout.strip())
    pre = os.path.join(tmp, "pre-f61.py")        # the pre-F-61 checker, from the branch itself
    open(pre, "w").write(subprocess.run(["git", "show",
        "34f95a4:scripts/maintenance/check-record-stamps.py"], capture_output=True, text=True).stdout)
    for script in (pre, "scripts/maintenance/check-record-stamps.py"):
        r = subprocess.run(["python3", script, "--git"], cwd=os.path.join(tmp, shape),
                           capture_output=True, text=True)
        print("  %-22s rc=%d %s" % (script, r.returncode,
              [l for l in r.stdout.splitlines() if l.startswith("STAMP CHECK")][-1][:88]))
shutil.rmtree(tmp)
PY
```

Measured at `cb8bd76`, in a `--depth 5` clone of the branch and a full clone of the same commit.
The row labels are the harness's; running the recipe above prints the same four verdicts with its own
prefixes (verified: extracted verbatim from this file and executed, rc=0):

```
shallow is-shallow = true commits = 5
shallow/head-script rc=2 findings=0  STAMP CHECK INCOMPLETE: rule 2 was not verifiable for 8 of 8 file(s) — CHANGELOG.md: in a shallow cl
shallow-proof[full]   34f95a4-script rc=1 findings=8  STAMP CHECK FAILED: 8 stamp(s) … + commit-bound for 533 of 533 stamped
shallow-proof[shallow] 34f95a4-script rc=0 findings=0  STAMP CHECK PASS (8 file(s), every Z-labelled stamp is a real past instant + commit-bound for 533 of
```

The `full` line is the control: the older script and the newer one agree exactly where the history is
complete, so the shallow difference is attributable to F-61 alone and not to F-55…F-58 riding along in
the same commit. `self-test` at this head: rc=0, ok=75, fail=0, stderr 0 bytes; blob of the checker is
identical in the clone and in the branch (`61c9f6ae…`), which under a squash-only merge policy is the
comparison that matters — ancestry is not evidence of content here.

Five of the §6 swaps verbatim, so the table can be rebuilt without guessing:

| Row | shipped | reverted to |
| --- | --- | --- |
| F-49 | `proc = _git(["rev-parse", "--absolute-git-dir"], cwd)` | `proc = None if not os.path.isdir(os.path.join(cwd, ".git")) else _git([…])` |
| F-52 | `BLAME_HEAD` ending `(?: (?P<count>\d+))?$` | the same pattern with the field required: `(?P<final>\d+) (?P<count>\d+)$` |
| F-55 | `except (OSError, UnicodeDecodeError) as exc:` → `return [], [], "unreadable", (0, 0)` | the bare `with open(…)` (pre-fix shape), or the same return carrying `"missing"` (status-only variant) |
| F-56 | `% (scanned, bound_clause, summary)` | `% (len(paths), bound_clause, summary)` |
| F-61 | `if is_shallow(cwd):` then `times = {}` / `unavailability = "shallow"` | the same guard with `and False` (graft trusted: 3 FAILs), or `if True:` (over-refusal: 11 FAILs), or `is_shallow()` returning `False` without asking git (4 FAILs, both anti-vacuity cases among them) |

The checkout-depth count behind §10, because a count that has no recipe attached is a caption (F-50's
sin, in prose):

```bash
[ "$(hostname)" = ubuntu ] || { echo "WRONG HOST: $(hostname)"; exit 1; }
python3 - <<'PY'
import glob, re
n = un = 0
for f in sorted(glob.glob(".github/workflows/*.yml") + glob.glob(".github/workflows/*.yaml")):
    t = open(f, encoding="utf-8").read()
    for m in re.finditer(r"uses:\s*actions/checkout@\S+", t):
        step = t[m.end():].split("\n      - ")[0]      # the rest of this step's block
        n += 1
        if not re.search(r"fetch-depth:", step):
            un += 1
print("checkout steps=%d without-fetch-depth=%d" % (n, un))
PY
```

Printed on this branch: `checkout steps=20 without-fetch-depth=19`. The `# v4` split (17 SHA pins, 3
tags) is the same walk counting `@11d5960a` against `@v4`.
