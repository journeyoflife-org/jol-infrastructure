# CHG-pbs01-producer-namespaces-custos — add custos-hv02 to the watchdog producer planes

**Date:** 2026-12-26  **Change class:** monitoring  **Risk:** LOW (read-only monitor)
**Executor:** `oncall-platform` (human) — this is a repo change; redeploy to pbs01 is separate.

## Why
Reconciling the hv02 backup coverage (storages `custos-pbs01`/`vv-pbs01` created,
316 retargeted to `jol-hv02`) made `custos-hv02/vm/307-311` land real snapshots.
The derived watchdog's `PRODUCER_NAMESPACES` default was `jol-hv02 jolarca-hv02
jolarca-hv03` and does **not** include `custos-hv02`, so gate 5c correctly raised
5 CRITICALs ("present but in neither FRESH_GROUPS nor FROZEN_GROUPS"). Adding the
plane makes those groups derived and monitored.

## Change
`PRODUCER_NAMESPACES` default gains `custos-hv02`.

## Deliberately NOT added
`vv-hv02` is **not** added yet: gate 5d asserts every declared producer namespace
still holds ≥1 archived group, and `vv-hv02` has neither a namespace nor backups
until the human creates the namespace and the vv job runs. Add `vv-hv02` only once
it has landing snapshots, or gate 5d will (correctly) alert on an empty plane.

## Verification
- `bash -n` clean; run `scripts/maintenance/tests/test-pbs01-fresh-derivation.sh`
  and `test-pbs01-gate5b.sh` — must pass unchanged.
- After redeploy: `/usr/local/bin/jol-pbs01-health-check.sh` exits 0 with **0
  CRITICAL** for the custos groups.

## Rollback
Revert the one-line default; redeploy prior script (`09fc117b…` backup retained).
