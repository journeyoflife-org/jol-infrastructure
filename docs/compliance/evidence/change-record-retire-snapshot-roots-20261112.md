# Change Record — Retirement: stale ViaVitae snapshot roots

**Change ID**: JOL-RETIRE-20261112-01
**Status**: **DRAFT — deletion NOT executed.** No directory has been removed. Gates 1–6
below are proven by a **pre-deletion** run recorded in this file; gates 7 and 12 remain
open, and 7 cannot pass until migration Phase E completes on Ubuntu 26.04. Nothing here
may be cited as evidence of completion until the *Execution* table is fully filled with
command output and this line is changed to `EXECUTED`.
**Effective date**: proposed for onboarding after migration Phase E (see *Sequencing*)
**Authority**: SOC 2 CC8.1 change control (`AGENTS.md` §0.3)
**Related**: `docs/compliance/evidence/change-record-retire-jol-frontend-platform-20260911.md`
(procedure precedent), `.staging/migration-20261111/DEVIATIONS.md` §1.1 (derivation of
the 40 trees), `.staging/migration-20261111/A4-PRUNE-RECOVERY.md` (why the manifest must
be written before the delete)
**Scope**: delete `/opt/jol/rebuild` (9 working trees) and
`/opt/jol/viavitae-rebuild-20261014/repos` (31 entries, including the dot-directory
`.github`) from the retiring Ubuntu 24.04 disk (`nvme1n1`). 40 working trees, ~44 MB.
**Out of scope**: the migration itself, any live tree, any GitHub repository, and the
9 linked worktrees described in DEVIATIONS §3.1.

---

## Summary

These two roots are frozen clones taken during the 2026-10-14 Viavitae rebuild and the
later `rebuild/` episode. They are the reason an on-disk census reports 137 working
trees when GitHub lists 89 repositories: 40 of those trees are duplicates of
repositories that already exist, live and current, elsewhere.

Every commit in all 40 trees is already preserved in at least two independent places —
a capture bundle on the backup HDD and, for the 31 trees that have commits, the live
clone and/or GitHub. **No tree holds a commit that exists nowhere else.** The deletion
therefore removes redundancy, not committed history. Two limits on that sentence are
proved below and must travel with it: a bundle preserves Git LFS **pointers only**, so
for the 2 LFS-bearing trees the *bytes* are preserved by the live tree and GitHub rather
than by the bundle (hazard 5); and the delete is nevertheless irreversible for anything
that was never committed, which is what the gates are for.

## Pre-Delete State (measured 2026-11-12, unprivileged, as `jol` uid 1000)

| Attribute | `/opt/jol/rebuild` | `/opt/jol/viavitae-rebuild-20261014/repos` |
|---|---|---|
| Owner / mode | `jol:jol` / 775 | `jol:jol` / 755 |
| Allocated size | 15 MB | 29 MB |
| Regular files | 1,556 | 2,877 |
| Subdirectories | 725 | 1,506 |
| Entries | 9 | 31 (30 glob-visible + `.github`) |
| Provenance date | 2026-10-14 rebuild epoch | 2026-10-14 rebuild epoch |

| Identity check | Result |
|---|---|
| Trees with commits | 31 of 40 |
| Trees with **zero** commits (unborn) | 9 — `viavitae-compliance`, `viavitae-data-governance`, `viavitae-observability`, `viavitae-policies`, `viavitae-reusable-workflows`, `viavitae-runbooks`, `viavitae-threat-model`, `viavitae-training`, `viavitae-vendor-register` |
| Ancestry vs live counterpart | 24 IDENTICAL, 7 BEHIND, 9 UNBORN, **0 holding a commit absent from live**, **0 with no live counterpart** |
| Provenance (unpushed + bundle + GitHub) | 30 SAVED, 9 UNBORN, 1 needing proof (`viavitae-template` tip `493d2906ca8d`) resolved **ON-GITHUB**, **0 unsaved** |
| `git fsck --dangling` objects | **0** across all 40 trees |
| Dirty / stash / untracked | **0 / 0 / 0** on every tree — all 40 working trees are pristine |
| Credential-shaped files (`.env`, `*.pem`, `*.key`, `id_rsa*`, `*.p12`, `*.token`) | **none** |
| Git LFS-bearing trees | **2 of 40** — `rebuild/viavitae-clients` (1 pointer, 1 local object, `fsck OK`) and `viavitae-rebuild-20261014/repos/viavitae-clients` (1 pointer, **0 local objects**) |
| LFS object identity | single OID `0aa278860f79b983b2903e22fc547313c0f84f97849115c5280f120aaf105eca`, 911 B |
| LFS bytes available | live tree (hash **MATCH**, `Git LFS fsck OK`), `rebuild` snapshot (hash **MATCH**, `fsck OK`), **GitHub** (`REMOTE-HAS`, fetched into scratch, sha256 == OID). **Not in any bundle** — see hazard 5 |
| `venv` / `.venv` / `node_modules` | **0 / 0** |
| Capture bundles on HDD | 31 — one per tree that has commits; the 9 unborn have nothing to bundle |
| Local-branch distribution | 9 trees with **0** branches (unborn), 10 with **1**, **21 with 2** → 40 |
| The 21 second branches | all named **`recovered`** (2026-10-14 rebuild artifact); **absent from GitHub**, but each tree's `git log --branches --not --remotes` is empty, so their *commits* are reachable from remote-tracking refs, and the branch *name* is present in that tree's bundle — **0 of 21 unaccounted** |
| Cron entries referencing either root | none |
| systemd units referencing either root | none |

