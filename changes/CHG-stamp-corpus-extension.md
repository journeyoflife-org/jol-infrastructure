# CHG-stamp-corpus-extension: rule 2 must read the records, not just the ledger

Change class: the scanned corpus of the CC8.1 stamp gate (F-44 follow-up). No device, host, VM, storage,
ACL or schedule is touched.
Executor role: repository owner. Approver role: repository owner (single operator).
Status: `2026-12-27T23:59:54Z`, branch `fix/stamp-corpus-extension`, base `origin/main`.

## 1. The gap

#355 put rule 2 into CI, but rule 2 reads `DEFAULT_FILES` — **eight hand-named paths**. Two of them are the
ledger and `AGENTS.md`; the rest are five server docs and one evidence `.txt`. Meanwhile the repository
holds `changes/` (37 records), `docs/compliance/` (27 md + 28 txt), `docs/audit/` (33 md + 9 txt),
`docs/runbooks/` (41), `docs/servers/` (17) and `docs/architecture/` (8) — **237 tracked record files whose
`...Z` stamps had never once been checked against the commit that carries them.** That is precisely the
class of defect the gate was written to find, and the records describing each change were the least checked
documents in the repo.

## 2. The activation-baseline question, answered by measurement first

#355 needed a baseline because the corpus was already red. Before changing anything I scanned every
candidate file with the shipped checker (`--git`, full history, from a checkout of `origin/main`):

```
candidate files: 237   statuses: {'ok': 237}
stamped lines: 771   bound: 771
rule-1 (future of NOW) findings by tree: {}  total=0
rule-2 (future of commit) findings by tree: {}  total=0
unique rule-2 keys (path:stamp): 0
```

Confirmed independently through the CLI rather than my own import loop:

```
$ python3 scripts/maintenance/check-record-stamps.py --git $(git ls-tree -r --name-only HEAD | grep -E '^(changes|docs)/.*\.(md|txt)$')
STAMP CHECK PASS (237 file(s), every Z-labelled stamp is a real past instant + commit-bound for 771 of 771
stamped line(s); exempt: quoted=4, scheduler=18, superseded=21)     rc=0, 4.2 s
```

**So this PR adds no baseline entries at all.** `STAMP_DEBT_BASELINE` stays at the 10 keys #355 introduced.
The records were written under the discipline this thread produced, and the claim "the widened corpus is
clean" is a measurement, not an assumption — which matters, because a clean result is exactly what a
**broken extension** would also print. Section 4 is therefore built around proving the extension can bite.

## 3. The change

| Piece | Behaviour |
| --- | --- |
| `CORPUS_TREES = ("changes", "docs")`, `CORPUS_SUFFIXES = (".md", ".txt")` | what joins the corpus besides the named core |
| `discover_corpus(cwd)` | `git ls-files -z -- changes docs`, filtered and sorted; falls back to `os.walk` only where git cannot answer |
| `main()` with no explicit paths | scans `DEFAULT_FILES ∪ discovered`, deduplicated, order preserved |
| zero-corpus abort | if the union is empty, `STAMP CHECK INCOMPLETE: corpus discovery returned no file at all …`, rc=2 |
| `record-stamps` hook `files:` | gains `changes/.*\.md` — now substantive, see section 5 |
| explicit arguments | unchanged: naming paths still overrides discovery, so every existing invocation and self-test behaves as before |

Discovery rather than an enumerated list, deliberately: a 237-path list rots silently the first time a
record is renamed, and after #353 an absent named path is an **error** — so a hand-maintained list converts
its own drift into a red CI job with no actionable cause.

`git ls-files` rather than `os.walk`, also deliberately: an untracked scratch or generated `.md` sitting in
`docs/` must not join the corpus (it has no commit to bind to, so it would turn a working-tree artifact into
an INCOMPLETE run), and the answer must mean the same in a clone, a linked worktree and a submodule — the
F-49 lesson, ask git, never infer from the filesystem layout.

## 4. Evidence

### 4a. Self-test and non-vacuity

`--self-test` rc=0, `ok` 80 → **87**, 0 FAIL. Seven new cases, including a planted record committed at the
fixture's pinned instant so its stamp is past-of-now and future-of-its-commit — invisible to rule 1 by
construction. Four mutants, each an exact string swap in a copy outside the repository:

