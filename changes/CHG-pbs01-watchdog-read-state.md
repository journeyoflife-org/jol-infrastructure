# CHG-pbs01-watchdog-read-state — gate 4 must distinguish "no job" from "could not ask"

**Date:** 2026-12-26  ·  **Status:** proposed  ·  **Repository:** journeyoflife-org/jol-infrastructure

## 1. Executor role

platform owner (agent authored the patch and the fixture; the deploy step on `pbs01` is executed by a
human, because pbs01 has no git binary and the target is a production monitoring script).

## 2. Approver role

platform owner. ADR-012 records no eligible independent reviewer in this organisation; approval is
therefore the owner's dated decision, not a second account.

## 3. Target environment and device list

| Item | Value |
|---|---|
| Host | `pbs01` (Proxmox Backup Server 4.2.14-1, `pbs-store`, `/backup-pool`) |
| Tracked file | `scripts/maintenance/pbs01-health-check.sh` (473 → 502 lines on this branch) |
| Deployed file | `/usr/local/bin/jol-pbs01-health-check.sh` |
| Trigger | `/etc/cron.d/jol-pbs01-health` → `15 6 * * * root …` (there is **no** systemd timer) |
| Consumer | workstation `scripts/maintenance/fleet-health-pull.sh` line 63 (`pbs01\|/usr/local/bin/…`) → `notify-send -u critical` |
| Guests affected | none. The watchdog is read-only w.r.t. backups; no PBS state is mutated by gate 4 |

## 4. Maintenance window and expected duration

No window required. Deploy is a file replacement taking seconds; the change alters only which message the
watchdog prints when a PBS verb misbehaves. Next scheduled evaluation: the following 06:15 local run.

## 5. Pre-flight checks

```bash
# pbs01
[ "$(hostname)" = pbs01 ] || { echo "WRONG HOST: $(hostname)"; exit 1; }
sha256sum /usr/local/bin/jol-pbs01-health-check.sh
grep -n 'PRUNE_N=' /usr/local/bin/jol-pbs01-health-check.sh
ls -l /etc/cron.d/jol-pbs01-health; tail -c 1 /etc/cron.d/jol-pbs01-health | od -An -tx1   # must be 0a
```

Proved before authoring (2026-12-26): `origin/main` blob `daa102895b4e…` 28199 B and the deployed
`/usr/local/bin/jol-pbs01-health-check.sh` `daa102895b4e…` 28199 B are **byte-identical**, so `main` is the
correct base and the deploy is a forward step, not an overwrite of untracked node edits.

## 6. Apply steps (ordered, idempotent)