`viavitae-rebuild-20261014/repos/.github` was verified individually because the `*/`
glob does not see it: `jol:jol` 775, `.git` directory, branch `main`, tip
`9c04033aee731e154e971e130769c387c360616a`, 5 commits, 0 dangling, 0 dirty, 0
untracked, 0 unpushed, origin `https://github.com/Via-Vitae/.github`; its tip equals
the live `/opt/viavitae/repos/.github` tip; the object is present in the live object
store; `Via-Vitae/.github` exists on GitHub (`archived=false`,
`pushed_at=2026-10-26T03:24:50Z`); its bundle
`opt_jol_viavitae-rebuild-20261014_repos_.github.bundle` (29,154 B) is on the HDD.

## Why this delete is not safe to run blind

Six failure modes were found **while preparing this record**, not before starting it.
Each produces a gate (hazards 1–5 → Gates 0, 1, 2, 2b, 5 and 3; the manifest hazard in
the next section → Gate 4). The last two found — the `recovered` branch names and the
LFS bytes — were invisible to every proof that had already been run and passed: the
branch names because earlier analyses walked `HEAD` only, the bytes because a bundle
happily proves itself over a pointer it cannot fill.

### 1. Running the gates as root produces a fake "all clean"

The first gate run was executed under `pkexec`. Every git command returned
`rc=128 fatal: detected dubious ownership in repository` because these repos are owned
by `jol` and git's `safe.directory` check compares ownership to the **invoking** user.
The wrapper had redirected stderr, so the scan reported:

```text
trees with any dangling/unreachable object: 0        ← false
TOTAL dangling objects across both roots:   0        ← false
fully-clean-and-dangling-free trees: 39              ← false
```

A positive control exposed it: the same probe run against the known-dirty live tree
`/opt/jol/repos/obsidian` returned `dirty=0 untracked=0`, which is impossible. Re-run
unprivileged, the same control returns `dirty=4 untracked=37` — 41, exactly the census
figure — and only then do the zeros above become measurements.

> **Gate 0**: the pre-delete verifier MUST refuse to run as uid 0 unless every repo is
> added to a **scoped** `safe.directory`. Never `safe.directory='*'` (security
> anti-pattern, already forbidden in `AGENTS.md` §2.3). A verifier that cannot detect
> dirt must not be allowed to certify cleanliness.

### 2. The `*/` glob silently omits a tree

`*/` does not match `.github`, so any enumeration built on it sees 39 trees and calls
the roots "clean" while a 40th tree goes uninspected — and `rm -rf <root>/*` would also
*leave it behind*, producing a half-retired root that still counts in a future census.

> **Gate 1**: enumerate with `find <root> -mindepth 1 -maxdepth 1` and assert the tree
> count equals **40** before and after. Any count of 39 means the dot-directory was
> skipped.

### 3. The bundle coverage argument is not self-proving

From the 2026-09-11 retirement: `git bundle verify` attests only to *self-consistency*
("records a complete history"); a bundle of an unborn ref restores an **empty**
repository and still verifies. And a `--branches` bundle is blind to dangling objects —
that retirement lost `610c8d31` until `git fsck --lost-found` found it.

> **Gate 2**: coverage is proven by cloning each bundle into a fresh temporary
> directory that does not reference the source, then asserting the recorded tip SHA
> resolves and `ls-tree` matches the recorded manifest. `bundle verify` alone is not
> accepted. Assertion set per tree = **every** `refs/heads/*`, `refs/tags/*` and
> `HEAD` recorded in the manifest — see Gate 2b. For the 9 unborn trees the assertion
> is inverted: `rev-list --all --count` must be `0`, `for-each-ref refs/heads` must be
> empty, and the object store must contain no commits — an empty tree has nothing to
> restore and must not be "verified" as if it did.

### 4. The ancestry proof originally compared default tips only — 21 trees have a second branch