```
K1 discovery returns nothing             rc=1 ok=85 FAIL=2
      FAIL F-44: discovery reads the committed record and ignores the untracked scratch file (got False, want True)
      FAIL F-44: outside a repository the filesystem fallback still walks the tree (never empty) (got False, want True)
K2 filesystem walk instead of git ls-files rc=1 ok=85 FAIL=2
      FAIL F-44: discovery reads the committed record and ignores the untracked scratch file (got False, want True)
      FAIL F-44 anti-vacuity: that scratch file really exists in the tree, so exclusion was a choice (got False, want True)
K3 suffix filter excludes .md            rc=1 ok=85 FAIL=2
      FAIL F-44: discovery reads the committed record and ignores the untracked scratch file (got False, want True)
      FAIL F-44: outside a repository the filesystem fallback still walks the tree (never empty) (got False, want True)
K4 zero-corpus abort muted               rc=1 ok=86 FAIL=1
      FAIL F-44: with no named core and nothing discovered the run aborts, it cannot print PASS (got False, want True)
```

### 4b. The real corpus, in a full clone of this branch

```
full clone of this branch (214 commits, is-shallow=false, new code present in both clones):
$ python3 scripts/maintenance/check-record-stamps.py --git      rc=0, 4168ms
STAMP CHECK PASS (240 file(s), every Z-labelled stamp is a real past instant + commit-bound for 1118 of 1118 stamped line(s); exempt: grandfathered=10, quoted=5, scheduler=23, superseded=21)
```

### 4c. The shallow-clone A/B, same commit, depth the only variable

```
depth-1 clone of the SAME commit (1 commit, is-shallow=true), same command:
$ python3 scripts/maintenance/check-record-stamps.py --git   rc=2
STAMP CHECK INCOMPLETE: rule 2 was not verifiable for 83 of 240 file(s) — CHANGELOG.md: in a shallow clone, where blame sees a graft boundary instead of the commit that carried the line, AGENTS.md: in
ratio claims in that output: 0   (grep -c 'commit-bound for')
```

### 4d. Reach proof on the real repository

A record that appears in no list, planted in a full clone and committed 20 days back with a stamp 5 days
back — so only rule 2 can see it:

```
$ git -C clone add changes/CHG-planted-proof.md && commit (pinned 20 days back)
planted stamp: 2026-12-23T00:00:36Z
$ python3 scripts/maintenance/check-record-stamps.py --git      rc=1
ERROR changes/CHG-planted-proof.md:3 stamp 2026-12-23T00:00:36Z is future of its own commit (2026-12-08T00:00Z) — a stamp labelled Z must be an instant that had already happened when the rec
STAMP CHECK FAILED: 1 stamp(s) are not verifiable UTC instants + commit-bound for 1119 of 1119 stamped line(s) (exempt: grandfathered=10, quoted=5, scheduler=23, superseded=21). Fix: take on
```

### 4e. Suite and cost

```
fresh clone, CI shape:
$ make test-gates   rc=0
--- gate summary: ran=19 fixture(s); failures: none ---
```

A note on the absolute numbers: the stamped-line total moves as this record and its ledger row are added
(1118 in the clone of the pre-final commit, 1121 in the working tree). The assertion the step makes is
`bound == total and total > 0`, not a fixed count — a pinned number would be the next stale claim.

## 5. Why the hook filter changed now, and not in #354

#354 widened the filters to the checkers, the fixture directory and the config, and **explicitly left
`changes/` out**, because the corpus then named eight other files: firing the hook on a record would have
printed a green self-test that never opened that record — coverage theatre. Now that the corpus includes
`changes/`, the same line is substantive: a record with a bad stamp fails the commit that introduces it.
Measured with pre-commit's own matcher:

| Probe | before | after |
| --- | --- | --- |
| `record-stamps` on `changes/CHG-stamp-rule2-claims.md` | `(no files to check)Skipped` | **Passed** |
| `changelog-table` on the same path | Skipped | Skipped — that gate still checks only `CHANGELOG.md` |
| `record-stamps` on `README.md` | Skipped | Skipped |

## 6. Consequences and limits, stated

- **Cost**: CI's `--git` step goes from 0.49 s (8 files) to ~4.2 s (239 files); the pre-commit hook's rule-1
  scan to ~0.6 s. Both are noise against a runner.
- **Sparse or partial checkouts** now discover fewer files instead of failing on eight named paths. That is
  a deliberate trade: the corpus reports its size in every summary line (`PASS (N file(s) …`), so a shrunken
  checkout is visible rather than silently green, and a fully empty one aborts (section 3).
