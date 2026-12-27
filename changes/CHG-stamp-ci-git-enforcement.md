# CHG-stamp-ci-git-enforcement: run the stamp gate's strongest rule in CI (F-44)

Change class: CI wiring of an existing gate, plus the activation baseline that makes turning it on
possible. Follows #352 (finding), #353 (F-63), #354 (F-62). No device, host, VM, storage, ACL or schedule
is touched.
Executor role: repository owner. Approver role: repository owner (single operator).
Status: `2026-12-27T23:31:53Z`, branch `fix/stamp-ci-git-enforcement`, base `origin/main`.

## 1. The finding

`check-record-stamps.py` has two rules. Rule 1 (a `...Z` stamp may not be later than now) is cheap and
needs no history. Rule 2 (a stamp may not be later than the commit that carries the line) is the one that
catches a local clock relabelled as UTC — the defect class that put wrong instants into this ledger in
September and November. **No CI job ran either of them.** The gate was wired to a pre-commit hook only, and
`.pre-commit-config.yaml` itself records that the hook file was absent on this working copy for a period,
so the strongest control in the CC8.1 toolchain ran on no machine reliably and on no merge automatically.

The `changelog-guard` job ("📋 CC8.1 Record + Gate Fixtures") already runs `check-changelog-table.py
--self-test` and `make test-gates`. Its `actions/checkout` step had **no `fetch-depth`**, i.e. the default
of 1 — so adding `--git` there without more would have been worse than adding nothing.

## 2. Why a plain `--git` step would have been a false control

Measured on `origin/main` before this change:

```
ERROR CHANGELOG.md:148 stamp 2026-11-23T14:40:00Z is future of its own commit (2026-11-23T12:26Z) — a stamp labelled Z must be an instant that had already happened when the record was written
ERROR CHANGELOG.md:149 stamp 2026-11-23T13:50:00Z is future of its own commit (2026-11-23T12:26Z) — a stamp labelled Z must be an instant that had already happened when the record was written
ERROR CHANGELOG.md:190 stamp 2026-09-16T17:50:00Z is future of its own commit (2026-09-16T15:16Z) — a stamp labelled Z must be an instant that had already happened when the record was written
ERROR CHANGELOG.md:193 stamp 2026-09-16T18:00:00Z is future of its own commit (2026-09-16T17:27Z) — a stamp labelled Z must be an instant that had already happened when the record was written
ERROR CHANGELOG.md:195 stamp 2026-09-16T18:45:00Z is future of its own commit (2026-09-16T18:02Z) — a stamp labelled Z must be an instant that had already happened when the record was written
ERROR CHANGELOG.md:196 stamp 2026-09-16T19:00:00Z is future of its own commit (2026-09-16T18:02Z) — a stamp labelled Z must be an instant that had already happened when the record was written
ERROR CHANGELOG.md:197 stamp 2026-09-16T19:30:00Z is future of its own commit (2026-09-16T18:02Z) — a stamp labelled Z must be an instant that had already happened when the record was written
ERROR CHANGELOG.md:198 stamp 2026-09-16T20:00:00Z is future of its own commit (2026-09-16T18:02Z) — a stamp labelled Z must be an instant that had already happened when the record was written
STAMP CHECK FAILED: 8 stamp(s) are not verifiable UTC instants + commit-bound for 535 of 535 stamped line(s) (exempt: grandfathered=2, quoted=5, scheduler=13, superseded=21). Fix: take one `date -u` reading at the event, cite the artifact whose mtime proves the instant, or mark a QUOTED value with the `stamp-quoted` token.
```

Two independent reasons this cannot simply be pasted into CI:

1. **Depth.** In a shallow clone `git blame` does not fail — it *succeeds* against the graft boundary, whose
   committer-time is the moment the runner fetched. F-61 measured that exact shape: a full clone printed
   rc=1 naming 8 violations while a `--depth 5` clone of the same commit printed rc=0 `STAMP CHECK PASS …
   + commit-bound for 533 of 533`. Wiring `--git` into a default-depth checkout would therefore have bought
   a green status computed from a history that does not contain the record.
2. **Pre-existing debt.** The gate was red on `main` with 8 findings. Turning enforcement on over a corpus
   that is already failing produces either a permanently red pipeline or a step that everyone learns to
   ignore. Both are worse than no step.

## 3. The change

| File | What changed |
| --- | --- |
| `.github/workflows/infra-validate.yml` | `changelog-guard`'s checkout gains `fetch-depth: 0`; one new step runs `--self-test`, then `--git` over the corpus, then asserts the run bound N of N stamped lines with N > 0 |
| `scripts/maintenance/check-record-stamps.py` | `STAMP_DEBT_BASELINE` seeded with the 8 measured pre-existing findings (2 → 10), with the rule restated in the comment: growth is legitimate only at activation, and only in a change the owner approves |
| `scripts/maintenance/tests/test-stamp-git-depth-proof.sh` | new fixture: the depth A/B that the step depends on, hermetic, 13 assertions with an executed-count gate |

The step asserts the checkout shape *before* trusting the result, so a later edit that drops
`fetch-depth: 0` fails the job with a message naming F-61 instead of silently reverting to a blind green.

## 4. Why the eight are baselined rather than corrected

Each is a class-B shape — `14:40Z` against a `12:26Z` commit, `18:00Z` against a `17:27Z` commit, and so on
— which is consistent with a local Vilnius clock written with a `Z`. **Confirming that is not possible from
this repository**: rule 2's own fix instruction is to "cite the artifact whose mtime proves the instant", and
no such artifact is tracked here. Writing a plausible corrected timestamp would be the fabrication this whole
thread has been eliminating, so the debt is declared instead: visible as `grandfathered=N` on every run, one
key per row, and closed only by deleting a key.