The ancestry analysis walked `HEAD`'s branch. Enumeration with `for-each-ref
refs/heads` shows 21 of the 40 trees carry a **second local branch named `recovered`**
at a different tip (example: `viavitae-qa` has `main` = `3ace752` and `recovered` =
`ae5b599`). `Via-Vitae/viavitae-qa` on GitHub lists `main`, `fix/ci-and-codeql`,
`chore/pnpm-pin-convergence` and dependabot branches — **no `recovered`**.

So `recovered` is a local-only label, and it was not a hole only because two other
probes happened to cover it:

- the provenance gate used `git log --branches --not --remotes`, and `--branches`
  includes **every** local head, so `recovered`'s commits were tested for being pushed
  and returned 0 unpushed;
- the capture used `git bundle create … --all` (`phase-a-capture.sh:192`), and
  `git bundle list-heads` shows each bundle carrying `refs/heads/main`,
  `refs/heads/recovered`, all `refs/remotes/origin/*`, `refs/tags/v0.1.0-scaffold` and
  `HEAD`.

> **Gate 2b**: the **branch name** `recovered` exists nowhere except these 40 trees and
> their 31 bundles. The bundle is therefore the *sole* preserver of 21 ref names, which
> is why the restore drill must assert **every ref in the manifest by name**, not just
> `HEAD`, and why `bundle verify` cannot be the evidence. A drill that restores only
> `HEAD` silently retires 21 branch names and would still report success.

### 5. Git LFS: the bundle preserves pointers, not bytes

Two of the 40 trees are Git LFS repositories. A `git bundle` stores the LFS
**pointer**, never the media. The pointer is an ordinary git blob — measured: 128 bytes,
object `3896ffb1bc9f264d669537b9249fec8a0fb94e93`, `cat-file -t` → `blob`, contents
`version …/spec/v1`, `oid sha256:0aa2788…`, `size 911`. Both prior proofs pass on such a
tree — ancestry, because the pointer is reachable from the commit like any other blob;
provenance, because the pointer is pushed. Neither says anything about the bytes.

Measured, in an isolated clone of `opt_jol_rebuild_viavitae-clients.bundle`:

```text
warning: Clone succeeded, but checkout failed.     (git rc=128)
Error downloading object: clients/_example/assets/README.md (0aa2788):
  Smudge error: ... error initializing custom adapter "lfs-standalone-file" worker 0:
  error creating handler: chdir .../opt_jol_rebuild_viavitae-clients.bundle: not a directory
```

The abort is **partial**, and that is what makes it dangerous. Same scratch clone,
counted off-pipe:

```text
git clone rc              = 128
tracked files in source   =   86
files materialised        =   85
absent file               = clients/_example/assets/README.md  (the LFS path itself)
refs/heads/main           = fac3b30432db231054d9a6d7eba2e9f5ccea59ad   ← arrived
refs/remotes/origin/main  = fac3b30432db231054d9a6d7eba2e9f5ccea59ad   ← arrived
refs/tags/v0.1.0-verified = cdb0236230752263a770815956ac6bfbf728c174   ← arrived
```

Every ref arrives and every ref assertion would pass, while the working tree is missing
the one file whose bytes the bundle never carried. A ref-only drill therefore reports
success against an incomplete restore — the failure mode this hazard exists to prevent,
and it was found only because the drill was executed rather than written.

Resolution for these 2 trees — the bytes are preserved by something other than the
bundle:

| Location | Proof | Verdict |
|---|---|---|
| `/opt/viavitae/repos/viavitae-clients` (live) | `git lfs fsck --objects main` → `Git LFS fsck OK`; object file sha256 == OID, 911 B; working file sha256 == OID | **intact** |
| `/opt/jol/rebuild/viavitae-clients` (snapshot) | same `fsck OK`; object sha256 == OID | **intact** |
| GitHub `Via-Vitae/viavitae-clients` | `git clone` + `git lfs fetch --all` into scratch (rc=0, "2 objects found"); downloaded object sha256 == OID | **intact** |
| Bundles on HDD | pointer only | **not a media source** |

> **Gate 5**: for any LFS-bearing tree, retirement requires the **OID present with
> matching sha256** in at least one surviving location (live tree or remote), proven by
> fetch into scratch — never by ref assertions. `verify-lfs.sh` performs this and
> records it separately from the ref drill, because `DRILL-PASS` does **not** imply the
> bytes survived.

### 6. Sequencing against the migration

`phase-c-copy.sh` maps both roots **onto the new disk**:

```text
m TREE "$O/opt-jol/rebuild"                 "$P/viavitae/workspace/rebuild-20261014"
m TREE "$O/opt-jol/viavitae-rebuild-20261014" "$P/viavitae/workspace/viavitae-rebuild-20261014"
```

`lib.sh` enumerates them with `find … 2>/dev/null`, which **suppresses** an absent root,
while `acc opt-jol rebuild` and `acc opt-jol viavitae-rebuild-20261014` still record
both sources as accounted for in the coverage map. `rsync_one()` only appends the
trailing `src/` form when `[ -d "$src" ]`; a deleted source is therefore passed through
as a bare path and rsync exits non-zero into the per-row log.

**Consequence**: deleting early does not lose commits (they are bundled and on GitHub),
but it breaks the migration's accounting — the map will assert two sources that no
longer exist and C5 coverage will read failures against rows that were retired on
purpose. Retiring **after** Phase E means the new disk holds the copies, so the old
ones become provably redundant rather than merely asserted so.

> **Gate 3**: this change may only execute after Phase C has copied both roots and
> Phase E has verified them on Ubuntu 26.04. Evidence: the Phase E verification report
> path, recorded in *Execution* below. (Code-read from `phase-c-copy.sh:113-115`,
> `lib.sh:288-289`, `rsync_one()`; not exercised by a deletion test.)

## Preservation Manifest (write first, and never regenerate it in place)

`A4-PRUNE-RECOVERY.md` is the cautionary precedent: a `FORCE=1` re-run began with
`: > pruned.txt` and destroyed the only record of which entries had been pruned, making
the pre-prune topology permanently unrecoverable. The same mechanism would erase *what
was here*.

> **Gate 4**: `pre-delete-manifest.txt` is written **before** any deletion, opened with
> `set -o noclobber`, and every subsequent run must rotate to `.prev` (never truncate).
> It records, per tree: path, `.git` kind, origin URL, current branch, tip SHA, commit
> count, dirty/stash/untracked counts, dangling-object count, and the bundle path plus
> its SHA256. `sha256sum -c` over the manifest and bundles must pass before and after.
>
> Because 21 trees carry a second local branch, a per-tree tip row is **not** a complete
> record. `refs-before.txt` is written alongside it, one line per ref for all 40 trees:
> `<path>|<refname>|<objectname>` from `git for-each-ref refs/heads refs/tags`. The
> drill's assertion set is that file, not the tip column.

### What building the manifest got wrong, twice

Gate 4's "40 rows, 11 columns" was asserted in the first draft of this record and was
**false in the file on disk**. Measuring my own claim found two defects in the capture
instrument, and the second one is the more instructive.

**Defect A — one tree became three rows.** The natural fallback idiom is broken for
unborn repositories:

```bash
cur=$(git -C "$sp" rev-parse --abbrev-ref HEAD 2>/dev/null || echo UNBORN)
```

In a repository with no commits, `git rev-parse --abbrev-ref HEAD` writes `HEAD` to
**stdout** *and* exits **128**. The `||` branch therefore does not replace the output —
it **appends** to it, yielding the two-line value `HEAD⏎UNBORN`. Substituting that into a
`|`-delimited row splits it across lines, so `path|clone|origin|` landed on one row and
the remaining columns on the next two. Result: 40 trees → **59 lines**, 27 rows with the
wrong column count, and 9 trees with no path in column 1.

**Defect B — the fix was worse, because it was well-formed.** The replacement guard
tested for an embedded newline with:

```bash
printf '%s' "$out" | grep -q $'\n'      # ALWAYS TRUE — measured rc=0 on a plain 40-hex SHA
```

Bash hands `grep` a pattern containing a real newline, and GNU grep reads an embedded
newline as a **pattern list** — here two empty patterns, and an empty pattern matches
every line. So the guard reported "multi-line" for every single-line value, every field
took its fallback, and all 40 trees were recorded as `UNBORN` / `NO-COMMITS` / `commits=0`.

**Why that matters more than Defect A**: Defect A produced garbage that a structural
check can see. Defect B produced **40 rows, 11 columns, every path present, every row
self-consistent** — and every value wrong. When the validator was aimed at it, the
structural checks all reported zero problems:

```text
rows-with-11-fields-missing=0            rows-without-a-root-path=0
duplicated-paths=0                       commits>0-but-unparsable-tip=0
cur/tip-fallback-disagreements=0
rows-where-no-commits-and-no-bundle-disagree=31   ← the only thing that fired
REFUSE: 31 rows contradict themselves between the commit and fixity columns
REFUSE: positive control has commits but is recorded UNBORN — the fallback fired file-wide
```

Two checks caught it, and neither is a format check:

- **cross-column invariant** — a row has no commits *iff* it has no bundle, since
  `phase-a-capture` could only bundle a ref that existed. Commit-count and fixity are
  independent measurements and must not contradict each other;
- **positive control** — `rebuild/viavitae-clients` provably has commits, so it cannot
  be recorded `UNBORN`, and its tip is pinned to `fac3b30432…`.

This is the same lesson as hazard 1, turned on the tooling written to enforce it: a
verifier must be shown **refusing** something before it is trusted to certify anything.
`check-retire-manifest.sh` is therefore kept separate from the generator so it can be
aimed at known-bad captures. Both defective captures are preserved as fixtures
(`retire-draft/defect-fixtures/`) and all three negative tests return **rc=1** measured
off the pipe; the corrected capture returns **rc=0**.

> **Gate 4b**: the manifest must be validated by *values*, not only by *shape*: (a) every
> data row has exactly 11 fields and column 1 is a root path; (b) `commits>0` ⇒ tip is a
> 40-hex object name; (c) `tip==NO-COMMITS` ⇔ `bundle==""`; (d) a named positive-control
> tree with commits carries its pinned tip and branch; (e) the dirt/dangling counts are
> plain integers — a failed git probe emits `ERR`, never a clean `0`. Checks (c) and (d)
> are load-bearing: (a), (b) and (e) all passed on a wholly wrong file.

A third defect was in the LFS gate itself: `verify-lfs.sh` printed `REMOTE-MISSING` and
`MISMATCH` lines and still exited **0** — a probe that can report a catastrophe and then
report success. It now accumulates `missing_local` / `missing_remote` and exits 1, and it
refuses when zero OIDs are discovered (an empty scan is not a clean scan). Its output
also moved from `/tmp` into `retire-draft/`, because the evidence is needed *after*
reboot and `/tmp` is empty after reboot by construction. Note the piped-`while` trap
avoided there: `printf '%s' "$hits" | while …` runs the loop in a subshell, so its
counter is discarded and `missing_local` would have read 0 no matter what was found.

## Restore Procedure

Restore is a bundle fan-out. This must be **drilled** into a scratch root before the
real deletion is authorised — the 2026-09-11 record's first rollback snippet was wrong
and only running it revealed that.

```bash
# Executable, tested form: .staging/migration-20261111/drill-restore.sh
# (this listing is that logic, not a sketch of it — see "Drill Attempts" below)
export GIT_LFS_SKIP_SMUDGE=1        # ref drill must not fail for a media reason
SCRATCH=$(mktemp -d /tmp/retire-drill.XXXXXX); trap 'rm -rf "$SCRATCH"' EXIT
declare -A BUN
while IFS='|' read -r p _k _o _b _t _c _d _s _u _g bundle; do BUN["$p"]="$bundle"; done \
  < <(tail -n +2 pre-delete-manifest.txt)

while IFS='|' read -r p ref sha; do
  d="$SCRATCH/$(printf '%s' "${p#/}" | tr '/' '_')"
  [ -d "$d" ] || { git bundle verify "${BUN[$p]}" >/dev/null 2>&1 && \
                   git clone --quiet "${BUN[$p]}" "$d"; }
  # a multi-ref clone materialises ONLY HEAD's branch; the rest arrive as
  # refs/remotes/origin/<name>, so assert the ref, then the origin alias
  got=$(git -C "$d" rev-parse --verify "$ref" 2>/dev/null || \
        git -C "$d" rev-parse --verify "refs/remotes/origin/${ref#refs/heads/}" 2>/dev/null || echo MISSING)
  [ "$got" = "$sha" ] || { echo "FAIL $p $ref want=$sha got=$got"; fails=$((fails+1)); }
  # the NAME must also survive as a local head, not only as a remote-tracking ref
  git -C "$d" checkout -q -b "${ref#refs/heads/}" "origin/${ref#refs/heads/}" 2>/dev/null || true
  back=$(git -C "$d" rev-parse --verify "refs/heads/${ref#refs/heads/}" 2>/dev/null || echo MISSING)
  [ "$back" = "$sha" ] || { echo "FAIL local-head $ref = $back"; fails=$((fails+1)); }
  asserts=$((asserts+1))
done < refs-before.txt

# VACUITY GUARD: a drill that asserted nothing is not a passing drill
[ "$asserts" = "$(grep -c . refs-before.txt)" ] || { echo 'REFUSE: not every ref asserted'; exit 1; }
[ "$fails" -eq 0 ] || { echo "REFUSE: $fails failures"; exit 1; }
```

### Drill Attempts (2026-11-12, recorded rather than silently patched)

The drill was **executed** against the real 31 bundles, with the sources still present.
Two runs failed before the passing one, and both causes were real:

| Attempt | Result | Cause | Disposition |
|---|---|---|---|
| 1 | `assertions=58 failures=23` | **Drill bug** — asserted `refs/heads/recovered` in a fresh clone, where only `HEAD`'s branch is materialised; 21 legitimate failures for `recovered` + 2 for clients | Fixed by asserting the ref, then its `refs/remotes/origin/*` alias, then re-creating the local head and re-checking its SHA |
| 2 | `assertions=58 failures=2 refs-without-bundle=2` | **Not a drill bug** — `git clone` of the two `viavitae-clients` bundles aborts at LFS smudge with rc=128, leaving a partial worktree that then breaks `checkout -b` | Fixed by `GIT_LFS_SKIP_SMUDGE=1` for the ref drill, and by adding **Gate 5** (`verify-lfs.sh`) as a separate media gate. Silently skipping smudge without Gate 5 would have hidden a real gap |
| 3 | `clones=31 assertions=60 failures=0 refs-without-bundle=0`, rc=0 | Manifest still malformed (Defect A); the drill never read the broken columns, because it asserts from `refs-before.txt` and unborn trees have no refs | **Passed for the wrong reason** — recorded as a near-miss: a green drill over an unreadable inventory |
| 4 | `clones=31 assertions=60 failures=0 refs-without-bundle=0`, rc=0 | Re-run against the corrected capture (40 rows × 11 columns, `MANIFEST-CHECK-OK`) | **Current evidence** |

```
trees=40 with-bundle=31 no-bundle=9 (expect 40 / 31 / 9)
refs recorded=60 across trees with >=1 ref=31
clones=31 assertions=60 failures=0 refs-without-bundle=0
expected assertions=60 (refs-before.txt lines)
DRILL-PASS — every ref name and SHA reconstructed from bundles in isolation
```

Attempt 3's pass is not a contradiction of attempt 4's re-run: the drill's ref assertions
came from `refs-before.txt`, which was always well-formed (its producer, `for-each-ref`,
was never affected by the unborn-repo bug). What attempt 3 proves is the **bundles**. What
attempt 4 adds is that the **inventory** is now readable too.

This run is a **pre-deletion** drill: it proves the bundles are complete. It does not
yet prove the *post*-deletion path, because the sources were present and `git clone`
can in principle reach alternates. The execution gate re-runs it after deletion into a
scratch root, which is the form the 2026-09-11 record required.

### Draft artifacts produced by this record

| File (under `.staging/migration-20261111/`) | Purpose |
|---|---|
| `build-retire-manifest.sh` | Read-only capture: per-tree state + bundle fixity + every ref. Refuses uid 0; delegates validation. `gitfield`/`gitcount` keep one field per row and emit `ERR` where git itself failed |
| `check-retire-manifest.sh` | Gate 4b validator, separate from the generator so it can be aimed at known-bad captures. Nine checks; proven to refuse both defective captures and a synthetic `dirty=ERR` row |
| `retire-draft/pre-delete-manifest.txt` | **40 rows, 11 columns — validated rc=0** (`.prev` rotation on re-run, never truncate) |
| `retire-draft/refs-before.txt` | 60 rows `path\|refname\|objectname` — the drill's assertion set |
| `retire-draft/bundle-sha256sums.txt` | Fixity over the 31 bundles |
| `retire-draft/defect-fixtures/capture-1-split-rows-59lines.txt` | Negative fixture: Defect A (59 lines). Validator rc=1 |
| `retire-draft/defect-fixtures/capture-2-all-rows-fallback.txt` | Negative fixture: Defect B (40 well-formed, wholly wrong rows). Validator rc=1 |
| `retire-draft/lfs-verify.txt` | Gate 5 evidence; written here rather than `/tmp` so it survives the reboot |
| `drill-restore.sh` | The executed ref drill above; vacuity-guarded |
| `verify-lfs.sh` | LFS OID/sha256 proof, local + remote, via scratch fetch only. Now **exits non-zero** on MISMATCH / REMOTE-MISSING / zero OIDs |

> Cloning a **multi-ref** bundle materialises only `HEAD` as a local branch; every
> other ref arrives as `refs/remotes/origin/*`. This is **load-bearing here**, not
> theoretical: 21 trees carry the second branch `recovered`. Restoring it with a bare
> `git checkout recovered` fails with *unknown revision*; the correct form is
> `git checkout -b recovered origin/recovered`. The drill below therefore asserts every
> ref name from the manifest and re-creates non-default branches explicitly, so that
> `refs/heads/recovered` exists by that exact name after restore.

## Execution

To be completed at execution time. Each row needs command output, not prose. The
*Status* column is filled for what this draft already proved.

| # | Step | Status | Evidence |
|---|---|---|---|
| 1 | Verifier ran unprivileged; obsidian positive control non-zero | ☑ draft | `dirty=4 untracked=37` = census 41 |
| 2 | Tree count == 40 via `find -mindepth 1 -maxdepth 1` | ☑ draft | `enumerated trees: 40` |
| 3 | Manifest + refs + fixity captured pre-delete, rotated not truncated | ☑ draft | 40 rows × 11 cols, `MANIFEST-CHECK-OK` rc=0 / 60 refs / 31 sums |
| 3b | Validator proven to REFUSE both defective captures | ☑ draft | `rc=1` each, measured off the pipe |
| 3c | Reproduction block extracted from this file and run verbatim, **after** the draft probes were deleted | ☑ draft | every stated expectation reproduced — see *Reproducing the Discovery Measurements* |
| 4 | 31 bundles clone-and-compared; 9 unborn asserted empty | ☑ draft | `assertions=60 failures=0` |
| 5 | all 21 `refs/heads/recovered` restored by name and SHA | ☑ draft | included in the 60 |
| 6 | LFS OID sha256 present outside the bundle (Gate 5) | ☑ draft | `oids=1 missing-local=0 missing-remote=0` → `LFS-GATE-PASS`, rc=0 |
| 7 | **Phase C + Phase E complete on the new OS** | ☐ **BLOCKER** | Phase E report path |
| 8 | `git fsck --dangling` == 0 on all 40, re-run at execution time | ☐ | |
| 9 | dirty/stash/untracked == 0 on all 40, re-run at execution time | ☐ | |
| 10 | Drill re-run **post-deletion** into scratch (the real rollback proof) | ☐ | |
| 11 | `.bak.<timestamp>` copies per §0.3, or recorded refusal with reason | ☐ | |
| 12 | GitHub issue number known and recorded | ☐ **BLOCKER** | §0.3 requires issue before change |
| 13 | Fleet-wide reference sweep for both path strings (beyond jol-infrastructure) | ☐ | |
| 14 | Deletion via guarded script (realpath + ref assertions + gates 8/9 re-run) | ☐ | |
| 15 | Post-check: both paths absent; census drops 137 → 97, distinct stays 92 | ☐ | |
| 16 | CHANGELOG entry + DEVIATIONS §1.1 annotation | ☐ | |
| 17 | Record + artifacts demonstrably survive the disk retirement | ☐ | commit/push + confirm Phase C copy set — see Follow-Up 8; the record's only copies are currently on the retiring partition |

## Rollback

| Layer | Restore step | Viability |
|---|---|---|
| 31 trees with commits | Bundle fan-out (Restore Procedure) into the original paths; tips and **all 60 refs** asserted by SHA | **Drill executed 2026-11-12: clones=31, assertions=60, failures=0** |
| 2 LFS-bearing trees (`viavitae-clients` in each root) | Bundle clone returns **rc=128** and writes 85 of 86 tracked files — the LFS path is the absent one. Complete the restore with `git lfs fetch`/`git lfs checkout` from the live tree or GitHub, then re-run `git lfs fsck --pointers` | **Qualified** — rollback is two-step for these 2 trees, single-step for the other 29. A one-step rollback here leaves a silent hole that every ref check passes |
| 9 unborn trees | Recreate the empty directories; no object to restore | Trivial |
| If bundles are unreadable | Re-clone from GitHub — all 31 map to `Via-Vitae/*` and are `archived=false` | Good |
| If Phase E already ran | The new disk holds a full copy at `viavitae/workspace/{rebuild-20261014,viavitae-rebuild-20261014}` | Good |
| Documents | `git revert` the record + CHANGELOG commits | Good |

No Proxmox snapshot applies — this change touches no VM or host. The rollback
equivalent is the bundle set plus the pre-delete manifest.

## Impact Assessment

**(1) Security impact** — Positive and neutral. Removes 40 duplicate checkouts,
shrinking the surface that `git status`-based drift tooling must reason about, and ends
the "which copy is authoritative" ambiguity that produced the 137-vs-89 confusion. No
credential material is present in either root (probed: zero `.env`/`.pem`/`.key`/`token`
files). No secret is being deleted from existence, so no custody loss. AIDE integrity
cannot be used as a gate here: `aide` is **not installed** on this workstation
(`command -v aide` → rc=1; `dpkg -l aide` → no packages found), so §0.3's AIDE step is
recorded as N/A and **must not be marked satisfied**.

**(2) Compliance impact** — SOC 2 CC8.1 satisfied by this record (pre-state, evidence,
gates, drill, rollback, residual findings). ISO 27001 A.5.22 / A.8.10: deletion is
executed against a retained inventory rather than assumed complete. GDPR Art. 5(1)(c)
data minimisation: duplicate copies removed. GDPR Art. 5(1)(e): the 9 unborn trees are
empty scaffolding with no retention value. **No content-level personal-data scan was
performed** — the deleted bytes are, per the ancestry result, subsets of live trees that
remain on disk and on GitHub, so uniqueness is not the ground being relied on.

**(3) Cross-repo dependency impact** — No GitHub repository is deleted, unarchived, or
modified; no remote ref changes; `Via-Vitae`/`journeyoflife-org`/`jolarca-dev` counts
(31/41/17) are untouched. Within this repo, **no tracked file** references either root:
a full-workdir `grep -rIl` matched only ignored `.staging/` migration tooling and its
logs. The consumers are therefore the migration suite (`phase-c-copy.sh`, `lib.sh`,
`analyze-snapshot-{ancestry,provenance}.sh`, `analyze-tree-roles.sh`,
`test-reconciliation.sh`) — all of which must keep working against an *absent* root.
`DEVIATIONS.md` §1.1 and the operator console card cite the 40-tree derivation and will
need a "retired by JOL-RETIRE-20261112-01" annotation rather than a rewrite.
**Scope limit, disclosed**: the reference sweep covered `jol-infrastructure` only. A
fleet-wide sweep for both path strings is a precondition, not an assumption.

**(4) Rollback strategy** — Above. Recoverable to the byte for the 31 bundled trees and
to "empty directory" for the 9 unborn ones; the drill is a gate, not an appendix.

## Issue Text — file before executing (§0.3 requires the issue to exist first)

Title: `Retire stale ViaVitae snapshot roots (/opt/jol/rebuild, /opt/jol/viavitae-rebuild-20261014) — 40 duplicate working trees`

```text
Change ID: JOL-RETIRE-20261112-01
Record:    docs/compliance/evidence/change-record-retire-snapshot-roots-20261112.md
Depends on: migration Phase C (copy) and Phase E (verify) on Ubuntu 26.04

What: delete 40 stale working trees (~44 MB) that duplicate repositories which already
exist live and on GitHub. This is why a filesystem census reported 137 working trees
against GitHub's 31 + 41 + 17 = 89 repositories.

Proof no unique commit is lost:
  ancestry   24 IDENTICAL / 7 BEHIND / 9 UNBORN / 0 unique / 0 orphaned
  provenance 30 SAVED / 9 UNBORN / 1 exception resolved ON-GITHUB / 0 unsaved
  fsck       0 dangling objects across all 40 trees
  working set 0 dirty / 0 stash / 0 untracked on every tree; no credential files

Rollback: 31 capture bundles clone-and-compare to recorded tip SHAs; 9 unborn trees have
no objects to restore. Restore drill is a gate, not an appendix.

Hazards found while drafting — both must be encoded in the deletion tooling:
  1. gates run as root return "dubious ownership" rc=128 per repo and report FAKE zeros;
     a positive control against a known-dirty tree caught it. Run unprivileged, or use
     scoped safe.directory per repo. Never safe.directory='*'.
  2. the "*/" glob does not match repos/.github, so a glob-based enumeration inspects 39
     of 40 trees and `rm -rf */` would leave a half-retired root. Enumerate with
     find -mindepth 1 -maxdepth 1 and assert the count is 40.