- **Untracked records are not scanned.** `git add` puts them in the corpus, and the hook fires on the commit
  that adds them, which is where the guarantee has to live.
- Still not covered: anything outside `changes/` and `docs/` that carries stamps, and the ten baselined
  ledger keys, which remain open by design.
- F-44's enforcement remains what #355 shipped; this PR widens what that enforcement reads.

## 7. Dated owner-override record (to be carried in the squash message)

> Owner override record -- squash-merge of this PR. Authorised by the repository owner by explicit
> instruction on the merge date; executed by the same authenticated account (`JourneyOfLife`) that authored
> the branch, so this is a self-merge by instruction and this paragraph is its disclosure. ADR-0008 is not
> cited: it is a custos-arcae hub instrument and does not extend to journeyoflife-org; the precedent here is
> the dated owner-override record of PR #312. Bypassed: the unnamed BLOCKED cause and the absence of
> independent review; the author self-reviewed, and sections 4 and 5 are that review. Unlike #355 this merge
> requires **no** activation baseline: the widened corpus was measured clean before the change, and
> `STAMP_DEBT_BASELINE` is untouched at 10 entries. Not authorised: rewriting any historical ledger row,
> adding baseline entries without a fresh measurement, treating the clean scan as proof the gate works
> (section 4d is the proof). Recovery: one revert, which returns the corpus to eight named files and leaves
> rule 2 running on those.

## 8. Errors made preparing this change, disclosed

1. **A slice assignment with a string on the right expanded the file character by character** (1194 "lines"),
   producing a stray `—` SyntaxError. Two insertions needed `.split("\n")`.
2. **I inserted the discovery call before `cwd = os.getcwd()`**, so every invocation raised
   `UnboundLocalError`; the self-test surfaced it as `ok=42` with no FAIL line, which is what an aborted
   fixture looks like from the outside.
3. **A `global` declaration placed after its first read** compiled but raised `UnboundLocalError` at run
   time; my attempt to relocate it silently no-op'd because I assumed the wrong indentation, and only the
   traceback showed that.
4. **My first shallow/full A/B and reach proof were invalid**: I cloned the branch before committing, so the
   clones ran the *old* checker and reported 8 files, and the planted record was "not caught" — a false
   result pointing the wrong way. `git clone` copies committed history, never a dirty working tree. Re-run
   after committing; results in 4b-4d.
5. A heredoc meant to write a patch script instead piped it into `python3 -` and redirected its output, so
   the patch ran while its own log went to a file. Noted because it explains an otherwise confusing pause.
8. **My first version of the corpus assertion could not fail the job.** It printed a `::error::` annotation
   and the step still exited 0, because the recipe runs under `set -uo pipefail` without `-e` and the
   heredoc's status was never checked — the last line of the step decided the result. Found only by running
   the step body (extracted from the YAML by parsing it, not retyped) against a mutant in which discovery
   returns nothing: `rc=0` on a completely broken corpus. The fix propagates the assertion's own status
   before continuing. Note the shape of this error: it is the same defect class this thread keeps
   eliminating — a control that reports without being able to refuse — reintroduced by me in the very PR
   that widens a control, and invisible to any test that only ever exercises the happy path.

7. **The evidence I pasted into section 4b was the wrong line, and the gate caught it.** I took
   `splitlines()[-1]` from the run output, which is the checker's *exemption review* list rather than its
   verdict — so the block ended up quoting `2027-01-01T00:00:00Z`, a red-test fixture value, with no
   `stamp-quoted` token within its 80-char window. `Record Stamp Integrity` then **Failed the commit** —
   the widened corpus catching a real violation inside the very record that widens it, which is the strongest
   possible evidence that section 5's filter change is substantive. The fix was to select the line starting
   `STAMP CHECK` instead: an evidence block must name the verdict, not the last thing printed. The token
   route was available and deliberately not used, because nothing here needed exempting — the paste was
   simply wrong.

6. The zero-corpus abort was initially untestable (unreachable while `DEFAULT_FILES` is non-empty), so it is
   now exercised by temporarily emptying the named core and restoring it in a `finally`, with a case
   asserting the restore really happened.

## 9. Diff as committed

```
30	0	.github/workflows/infra-validate.yml
6	1	.pre-commit-config.yaml
1	0	CHANGELOG.md
216	0	changes/CHG-stamp-corpus-extension.md
93	2	scripts/maintenance/check-record-stamps.py
```
