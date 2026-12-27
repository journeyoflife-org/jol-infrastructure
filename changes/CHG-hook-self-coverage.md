# CHG-hook-self-coverage: a gate must run when its own source changes (F-62)

Change class: pre-commit hook configuration. Follows #352 (finding recorded) and #353 (the sibling
gate defect fixed). No device, host, VM, storage, ACL or schedule is touched.
Executor role: repository owner. Approver role: repository owner (single operator).
Status: `2026-12-27T23:04:49Z`, branch `fix/hook-self-coverage`, base `origin/main`.

## 1. The finding

`record-stamps` and `changelog-table` both list in `files:` the documents they check, and neither lists
the checker that does the checking. So the commit that ships a change to a gate is exactly the commit
that skips testing it. Measured against `origin/main` with pre-commit's own matcher:

```
record-stamps    scripts/maintenance/check-record-stamps.py           -> (no files to check)Skipped
record-stamps    scripts/maintenance/tests/test-gate-coverage.sh      -> (no files to check)Skipped
record-stamps    CHANGELOG.md                                         -> Passed
changelog-table  scripts/maintenance/check-changelog-table.py         -> (no files to check)Skipped
changelog-table  CHANGELOG.md                                         -> Passed
```

`#352` recorded this as F-62 and shipped anyway: its commit ran the hook only because a `CHANGELOG.md`
row rode in the same commit. A checker-only commit — the normal shape of a gate fix — would have skipped
it entirely, which is how a gate gets weakened without ever being run.

## 2. The fix

| Hook | `files:` before | `files:` after |
| --- | --- | --- |
| `changelog-table` | `^CHANGELOG\.md$` | `^(CHANGELOG\.md\|\.pre-commit-config\.yaml\|scripts/maintenance/(check-changelog-table\.py\|tests/.*\.sh))$` |
| `record-stamps` | `^(CHANGELOG\.md\|AGENTS\.md\|docs/.*\.(md\|txt))$` | `^(CHANGELOG\.md\|AGENTS\.md\|\.pre-commit-config\.yaml\|docs/.*\.(md\|txt)\|scripts/maintenance/(check-record-stamps\.py\|tests/.*\.sh))$` |

Both now cover their own implementation, the fixture directory `scripts/maintenance/tests/*.sh` that guards
the gates, **and `.pre-commit-config.yaml` itself**. The last of those is the reflexive case: with only the
first two, a commit that narrowed the filter would not match the filter, so weakening the trigger was itself
untested by the control it weakened. Measured below. Entries stay `pass_filenames: false` and run `--self-test`, so widening the trigger costs
one self-test invocation, not a per-file scan. Each hook carries a dated comment naming the finding, the
command that measured it, and the result.

**Generalisation, stated as a judgement call rather than a silent expansion:** the request named the stamp
checker. `changelog-table` has the identical defect, measured in section 1, so it is fixed in the same
commit — one change class is "a hook must fire when its own source changes", not "one specific hook".
`tracked-secret-guard` needs nothing: it is already `always_run: true`. `check-doc-claims.py` has no hook
at all (grep of the config shows three `local` hooks), so there is no filter to widen; that belongs to F-44.

## 3. Evidence after the change

Same probes, same harness, with the patched config:

```
=== validate ===
rc=0
=== probes incl. the reflexive case ===
record-stamps   .pre-commit-config.yaml                  -> Record Stamp IntegrityPassed
changelog-table .pre-commit-config.yaml                  -> CHANGELOG Table StructurePassed
record-stamps   README.md                                -> Record Stamp Integrity(no files to check)Skipped
changelog-table README.md                                -> CHANGELOG Table Structure(no files to check)Skipped
record-stamps   scripts/maintenance/check-record-stamps.py -> Record Stamp IntegrityPassed
changelog-table scripts/maintenance/check-changelog-table.py -> CHANGELOG Table StructurePassed
```

The final probe line above is the one that matters most: `README.md` reports `Skipped`, so the trigger
was widened to the gate's own source and not to everything. The reflexive pattern, A/B'd against the
version that lacked it, same probe (`--files .pre-commit-config.yaml`):

```
v1 (no config pattern) record-stamps   -> Record Stamp Integrity(no files to check)Skipped
v1 (no config pattern) changelog-table -> CHANGELOG Table Structure(no files to check)Skipped
final (with the pattern) record-stamps   -> Record Stamp IntegrityPassed
final (with the pattern) changelog-table -> CHANGELOG Table StructurePassed
```

## 4. Forced fire: the widened filter still has to be able to FAIL

A hook that runs but cannot fail is decoration. One self-test expectation in the checker was inverted
(`a stamp that is past and inside its commit is fine`: `want_r1` False to True), then probed:

```
=== forced fire: break the checker's self-test, then probe ===
mutant installed (one self-test expectation inverted)
pre-commit rc=1
Record Stamp Integrity...................................................Failed
FAIL a stamp that is past and inside its commit is fine [rule1] (expected finding=True, got False)

restored: 9f695237a80921aa8ec6232b58886245 -> 9f695237a80921aa8ec6232b58886245  identical=yes
 M .pre-commit-config.yaml
```

The checker was restored immediately and verified byte-identical to `origin/main`
(md5 `9f695237a80921aa8ec6232b58886245` before and after).

### The same mutant against the OLD filter — this is the defect, not a paraphrase