Out of scope: the migration plan, live trees, GitHub repos, the 9 linked worktrees.
```

## Follow-Up Actions

1. **Retirement tooling** — fold Gates 0–5 into a re-runnable
   `verify-retirement.sh` alongside the record, in the shape of the precedent's
   `verify-recovery.sh` (exit 0 == evidence reconstructs the state). The scripts
   authored for this draft already implement them individually:
   `build-retire-manifest.sh` (capture), `check-retire-manifest.sh` (Gate 4b validator),
   `drill-restore.sh` (Gate 2/2b ref drill), `verify-lfs.sh` (Gate 5 media gate).
2. **Corrupt LFS objects on the 2026-10-14 emergency/recovery media — OUT OF SCOPE for
   this change, raised separately.** Two copies of the `viavitae-clients` LFS object
   under `/opt/jol/emergency` fail hash-vs-filename:
   `viavitae-FULL-20261014T1435/.../0a/a2/0aa2788…` is 911 B but hashes
   `a04aa973069dd0a9…` (wrong bytes under the correct OID name), and
   `viavitae-20261014/.../0a/a2/0aa2788…` is **0 B** (hash `e3b0c442…` = sha256 of empty).
   `git lfs fsck --objects main` cannot even run there (`rc=2 Git can't resolve ref:
   "main"`), so those repos have a different ref layout too. Phase C maps
   `/opt/jol/emergency` onto the HDD as `viavitae/recovery/emergency-20261014`, so the
   invalid objects **will be copied into the recovery archive** and could later be
   trusted. Recovery-media integrity is its own change record.
3. **Root-owned gate hazard is general** — every snapshot analyzer in the migration
   suite assumes an unprivileged caller; add an explicit uid assertion so a future
   operator running them under `sudo` gets a refusal instead of clean zeros. Implemented
   in `build-retire-manifest.sh`, `check-retire-manifest.sh`, `drill-restore.sh` and
   `verify-lfs.sh`; not yet back-ported to the older analyzers.
4. **`.github` enumeration bug is general** — audit every `*/` glob in the suite for
   dot-directory blindness.
5. **`sync-to-hdd.sh` has two depth-1 blind spots — found while re-sealing for this
   record.** (a) Its `--delete` preflight compares depth-1 *basenames* only, so a
   destination-only **subdirectory** would be deleted without the preflight noticing —
   the very class of loss the preflight exists to prevent. Measured here as safe (the
   mirror held only `__pycache__/` and `.suite-logs/`, both excluded and therefore
   protected from deletion), but the check itself is insufficient. (b) `MANIFEST.sha256`
   covers depth-1 inputs only, so everything under `retire-draft/` — including Gate 4's
   own pre-delete inventory — crossed to the HDD **unsealed** by fixity. Closed for this
   change by `retire-draft/MANIFEST.sha256`, written recursively (`find -type f`, 8 rows,
   `sha256sum -c` rc=0) and mirrored with the rest. The general fix belongs to the suite.
6. **AIDE** — decide whether this workstation should carry an AIDE baseline at all;
   §0.3 assumes a check that currently cannot run here.
7. **Census expectation** — after retirement, `analyze-repo-count.sh` should report 97
   trees / 92 distinct origins. Pin that as a harness assertion so a partial delete is
   detected rather than admired.
8. **This record lives on the disk whose retirement it documents — the durability leg is
   not yet closed.** Measured with `df`: this file, `.staging/migration-20261111/` and
   both snapshot roots all resolve to `/dev/nvme1n1p8` mounted at `/opt/jol` (558.8 G on
   the Samsung SSD 980 PRO 1 TB = `nvme1n1`, the partition being retired). `git status`
   shows the record **untracked**, so GitHub holds no copy; the HDD mirror carries the
   `retire-draft/` artifacts but not this `.md`. Two legs remain: commit and push the
   record, and confirm that Phase C's copy set (`$E/c2/sources.txt`, resolved at run time
   by `evid_init`) covers `/opt/jol/repos/jol-infrastructure`. That copy set was **not
   audited here** — locating `sources.txt` outside a Phase C run found no such file, and
   auditing it belongs to the migration, which is out of scope for this change. An
   evidence file that disappears with the system it describes is not evidence.

## Reproducing the Discovery Measurements

The three throwaway probes used while drafting (`scan-snapshot-roots.sh`,
`scan-controls.sh`, `scan-branch-names.sh`) **were deleted on 2026-11-12** rather than
kept: each carried a defect of its own (the first ran as root and hid its stderr; the
second used the `*/` glob it had been written to investigate), and every measurement they
produced is re-derivable from the sealed artifacts or from a one-liner. Before deleting,
the two preconditions were measured, not assumed: no reference to them existed anywhere
outside the paragraph that claims the deletion (`grep -rIn` over tracked + untracked
`.md`/`.sh` in the repo), and `grep -c 'scan-' MANIFEST.sha256` was **0**, so they were
never sealed and their removal breaks no fixity. They are unregistered scratch under the
gitignored `.staging/`, which is why no `.bak.<timestamp>` copy exists per §0.3.
**Run the commands below as `jol`, never under `sudo`** — see hazard 1.

That re-derivability is a claim, so it was tested the only way that counts: both `bash`
blocks below were extracted from this file by an awk fence scanner (never retyped) and
executed *after* the deletion. Each printed exactly its stated expectation — `4`, `37`,
`9`, `31`, `2 heads -> 21 trees`, `1 heads -> 10 trees`, `MANIFEST-CHECK-OK` with `rc=0`,
the wholly-wrong fixture with `rc=1`, and `oids=1 missing-local=0 missing-remote=0` +
`LFS-GATE-PASS` with `rc=0`. Deleting an instrument is only safe when the measurement
survives it; had any line diverged, this paragraph would have been the thing to correct.

```bash
R=/opt/jol/repos/jol-infrastructure/.staging/migration-20261111/retire-draft
D=/opt/jol/repos/jol-infrastructure/.staging/migration-20261111

