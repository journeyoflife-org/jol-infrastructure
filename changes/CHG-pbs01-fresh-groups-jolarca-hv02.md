# CHG-pbs01-fresh-groups-jolarca-hv02

- **Title**: Add live groups `ns/jolarca-hv02/vm/{312,313,314}` to the pbs01 watchdog's `FRESH_GROUPS`
- **Severity**: MEDIUM — no data was at risk; a **monitoring blind spot** was
- **Finding ref**: raised by gate 5c of `scripts/maintenance/pbs01-health-check.sh` itself
  (`archived group … present on pbs-store but appears in NEITHER FRESH_GROUPS nor
  FROZEN_GROUPS`), alerting continuously for ~68 h before triage
- **Host**: pbs01 — script `scripts/maintenance/pbs01-health-check.sh` (deployed copy
  `/usr/local/bin/jol-pbs01-health-check.sh`)

## Decision and the evidence behind it

Gate 5c deliberately offers two dispositions — *add to FRESH_GROUPS (live producer)* or
*retire via an erasure-log entry*. **FRESH_GROUPS was chosen.** This was not the
default choice; it was decided on measurement:

| Evidence | Measured value | Implication |
| --- | --- | --- |
Snapshot recency (directory name, not mtime) | `2026-12-24T02:10:07Z` / `02:10:18Z` / `02:10:47Z` — **today** | producers are landing backups |
Snapshot count per group | 3 each, spanning 2026-12-22 → 2026-12-24 | nightly cadence, consistent with `jolarca-hv02-nightly` at 04:10 EET |
Group owner file | `backup-jolarcahv02@pbs!hv02-push` on all three | an **active** push principal, not an orphaned one |
Source guests | VMIDs 312-314 present and `running` on pve-prod-hv02 | the producer plane still exists |
Namespace census | `ns/jolarca-hv02` holds exactly these 3 groups | no unrelated residue in the namespace |

Retirement was therefore **rejected**: these are not archives of a decommissioned host. The
2026-12-21 `FROZEN_GROUPS` retirement (jol-hv01 / jol-llm full wipe) is the precedent for the
opposite case and does not apply here — that one had no live source by definition.

**Root cause of the alert**: the `FRESH_GROUPS` default was authored for `ns/jol-hv02/vm/301-303`
and `ns/jolarca-hv03/vm/210-217` and never extended when the JolArca trio was placed on hv02.
So gate 5c behaved **correctly** — this is the sensor working, not a false positive. The backups
were landing all along; what was missing was any check that they would keep landing, which is
exactly the failure class that let hv01's stopped backups go unnoticed.

## Impact if not done

Three production guests' backup retention is unobserved. A silent stop of
`jolarca-hv02-nightly` — the exact scenario recorded for hv01 — would not be detected by gate 5a
because these groups are not enumerated there.

## Commands to run

```bash
# RUNS ON the workstation — prove the fix before touching the node (env override, no file edit)
ssh pbs01 'FRESH_GROUPS="ns/jol-hv02/vm/301 ns/jol-hv02/vm/302 ns/jol-hv02/vm/303 ns/jolarca-hv02/vm/312 ns/jolarca-hv02/vm/313 ns/jolarca-hv02/vm/314 ns/jolarca-hv03/vm/210 ns/jolarca-hv03/vm/211 ns/jolarca-hv03/vm/212 ns/jolarca-hv03/vm/213 ns/jolarca-hv03/vm/214 ns/jolarca-hv03/vm/215 ns/jolarca-hv03/vm/216 ns/jolarca-hv03/vm/217" /usr/local/bin/jol-pbs01-health-check.sh; echo rc=$?'

# DEPLOY: back up the node copy, then install the tracked script and verify it matches
ssh pbs01 'cp -a /usr/local/bin/jol-pbs01-health-check.sh         /root/jol-pbs01-health-check.sh.bak.$(date -u +%Y%m%dT%H%M%SZ)'
# then transfer scripts/maintenance/pbs01-health-check.sh to that path, chmod 0750 root:root,
# run 'bash -n' on it, and confirm its sha256 equals the tracked file's
```

## Verification (all executed 2026-12-24)

| Step | Result |
| --- | --- |
Baseline, unmodified script | `rc=1`, **3** `CRITICAL: ` records — reproduced the alert |
Same run with the groups added via env override | **`rc=0`, 0 CRITICALs** |
New alerts introduced by the addition | **none** — `grep -E "31[234]"` on the fixed run is empty |
RPO headroom | newest snapshot 18.6 h old against `RPO_MAX_HOURS=26` |
Existing fixture suite `scripts/maintenance/tests/test-pbs01-gate5b.sh` | **ALL FIXTURE CHECKS PASSED**, incl. T8 (stale FRESH group still raises STALE), T9 (retired-empty FROZEN behaves as documented), T10 (present group in FRESH_GROUPS → silent; in neither → CRITICAL) |
Deployed-vs-tracked drift before the change | **none** — both `sha256 bab6dde5…`, 22489 bytes, `diff` 0 lines |

## Rollback

Restore the pre-change script from `/root/jol-pbs01-health-check.sh.bak.<ts>` on pbs01 (gate 5c
will re-raise the same three CRITICALs, which is the correct signal for an unlisted group), and
revert this commit.

## Window

Any — read-only monitoring change. No backup data, schedule, ACL or retention setting is altered.

## Residual / honesty

- **This closes a blind spot, not a data-loss incident.** No snapshot was missing or stale.
- **Coverage is still hand-maintained.** Gate 5c catches *present-but-unlisted*, which is why this
  fired at all; it cannot catch a group that stops being written *and* is deleted. A
  producer-derived enumeration (build `FRESH_GROUPS` from `pbs-sync-jobs`/`jobs.cfg` or the
  namespace census) would remove this class of drift; recorded as a follow-up rather than
  implemented here to keep this change reviewable.
- **Related but separate**: `custos-arcae-control` plan `20261224-hv02-arp-pin-removal` P7 recorded
  312-314 as backup-covered from `jobs.cfg` alone. That was verified against job definitions, not
  retention groups, and is being corrected on the hub side.

- **Approver**: [[@JourneyOfLife]]  Date: ______