```
=== OLD filter + BROKEN checker (this is F-62 as it would bite) ===
pre-commit rc=0
Record Stamp Integrity...............................(no files to check)Skipped
--- restored: checker md5 9f695237a80921aa8ec6232b58886245 vs main 9f695237a80921aa8ec6232b58886245 ---
 M .pre-commit-config.yaml
```

A deliberately broken gate commits green under the old configuration. That is the entire finding in two
lines of output.

## 5. Other gates run against the change

- `pre-commit validate-config .pre-commit-config.yaml` → **rc=0**, re-run after the reflexive pattern was added.
- `make test-gates` with the patched config → rc=0, `gate summary: ran=18 fixture(s); failures: none`.
  No fixture inspects `.pre-commit-config.yaml` (grep over `scripts/maintenance/tests/*.sh` → no match), so
  no executed-count expectation moved.
- Line length of the widest line in the file is now 146 (line 116); `.yamllint.yaml` sets `line-length: max: 200`.
  yamllint itself is not installed on this workstation (no module, no binary), so the rule was checked
  against the config value, not executed — CI's `lint-yaml` job is the enforcement, and that gap is F-44's
  territory, not a claim made here.

## 6. What this does NOT fix

- **F-44 stays open.** A pre-commit hook runs only where the hook is installed and only for whoever commits;
  CI runs neither `--git` nor these checkers over the evidence files. History says why that matters: the
  `.git/hooks/pre-commit` file was measured absent on 2026-11-01 and created four minutes later (#352 record,
  F-42). A local gate is convenience; CI is enforcement.
- The hook covers `record-stamps`' own file but not `DEFAULT_FILES`' existence; that is #353's F-63, merged.
- Nothing here widens what the gate *reads*, only when it *runs*. The scanned corpus is unchanged: 8 files,
  `STAMP CHECK PASS (8 file(s) …)`.

## 7. Dated owner-override record (to be carried in the squash message)

This repository has no non-author reviewer and every PR reads `mergeStateStatus=BLOCKED` with no cause
named by any API surface. If the owner instructs the merge, the record below is carried in the squash
commit message, as in #352 and #353:

> Owner override record — squash-merge of this PR. Authorised by the repository owner by explicit
> instruction on the merge date; executed by the same authenticated account (`JourneyOfLife`) that authored
> the branch, so this is a self-merge by instruction and this paragraph is its disclosure. ADR-0008 is not
> cited: it is a custos-arcae hub instrument and does not extend to journeyoflife-org; the precedent here is
> the dated owner-override record of PR #312. Bypassed: the unnamed BLOCKED cause, and the absence of
> independent review — the author self-reviewed, and sections 3 and 4 of
> `changes/CHG-hook-self-coverage.md` are that review. Not authorised: F-44 (CI never runs these gates), the
> 8 pre-existing rule-2 findings in CHANGELOG.md, any growth of STAMP_DEBT_BASELINE. Recovery: one git revert.

## 8. Rollback

`git revert` of the squash commit restores the two original `files:` filters, and with them the ability to
commit a weakened gate untested. Restoring that is the thing being reverted, not a neutral undo.

## 9. Diff as committed

```
16	2	.pre-commit-config.yaml
1	0	CHANGELOG.md
183	0	changes/CHG-hook-self-coverage.md
config blob: 632af6baf5895a78fb7fd60dfcd5618eac556679
```

## 10. Errors made preparing this change

1. **My own patcher broke this record's table, and the check caught it — nothing in the repository would
   have.** A token loop intended to escape the regex pipes inside code spans consumed the backticks and the
   leading cell delimiter instead, so the two data rows stopped being rows. The structural check in the
   harness reported `block@28 rows=4 unescaped-pipes=[4] consistent=True` after the repair; before it,
   `rows=2` with one row of 6 and one of 12 pipes. This repository has no markdown structural check for
   `changes/*.md` at all — the same absence that let a duplicated table header reach `main` in #352
   (record section 14 item 13). It is why this record is checked by a script rather than by reading it.
2. **A block splice silently deleted section 4 of this record and section 3's closing commentary.**
   Re-injecting the measured probe output consumed the section heading, its intro and the fence that
   opened the block, so the run output sat unformatted and the fence count went odd (9); a grep for the
   lost paragraph's wording returned nothing at all, which is how I know it had vanished rather than
   merely moved. Caught by the structural check and by asserting on the surviving text, not by reading;
   both are restored, and the fence count is even again (12).
3. **The first version of the fix left a reflexive hole.** It named the checkers and the fixtures but not
   `.pre-commit-config.yaml`, so the commit that edited the filter did not match the filter. Found by asking
   what could still slip through, not by CI; the added pattern is probed in section 3.
4. One evidence placeholder was interpolated as prose mid-sentence, producing a clause no measurement wrote.
   Caught on re-read and replaced with the sentence the capture actually supports.
6. **A single-pass evidence fill left section 9 stale by three lines.** The fill loop had already converged
   before the last two content edits, so re-running it once, without the fixed-point iteration, wrote
   `173` for a record that was about to be `176`. Caught by comparing the section against
   `git diff --cached --numstat origin/main` after the amend, not by reading it. The claim-vs-reality gap
   is the entire subject of this record, so it is worth stating that the gap reappeared in the record
   about the gap, and that the check that found it is three lines of comparison anyone could run.

5. `yamllint` is not installed on this workstation, so the 200-column rule was read from `.yamllint.yaml`
   rather than executed. Stated as a limit of the evidence, not passed off as a green check.