# Gate 0 positive control — the probe MUST be able to report non-zero dirt.
# Expected: dirty=4 untracked=37 (census 41). A zero here means the probe is dead.
git -C /opt/jol/repos/obsidian status --porcelain | grep -c '^.[MADRCU]'
git -C /opt/jol/repos/obsidian status --porcelain | grep -c '^??'
```

> The untracked pattern is written literally on purpose. The first draft of this block
> said `grep -c '^\?\?'`, which measures **41** here, not 37: in GNU BRE `\?` is a
> quantifier, so the escaped pair makes the `^` anchor optional and the probe matches
> every porcelain line. The number stays plausible, so nothing announces the bug — this
> is hazard 1 wearing a healthier disguise (a dead probe reporting 41 instead of 0).

```bash
# Gate 1 tree enumeration — must print 40; 39 means the dot-directory was skipped.
for root in /opt/jol/rebuild /opt/jol/viavitae-rebuild-20261014/repos; do
  find "$root" -mindepth 1 -maxdepth 1 -type d | wc -l
done

# Hazard 4 / Gate 2b — the 21 second branches, from the sealed ref list alone.
awk -F'|' '$2 ~ /^refs\/heads\//' "$R/refs-before.txt" | awk -F'|' '{c[$1]++}
  END{for(t in c) n[c[t]]++; for(k in n) printf "%s heads -> %s trees\n", k, n[k]}'