1. Merge this PR (squash) → `main`.
2. `pbs01`: copy the old deployed file aside **before** replacing it (step 5's sha is the rollback anchor):
   `cp -a /usr/local/bin/jol-pbs01-health-check.sh /usr/local/bin/jol-pbs01-health-check.sh.bak-$(date +%Y%m%d)`
3. Copy the merged file to `/usr/local/bin/jol-pbs01-health-check.sh`, `chmod 0755`, keep `root:root`.
4. Prove the deployed sha equals the merged blob (§7).

## 7. Verification and success criteria

```bash
# pbs01
bash -n /usr/local/bin/jol-pbs01-health-check.sh && echo "syntax OK"
sha256sum /usr/local/bin/jol-pbs01-health-check.sh          # must equal the merged blob
/usr/local/bin/jol-pbs01-health-check.sh | grep -E "jobs: prune=|jobs: verify=|UNVERIFIED|no prune job"
```

Success = the run prints `jobs: prune=N` and `jobs: verify=N` with real numbers, and **no** `UNVERIFIED`
line; `pbs-store` genuinely has both jobs (`pbs-store-prune` disabled, `pbs-store-verify` monthly), so a
healthy read is the expected steady state.

## 8. Stop conditions

- Deployed sha ≠ merged blob → restore the `.bak` copy and stop.
- Script exits non-zero on a manual run → restore `.bak`; do not debug on the live backup host.
- The puller reports `no completion marker — gate coverage UNVERIFIED` after the next run → the script is
  aborting earlier than gate 4; restore `.bak` and investigate separately.

## 9. Recovery path (worst case)

The previous deployed file is retained as `.bak-<date>` (§6.2) and is byte-recoverable from `main`
(`git show <merge>:scripts/maintenance/pbs01-health-check.sh`). Neither path touches backup data, PBS
configuration or the datastore. Worst case = one missed daily watchdog run until redeploy.

## 10. Rollback owner and deadline

Rollback owner: platform owner. Deadline: immediately on any §8 trigger; no time pressure otherwise,
because the change cannot cause data loss — only a different alert string.

---

## 11. What was wrong, and the proof

Gate 4 (retention + integrity jobs exist) parsed PBS output as:

```bash
PRUNE_N="$(proxmox-backup-manager prune-job list --output-format json 2>/dev/null | grep -o "\"id\"" | wc -l | tr -d ' ')"
(( ${PRUNE_N:-0} > 0 )) || alert "no prune job on ${DATASTORE} — snapshots accumulate until the pool fills (retention undefined)"
```

`2>/dev/null` discards the error, the pipeline's exit status is that of `wc`, and `${PRUNE_N:-0}` converts
an empty result to `0`. **A failed query is therefore indistinguishable from a genuine absence of jobs**,
and the watchdog escalates a CRITICAL asserting the retention job does not exist.

Demonstrated against the committed code, not described: the region was extracted from `origin/main` and
sourced with `proxmox-backup-manager` stubbed to `return 1` (a service that will not answer). Output:

```
CRITICAL: no prune job on pbs-store — snapshots accumulate until the pool fills (retention undefined)
CRITICAL: no verify job on pbs-store — backup readability is never proven, only assumed (A.8.13)
```

Both statements are **false** — `pbs-store` does have those jobs. This is the `declared is not enforced`
family: a monitor that appears to protect retention while being able to fabricate its worst finding.

## 12. The fix

`classify_job_list` separates three states and the caller maps each to its own message:

| State | Condition | Watchdog output |
|---|---|---|
| `present` | non-empty JSON array with `id` fields | `info "jobs: prune=N"` (unchanged wording) |
| `absent` | array is literally `[]` | the **original** CRITICAL texts, verbatim, so alert-signature dedupe in the puller is undisturbed |
| `unverified` | verb failed / no output / non-array / array without `id` | `… retention state UNVERIFIED (not assumed absent)` |

The wording deliberately mirrors gate 3's established discipline (`UNVERIFIED (not assumed scheduled)`).
The fourth state matters as much as the second: if Proxmox renames `id`, the old parser would report
"no jobs"; the new one reports **parser blindness**, which is the truth and is actionable.

## 13. Test

`scripts/maintenance/tests/test-pbs01-gate4-readstate.sh` — 17 assertions across six modes, running the
**actual committed region** (extracted by `awk`, with a guard that fails the fixture if the classifier is
absent, so a future refactor cannot make it pass vacuously):

| Case | Asserts |
|---|---|
| T1 healthy | counts parsed (`prune=2`, `verify=1`), zero CRITICALs |
| T2 `[]` | genuine-absence texts emitted **verbatim**; nothing labelled UNVERIFIED |
| T3 verb fails | **must not** claim "no prune job"; must name the verb; both states UNVERIFIED; still 2 CRITICALs (never silent) |
| T4 rc=0 no output | UNVERIFIED, not absence |
| T5 prose output | "not a JSON array", not absence |
| T6 schema drift | "carries no id field", not absence |

Full suite after the change: **17 fixtures, 0 failing** (`test-backup-timer-units` 15, `test-doc-claims` 22,
`test-fleet-health-pull-count` 21, `test-fleet-health-timer-unit` 28, `test-home-migration` 66,
`test-hv02-alert-rules` 30, `test-hv02-erase-proof` 11, `test-installer-guard` 26,
`test-pbs01-fresh-derivation` all, `test-pbs01-gate3` 15, **new gate 4** 17, `test-pbs01-gate5b` all,
`test-pve-rotate-order` 8, `test-pve-rotate-verify` 15, `test-workstation-capacity` 101,
`test-worktree-fence` 30, `test-write-bench` 47). `shellcheck -S warning`: 0 findings on both files.

## 14. Incidental findings, deliberately not fixed here

1. **Correction supersedes this item twice over — see §14a.** The first draft said only these two fixtures
   never run in CI; the rewrite said **no** fixture runs in CI. **The second claim was also wrong**, and this
   record now carries the retraction as evidence of how a bad grep becomes a confident compliance finding.

## 14a. Retraction 2026-12-26 — CI *does* execute the fixtures; my grep was blind, not the pipeline

`infra-validate.yml`'s **`changelog-guard`** job (📋 *CC8.1 Record + Gate Fixtures*) runs
**`make test-gates`** at lines **66–67**, and `Makefile:63` defines that target to glob
`scripts/maintenance/tests/test-*.sh`, running each independently and collecting all failures — it was
hardened on **2026-12-12** for exactly that reason. Verified live on this PR's checks: job step 4
*"Watchdog / helper gate fixtures (must be able to fail)"* → **success**.

**How I got it wrong:** I searched the workflow for `maintenance/tests` and `.sh`. The invocation is a bare
`make test-gates`, containing neither string, so existing enforcement matched nothing and I reported its
absence. A **zero from the probe is not a zero from the world** — the same class as the
`NO .--prune-backups` pattern (`.` where the text has a space) and the `origin/main~3` negative control whose
two revisions turned out byte-identical.

What survives of the original observation: the two orphaned fixtures are genuinely absent from `main`
(`test-pbs01-gate10.sh` aborts because `main` has gates 0–9 and no gate 10; the two
`test-home-migration-e2e.sh` variants score 62/99 and 43/43 because `migrate-home-to-jolhome.sh` is 664 lines
on `main` versus 2255 on its branch), and both are reachable only via unmerged branches plus `protect/*`
tags. But that is a **feature-landing** gap, not a coverage gap — had CI not run the suite, those failing
fixtures would have been silent rather than safely irrelevant.

2. **`test-pve-rotate-order.sh` defaults `TARGET` to a CWD-relative path** and falls back to
   `cat > "$T"` (reading stdin) when the file is missing — so invoked from the wrong directory it either
   hangs or reports 8 spurious failures. Observed while running the suite. A `[[ -r ]] || exit 2` guard,
   as used in `test-pbs01-gate5b.sh`, would make it fail loudly instead.
