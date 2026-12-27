# CHG-stamp-f63: a target the gate never opened must not read as a verdict

Change class: gate correctness (the CC8.1 evidence checker). Follow-up to #352, found after it merged.
No device, host, VM, storage, ACL or schedule is touched; repository tooling and records only.
Executor role: repository owner. Approver role: repository owner (single operator, see section 7).
Status: `2026-12-27T22:28:26Z`, PR #353, base `origin/main`.

## 1. The finding, as it actually presented itself

I typed a corpus path from my own notes instead of measuring it. The path existed in no ref of this
repository, and the gate answered that with a green run:

```
=== BEFORE (origin/main's shipped checker, run outside any repo) ===
75
SKIP (not found): does/not/exist.md
STAMP CHECK PASS (0 file(s), every Z-labelled stamp is a real past instant; exempt: none)
rc=0
```

`SKIP (not found)` is a sentence about the checker's own inability to work. It was being paid out as a
verdict about the file: rc=0, and `PASS (0 file(s) ...)` is a pass over nothing. Any caller can name a
path, so a renamed or deleted evidence file turns this gate green by shrinking rather than by
verifying. That is the same class as F-44 (the gate never runs), F-56 (the summary counted arguments
instead of files) and F-62 (the hook's `files:` filter skips the commit that changes the gate).

## 2. Why it survived review: the behaviour was pinned as intended

This was not an oversight. `main()` carried the reason, and two self-test cases asserted it:

| Where | The claim that locked it in |
| --- | --- |
| `check-record-stamps.py`, exit-code contract | `The rule-1 path (what --self-test leaves running) keeps SKIP + rc=0, but counts only files it actually read.` |
| inline comment in the skip limb | `under rule 1 (the --self-test hook path) it stays SKIP + rc=0 so that path's output is unchanged here, where every default exists` |
| self-test case, F-55 | `rule 1 alone (the hook path) also survives a directory - SKIP, rc=0, no crash` |
| self-test case, F-56 | `"STAMP CHECK PASS (0 file(s)" in out_r1miss and rc_r1miss == 0` |

The rationale was a claim about the CALLER ("every default exists"), not about this program. It held for
the pre-commit hook and failed for me within the hour. A test that asserts "reading nothing prints PASS"
is a test that protects the defect, so this PR reverses two shipped expectations rather than only adding
cases - stated here so the record on main and the code cannot quietly disagree.

## 3. Why nothing caught it

1. CI does not run this checker at all on real files (F-44, still open by owner choice).
2. The `record-stamps` hook invokes `--self-test`, and its `files:` filter
   (`^(CHANGELOG\.md|AGENTS\.md|docs/.*\.(md|txt))$`) does not name `scripts/**`, so a commit that only
   changes the checker skips the gate entirely (F-62, still open).
3. There is no structural or existence check tying `DEFAULT_FILES` to the repository.

## 4. The fix

| Limb | Behaviour now |
| --- | --- |
| a named target that is absent or unreadable | recorded in `unread`, printed as `SKIP (...)` as before, and the run exits **2** in both modes (`--git` keeps routing it to `incomplete`, so its wording is unchanged) |
| a run that read no file | `STAMP CHECK INCOMPLETE: this run read 0 of N target(s), so it verified nothing (F-63)`, exit **2**, never a PASS |
| a run that read some files and skipped others | `STAMP CHECK INCOMPLETE: N of M target(s) could not be read and were NOT verified (F-63)`, exit **2** |
| FAILED vs INCOMPLETE | unchanged ordering: INCOMPLETE outranks FAILED but does not replace it, so a real broken stamp still prints on the same run |
| reporting code | the truncation/detail formatting is factored into `_causes()`, now used by all three INCOMPLETE limbs instead of duplicated |

Also corrected in this file: the F-61 paragraph's claim `five of the six actions/checkout@v4 steps`. It was
never produced by a measurement. The walk over `.github/workflows/*` gives: `workflow files=5 checkout steps=20 without-fetch-depth=19 with-override=1`.

## 5. Evidence after the change

Self-test at this PR's head: rc=0, `ok=80`, 0 FAIL. The cases this PR added or reversed:

```
ok   F-55/F-63: rule 1 still survives a directory, but the run is REFUSED (was rc=0) (got True, want True)
ok   F-56/F-63: rule 1 counts files READ, and reading none is INCOMPLETE, never PASS (got True, want True)
ok   F-63: rule 1 on an absent named target exits 2 and prints no PASS (was rc=0, PASS(0)) (got True, want True)
ok   F-63: naming one bad path beside one good file still refuses the run and names it (got True, want True)
ok   F-63: the default corpus in a checkout that lacks it verifies nothing, not PASS(8) (got True, want True)
ok   F-63 negative control: a readable named target still passes (not a blanket red) (got True, want True)
ok   F-63 anti-vacuity: that fixture really lacks every default AND holds a readable file (got True, want True)
```

Behaviour, on the real tree (each rc measured without a pipe):

```
=== self-test ===
rc=0
ok=80 FAILlines=0
ok   F-55/F-63: rule 1 still survives a directory, but the run is REFUSED (was rc=0) (got True, want True)
ok   F-56/F-63: rule 1 counts files READ, and reading none is INCOMPLETE, never PASS (got True, want True)
ok   F-63: rule 1 on an absent named target exits 2 and prints no PASS (was rc=0, PASS(0)) (got True, want True)
ok   F-63: naming one bad path beside one good file still refuses the run and names it (got True, want True)
ok   F-63: the default corpus in a checkout that lacks it verifies nothing, not PASS(8) (got True, want True)
ok   F-63 negative control: a readable named target still passes (not a blanket red) (got True, want True)
ok   F-63 anti-vacuity: that fixture really lacks every default AND holds a readable file (got True, want True)

=== behaviour probes on the real tree ===
args[does/not/exist.md] -> rc=2 | STAMP CHECK INCOMPLETE
args[CHANGELOG.md does/not/exist.md] -> rc=2 | STAMP CHECK INCOMPLETE
args[CHANGELOG.md] -> rc=0 | STAMP CHECK PASS
args[--git does-not-exist.md] -> rc=2 | STAMP CHECK INCOMPLETE
-- no-args default run --
STAMP CHECK PASS (8 file(s), every Z-labelled stamp is a real past instant; exempt: quoted=5, scheduler=13, superseded=21)
rc=0
```

## 6. Non-vacuity: the guards were forced to fire

Each mutant is an exact string swap applied to a copy outside the repository; the self-test must go red,
otherwise the case asserts nothing.

```
M1 skip is not recorded at all (pre-F-63 routing) rc=1 ok=79 FAIL=1
      FAIL F-63: naming one bad path beside one good file still refuses the run and names it (got False, want True)
M2 the zero-file limb removed                  rc=1 ok=78 FAIL=2
      FAIL F-63: rule 1 on an absent named target exits 2 and prints no PASS (was rc=0, PASS(0)) (got False, want True)
      FAIL F-63: the default corpus in a checkout that lacks it verifies nothing, not PASS(8) (got False, want True)
M3 the named-target limb removed               rc=1 ok=79 FAIL=1
      FAIL F-63: naming one bad path beside one good file still refuses the run and names it (got False, want True)
M4 both F-63 limbs removed (= pre-fix behaviour) rc=1 ok=79 FAIL=1
      FAIL F-63: naming one bad path beside one good file still refuses the run and names it (got False, want True)
```

M4 is listed as measured and it is a WARNING about my own method: replacing only the comment line leaves
both guards live, so it fires one case, not the pair. The honest form of "pre-fix behaviour" is the new
test suite run against the old `main()` - which is the injection proof, and it names all five cases:

```
M5 new tests + origin/main main(): rc=1 ok=75 FAIL=5
      FAIL F-55/F-63: rule 1 still survives a directory, but the run is REFUSED (was rc=0) (got False, want True)
      FAIL F-56/F-63: rule 1 counts files READ, and reading none is INCOMPLETE, never PASS (got False, want True)
      FAIL F-63: rule 1 on an absent named target exits 2 and prints no PASS (was rc=0, PASS(0)) (got False, want True)
      FAIL F-63: naming one bad path beside one good file still refuses the run and names it (got False, want True)
      FAIL F-63: the default corpus in a checkout that lacks it verifies nothing, not PASS(8) (got False, want True)
old main() on an absent path: rc=0 | STAMP CHECK PASS (0 file(s), every Z-labelled stamp is a real past instant; exempt: none)
new main() on an absent path: rc=2 | STAMP CHECK INCOMPLETE: this run read 0 of 1 target(s), so it verified nothing (F-63) — does/not/exist.md: not found. A PASS here would be a claim abo
```

## 7. Blast radius

- The only caller of this checker in the repository is `.pre-commit-config.yaml:100`
  (`entry: python3 scripts/maintenance/check-record-stamps.py --self-test`); no Makefile target and no CI
  job invokes it (grep over `Makefile`, `.github/workflows/`, `scripts/maintenance/tests/`).
- In a checkout that holds the corpus the default run is unchanged: `STAMP CHECK PASS (8 file(s) ...)`,
  rc=0, verified above. All eight `DEFAULT_FILES` entries exist on `origin/main` (checked with
  `git cat-file -e` per path during the #352 close-out).
- Consequence to accept: in a partial or sparse checkout, or a worktree without the docs tree, the hook now
  fails closed instead of passing. That is the intended trade; a gate that cannot see its corpus has no
  opinion to report.
- `STAMP_DEBT_BASELINE` is untouched (2 entries; it may only shrink).

## 8. Dated owner-override record (merge-time)

This repository has no non-author reviewer available and every PR reads `mergeStateStatus=BLOCKED` with no
cause named by any API surface. If the owner instructs the merge, the record below is to be carried in the
squash commit message, as was done for #352, with the merge instant filled in at that moment:

> Owner override record - squash-merge of PR #353. Authorised on `<merge date>` by the repository owner via
> explicit instruction; executed by the same authenticated account that authored the branch
> (`JourneyOfLife`), so this is a self-merge by instruction and this paragraph is its disclosure.
> ADR-0008 is NOT cited: it is a custos-arcae hub instrument and does not extend to journeyoflife-org; the
> governing precedent here is the dated owner-override record of PR #312. What it bypasses: the unnamed
> BLOCKED cause, and the absence of an independent review - the author self-reviewed, and section 6 is that
> review. Evidence at merge time: the measurement blocks in sections 5 and 6 of
> `changes/CHG-stamp-f63-vacuous-pass.md`. Not authorised by this record: F-44 (CI never runs the gate),
> F-62 (the hook's `files:` filter), the 8 pre-existing rule-2 findings in `CHANGELOG.md`. Recovery: revert
> the squash commit; it is self-contained.

## 9. Rollback

One `git revert` of the squash commit: it touches `scripts/maintenance/check-record-stamps.py`,
`changes/CHG-stamp-f63-vacuous-pass.md` and `CHANGELOG.md` only. Reverting restores the vacuous PASS, which
is the state being left behind deliberately, not by accident.

## 10. Diff as committed

```
1	0	CHANGELOG.md
193	0	changes/CHG-stamp-f63-vacuous-pass.md
67	16	scripts/maintenance/check-record-stamps.py
checker blob: c032eb06d680be1d0549119f42ce9c3ee2f73048
```


## 11. Errors made while preparing this change

1. The finding itself came from a method error, recorded in section 1: I named a corpus file from notes
   rather than from the repository. Had the gate answered `ERROR` instead of `SKIP`, I would have caught it
   at the first command instead of after writing a false report.
2. While staging this change my own patch script truncated `CHANGELOG.md` in the worktree: it opened the
   file for writing and only then evaluated the read that was supposed to supply its contents, so the
   ledger was reduced to one line. Nothing was committed and nothing was pushed - the index and
   `origin/main` both held the intact file - so recovery was exact, and `git diff --numstat origin/main
   -- CHANGELOG.md` now reads `1 0`: one row added, zero lines deleted. Stated here because a record that
   describes a near-miss repair as clean would be the same defect this PR is fixing.
3. My first "pre-fix behaviour" mutant replaced only a comment line, leaving both guards live, so it
   reported one red case where the true revert reports five. It is shown as measured (section 6) rather
   than quietly corrected, because a mutant that cannot fail is how a green suite hides an untested claim.