## 5. Evidence

### 5a. The gate, after seeding, on a full checkout

```
STAMP CHECK PASS (8 file(s), every Z-labelled stamp is a real past instant + commit-bound for 535 of 535 stamped line(s); exempt: grandfathered=10, quoted=5, scheduler=13, superseded=21)
rc=0
(the two original September keys are still present in the set: grep count 2)
```

### 5b. The step body, executed verbatim as CI would run it

The script below is extracted from the YAML by parsing it, not copied by hand, so what was run is what the
runner runs:

```
shapes (same commit 6cf79f5, differing only in fetch depth):
  full     is-shallow=false  commits=213
  shallow  is-shallow=true   commits=1

(a) full clone    -> rc=0
    stamp gate OK: rule 2 bound 536 of 536 stamped lines across the evidence corpus

(b) shallow clone  -> rc=1, the step aborts before running the gate:
    ::error::checkout is shallow - rule 2 cannot be trusted from a grafted history (F-61).
    ::error::this job must keep fetch-depth: 0 on its actions/checkout step.

(c) second layer, the gate alone in the shallow clone -> rc=2
    STAMP CHECK INCOMPLETE: rule 2 was not verifiable for 8 of 8 file(s) - CHANGELOG.md: in a shallow
    clone, where blame sees a graft boundary instead of the commit that carried the line ...

(d) ratio claims in that shallow output: 0  (`grep -c 'commit-bound for 5[0-9][0-9] of'` -> 0)

Reading: the step's shape assertion fires first, and even with that assertion removed the gate itself
refuses and makes NO commit-bound claim - so the ratio check in (a) is a third independent layer, not the
only thing standing between a shallow runner and a green badge. 536 rather than 535 because this PR's own
ledger row adds one stamped line, and rule 2 binds it to its commit.
```

### 5c. Suite

```
fresh single-worktree clone (`file://` clone of this branch, the CI runner's shape):
  make test-gates -> rc=0
  gate summary: ran=19 fixture(s); failures: none
  the new fixture resolves its checker file-relative (../check-record-stamps.py), so it runs from any
  cwd rather than only from the authoring checkout.
```

## 6. What this does NOT do

- It does not close the 8 findings. They are baselined, listed, and must be closed one key at a time — each
  needs an artifact naming its true instant.
- It does not add rule-2 enforcement to `changes/**`, which no `DEFAULT_FILES` entry covers (F-62's sibling
  gap). This gate still scans the eight files it has always scanned; only now a machine checks them.
- It does not make the pre-commit hooks redundant. #354 made them fire on their own source; this step makes
  the verdict independent of whoever commits.

## 7. Dated owner-override record (to be carried in the squash message)

> Owner override record — squash-merge of this PR. Authorised by the repository owner by explicit
> instruction on the merge date; executed by the same authenticated account (`JourneyOfLife`) that authored
> the branch, so this is a self-merge by instruction and this paragraph is its disclosure. ADR-0008 is not
> cited: it is a custos-arcae hub instrument and does not extend to journeyoflife-org; the precedent here is
> the dated owner-override record of PR #312. Bypassed: the unnamed BLOCKED cause, the absence of
> independent review, and — the act that needs the owner's eye specifically — **the one-time growth of
> `STAMP_DEBT_BASELINE` from 2 to 10 entries** to activate enforcement over a corpus that had never been
> enforced. Sections 4 and 5 state why those eight are recorded rather than corrected, and the comment in
> the code restates that the set may only shrink from here. Not authorised: rewriting any historical ledger
> row, F-44's remaining scope (`docs/**` and `changes/**` are still not scanned by rule 2), the 10 baselined
> findings themselves. Recovery: revert the squash commit, which removes the CI step and the 8 added keys and
> restores the 2-entry baseline.

## 8. Errors made preparing this change, disclosed

1. `pre-commit validate-config` was first run against the *workflow* file and reported `Missing required
   key: repos`. That was my command's fault, not the repository's; the workflow was then validated by
   parsing it as YAML and reading the resulting job structure.
2. **My first seeding replaced `STAMP_DEBT_BASELINE` instead of extending it**, silently deleting the two
   September entries. The gate caught it: `--git` went red with exactly those two rows. The set is now the
   union — 2 + 8 = 10 — and the presence of both originals is asserted in the run below.
4. **The diffstat in section 9 was wrong twice, for two different reasons.** First because a fixed-point pass
   ran before the final content edit, then because the commit's own `fix end of files` hook rewrote the
   record and shifted its line count under me — `159` claimed against `165` committed. Neither the loop nor
   a careful reading catches that one: only comparing the section against `git diff --numstat origin/main
   HEAD` *after* the hooks have run does. The fill below therefore re-runs after every amend and checks the
   working tree is clean as well as the numbers agreeing.

3. The first `shellcheck` pass on the new fixture reported an unused assignment and a message referencing a
   variable that was never assigned (`rc=$r1` where the value lived in `r1rc`): the second is a message that
   would have printed an empty value at the exact moment an operator needed it. Both fixed before commit.

## 9. Diff as committed

```
42	0	.github/workflows/infra-validate.yml
1	0	CHANGELOG.md
172	0	changes/CHG-stamp-ci-git-enforcement.md
26	5	scripts/maintenance/check-record-stamps.py
152	0	scripts/maintenance/tests/test-stamp-git-depth-proof.sh
blob infra-validate.yml: 4342669e0
blob check-record-stamps.py: ee4e69a2b
blob test-stamp-git-depth-proof.sh: 2c6a261ed
```