#   expected: 1 heads -> 10 trees, 2 heads -> 21 trees  (+ 9 unborn with no refs = 40)

# Gate 4b — the validator, and its proof that it REFUSES.
bash "$D/check-retire-manifest.sh" "$R/pre-delete-manifest.txt" 40; echo "rc=$?  (expect 0)"
bash "$D/check-retire-manifest.sh" "$R/defect-fixtures/capture-2-all-rows-fallback.txt" 40 >/dev/null 2>&1
echo "rc=$?  (expect 1 — this capture is well-formed and wholly wrong)"

# Gate 5 — LFS bytes, without touching production. OUT is overridden deliberately:
# the script truncates its report and embeds a randomized mktemp path, so a plain
# re-run would rewrite the sealed retire-draft/lfs-verify.txt and break its fixity.
OUT=/tmp/lfs-verify-repro.txt bash "$D/verify-lfs.sh"; echo "rc=$?  (expect 0)"
sed -n '/GATE VERDICT/,$p' /tmp/lfs-verify-repro.txt
#   expected: oids=1 missing-local=0 missing-remote=0, then LFS-GATE-PASS
```

Note the exit codes above are taken from the command itself, **not** from `cmd | tail`:
reading `$?` after a pipeline reports the last element of the pipe. This mistake was
repeated while verifying this very record — an earlier run printed `rc=0` for a validator
that had in fact refused — and is the reason every `rc=` quoted here was re-measured with
`>/dev/null 2>&1; rc=$?`.

## Compliance

- **SOC 2 CC8.1** — Draft record with pre-state, gates, drill requirement, rollback, and
  disclosed limitations; explicitly not self-certifying.
- **SOC 2 CC7.2** — The fake-clean failure mode was detected by a control and recorded
  here rather than suppressed.
- **ISO 27001 A.5.22 / A.8.10** — Deletion against a retained inventory; inventory
  protected against re-run truncation per the A4 lesson.
- **ISO 27001 A.8.13** — No org/tree boundary crossed; `Via-Vitae` assets stay in the
  Via Vitae tree.
- **GDPR Art. 5(1)(c) / 5(1)(e)** — Duplicate and empty scaffolding removed; no unique
  personal data implicated; no content-level scan claimed.
