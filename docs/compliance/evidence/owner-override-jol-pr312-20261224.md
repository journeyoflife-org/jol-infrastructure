# Owner Override — Single Occurrence (PR #312)

**Record ID**: JOL-OWNEROVR-20261224-01
**Date**: 2026-12-24
**Repository**: `journeyoflife-org/jol-infrastructure`
**Pull request**: #312 `fix(pbs01): list live JolArca hv02 groups in FRESH_GROUPS`
**Merge commit**: recorded by the merge itself; this file lands with it
**Decision authority**: repository owner (`@JourneyOfLife`), explicitly elected on 2026-12-24
**Executed by**: the owner's automation session acting on that instruction

---

## 1. What was overridden

`journeyoflife-org` operates a **dual-account four-eyes review control** on `main`, established by
`change-record-dual-account-four-eyes-20260916.md`, which states its purpose as *"resolv[ing] the
single-owner PR review deadlock by introducing a second GitHub identity (`IterVitae`) as a
substantive code reviewer, **replacing the procedural owner-admin-bypass pattern**."*

Measured gate state immediately before the override:

| Control | Value |
| --- | --- |
Ruleset `protect-main` | enforcement **active** |
Classic branch protection | `enforce_admins` **enabled** |
`mergeStateStatus` | **BLOCKED** |
`reviewDecision` | empty — no reviews submitted |
Requested reviewers | none until this session; **`IterVitae` requested 2026-12-24** |
Ruleset `bypass_actors` | one entry: `actor_type=RepositoryRole`, `bypass_mode=always` |

That last row is why an admin merge was technically available. **Technical availability was not
treated as authorisation**; the owner was asked explicitly and elected a recorded one-time override
rather than a silent bypass.

## 2. Scope of the override

**This override covers PR #312 only.** It is not a standing authorisation, does not extend to any
other repository in `journeyoflife-org`, and does not amend the four-eyes control. `ADR-0008` in
`custos-arcae-control` is a **different organisation's** governance record and was **not** relied on
here.

## 3. Why an override rather than waiting

- The change is already **deployed and running on pbs01**, so the repo was the only party still
  unaware of production reality.
- `origin/main` understated pbs01 by **12 lines** and listed **11** `FRESH_GROUPS` entries against the
  **14** actually in force — meaning `main` did not describe the retention monitoring it owns.
- The underlying condition is a **live, previously unanswered alert** (~68 h) about production
  backups, not a routine feature.
- The change is read-only monitoring with a one-`cp` rollback and a retained pre-change backup.

## 4. Compensating verification (executed, not planned)

| Check | Result |
| --- | --- |
Deployed node copy vs this branch head | `sha256 09fc117bea68730b`, 23216 B, **diff 0 lines** |
`origin/main` before merge | `sha256 bab6dde5c88eed8f`, 22489 B, **diff 12 lines** |
Live watchdog run on pbs01, unmodified invocation | `rc=0`, **0** `CRITICAL: ` records, `HEALTH CHECK COMPLETE` present |
Fixture `scripts/maintenance/tests/test-pbs01-gate5b.sh` | **ALL FIXTURE CHECKS PASSED** |
Fixture `scripts/maintenance/tests/test-fleet-health-pull-count.sh` | **21 passed, 0 failed** |
Pre-change backup retained | `/root/jol-pbs01-health-check.sh.bak.20261224T204728Z` (22489 B, equals the prior `main` blob) |
Fleet pipeline, unattended | `[2026-12-24T21:00:59Z] === fleet health: all hosts OK ===` with a `RECOVERED … ; cleared` event |
Independent substantive review | **NOT OBTAINED** — see residual risk |

## 5. Residual risk stated plainly

- **No second human or second account reviewed this diff.** The four-eyes control was bypassed, not
  satisfied. `@JourneyOfLife` is both author and the recorded decision-maker, so this document is an
  *override record*, not an *approval record*, and must not be read as one in an audit sample.
- The control remains in force for every subsequent PR, and `IterVitae` has been requested here as
  well so a retrospective review is still possible.
- **Follow-up owed**: derive `FRESH_GROUPS` from `jobs.cfg` or the namespace census so this class of
  omission cannot recur silently. Recorded in
  `changes/CHG-pbs01-fresh-groups-jolarca-hv02.md` and in `custos-arcae-control` plan
  `20261224-hv02-arp-pin-removal` §12.

## 6. Rollback

```bash
# RUNS ON pbs01 — restores the pre-change watchdog (identical to the pre-merge main blob)
ssh pbs01 'cp -a /root/jol-pbs01-health-check.sh.bak.20261224T204728Z               /usr/local/bin/jol-pbs01-health-check.sh && chmod 0750 /usr/local/bin/jol-pbs01-health-check.sh'
```
Reverting commit(s) on `main` restores the repository. Gate 5c would then re-raise the same three
CRITICALs — the correct signal for a present-but-unlisted backup group.

## 7. Precedent handling

Treated as a **one-off exception**, not a new normal. Any future need to bypass four-eyes in this org
should create its own dated record beside this one; a pattern of such records is itself a finding that
the four-eyes control is not operable (single-owner org, reviewer invitation outstanding) and should be
escalated rather than repeated.
