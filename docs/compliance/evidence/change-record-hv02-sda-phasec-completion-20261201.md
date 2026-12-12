# Change Record CR-20261201-02 — pve-prod-hv02 `/dev/sda` Phase C **completion** (corrected precondition)

> **Issue**: journeyoflife-org/jol-infrastructure **#173** (STEP 5, follow-on to CR-20261201-01)
> **Host**: pve-prod-hv02 (10.60.60.21, VLAN 60, PVE 9.3.1, ext4 root on NVMe)
> **Prepared**: 2026-12-01T17:56:35Z (agent-authored; **NOT executed** — AGENTS.md §0.3: the agent prepares, a human deploys)
> **Supersedes**: the armed gate in CR-20261201-01 §6 (`.staging/hv02-phaseC-diskprep.sh` v3, sha `537b6c53…`)
> **Secrets**: none read, printed or placed in argv at any step (§0.1).
> **Status of this record**: PREPARED. It defines the correction, the offline proof, the
> pre-action re-checks and the operator verification that the completion change must satisfy.
> No filesystem, mount, storage object, fstab line or SMART schedule exists on the host until a
> human runs the approved steps and the postconditions are read back.

## 0. What CR-20261201-01 left, and what this change must NOT redo

CR-20261201-01 §6a (STEP 5 reconciliation, `hv02-storage-baseline-20261201.txt` §22) settled:

| Fact | Measured 2026-12-01 | Consequence for this change |
|---|---|---|
| Phase A (preserve) | done, hash-verified | nothing to redo |
| Phase B (NIST Clear) | **erase PROVEN complete** — 1 000 204 886 016 B copied, six-offset zero sampling `nonzero_bytes=0` | **DO NOT re-run the erasure** (STEP 5 forbids it; it is redundant I/O on an 11 167 h drive) |
| Phase C (build) | **never executed** — no filesystem, no mount, no fstab line, no `hdd-backup` storage | this change is the build, gated by a corrected precondition |

The stall was a defect in CR-20261201-01's **own** gate (SA-6), not a failed erase. That is what this
record corrects.

## A. The corrected precondition — the `rc=0` gate was unsatisfiable

### A.1 The defect

`.staging/hv02-phaseC-diskprep.sh:40` (host ≡ repo, sha `537b6c53…`):

```bash
if ! grep -qx 'rc=0' "$FILL_LOG" 2>/dev/null; then      # never true for a whole-device dd
    log "ABORT: zero fill did not exit 0 — refusing to build on incompletely erased media"
```

A `dd` that fills a block device to its last byte **cannot** exit 0: it ends `rc=1` on
`No space left on device` (ENOSPC) *after* writing every byte. The real `/root/zerofill-20261201.log`
shows exactly `1000204886016 bytes … copied` then `rc=1`. The gate therefore aborted safely (it never
built on bad media, which is why the host is in a clean rather than a half-configured state) but
**converted "erase completed as expected" into a permanent stall** (both logs end at
`2026-12-01T01:38:29Z ABORT`, `jol-hv02-diskprep.service` exited 1).

### A.2 The correction — judge the erase from measured outcome, not the producer's exit code

`grep -qx 'rc=0'` is replaced by a call to **`scripts/maintenance/hv02-erase-proof.sh`** (new in this
change), which classifies the fill from three independent signals and separates the two outcomes the
audit must never conflate:

- **stable disk identity** — the target resolves by serial (`/dev/disk/by-id/ata-ST1000LM024_HN-M101MBB_S30CJ9CF783401`),
  never by the kernel name `sda`;
- **approved full-device byte-count evidence** — dd's `N bytes … copied` (which counts the final
  partial record) vs the authoritative `/sys/block/<dev>/size × 512` = 1 000 204 886 016 B;
- **the recorded verification** — read-only zero sampling across the whole disk (first MiB, the old
  `sda1` superblock, 512 MiB, mid, three-quarters, the **last 16 MiB**).

Verdicts (`hv02-erase-proof.sh` exit codes):

| Verdict | rc | Meaning | Phase C build |
|---|---|---|---|
| `COMPLETE` | 0 | bytes ≥ size and `rc=0` | **allowed** |
| `COMPLETE_END_OF_DEVICE` | 0 | bytes ≥ size and `rc=1` **only on ENOSPC against the target device** | **allowed** (this is the real case) |
| `TRUNCATED` | 2 | bytes < size — a mid-pass stop | **blocked** (byte coverage dominates the exit status) |
| `WRONG_DEVICE` | 3 | the log names another disk, or live serial ≠ target serial | **blocked** |
| `UNEXPECTED_ERROR` | 5 | device covered but `rc≠0` for a non-ENOSPC reason (I/O / medium error / other rc) | **blocked** |
| `UNVERIFIABLE` | 4 | no `rc=` line, no `bytes copied` line, or log unreadable | **blocked** unless every zero sample is 0 |

The fail-safe direction of v3 is **preserved**: any verdict other than a proven-complete one still
aborts. The only behavioural change is that the *legitimate* ENOSPC completion is now recognised.

### A.3 Offline proof of the parser (required before arming)

`scripts/maintenance/tests/test-hv02-erase-proof.sh` feeds synthetic logs + device facts and asserts
each verdict and exit code. It runs **fully offline** (no host, no `dd`, no `/sys`, no credentials) and
locates the parser relative to itself, so `make test-gates` and a direct run agree. Result on the
workstation 2026-12-01:

```
hv02-erase-proof fixtures: 11 passed, 0 failed
```

Cases include the **negative controls** that make the gate meaningful: a truncated fill with an
`Input/output error` (must be `TRUNCATED`), a short fill that still reported a benign `rc=0` (must be
`TRUNCATED` — proving coverage dominates rc, the exact blind spot an rc-only rule would have), a log
for `/dev/sdb` (must be `WRONG_DEVICE`), and full coverage on an I/O error (must be
`UNEXPECTED_ERROR`). The verbatim real `rc=1`-on-ENOSPC log is asserted `COMPLETE_END_OF_DEVICE`.

## B. Pre-action re-checks (run immediately before any fs/mount write)

CR-20261201-01 measured the "nothing uses the mount" precondition true at *reconcile* time (SA-4:
0 guests, `total=13 running=0`, `--typefilter vzdump` → `[]`, `/var/lib/vz/dump` empty, `grep -rn
hdd-backup /etc/pve` rc=1, `lsof` silent). That is a **runtime** attestation and expires; §v4 re-proves
it at execution. The `.staging/hv02-phaseC-diskprep-v4.sh` gate blocks a write unless, at that moment:

1. **Device identity** — `readlink -f` on the Seagate by-id link resolves to a present block device
   whose `MODEL`+`SERIAL` equal the recorded values (a kernel re-enumeration that moved `sda` cannot
   trick it), and `/sys/block/<dev>/size × 512` is captured for the byte-count proof.
2. **Existing data/signatures** — `blkid`/`wipefs` silent on the bare device confirms the erase; a
   foreign signature aborts (never clobber an unexpected volume); an already-`JOL-HV02-BACKUP` volume
   takes the idempotent skip path so re-runs do not destroy their own output.
3. **Running backup/restore tasks** — `pvesh get /nodes/pve-prod-hv02/tasks` must show `running=0` and
   no running `vzdump`; a `QUERY_FAILED` is treated as unproven and aborts (a failed query never reads
   as "safe").

Only after all three (plus the erase proof in §A2 + sampling in §A2) does the script write.

## C. The build (unchanged intent from CR-20261201-01 §6, re-armed as v4)

The designed end state is unchanged and was confirmed valid against installed source in SA-5
(`/usr/share/perl5/PVE/Storage/DirPlugin.pm`): `options()` accepts `path`/`nodes`/`content`/
`is_mountpoint`/`mkdir`; `activate_storage` emits exactly
`directory is expected to be a mount point but is not mounted: '<mp>'`; and because **`mkdir` defaults
to 1**, `is_mountpoint yes` is **mandatory**, not belt-and-braces — without it PVE silently creates
`dump/`+`template/` on `/` and `vzdump` fills the NVMe root (the hv01 incident class).

1. `mkfs.ext4 -L JOL-HV02-BACKUP -m 1` directly on `/dev/sda` (whole disk, no partition table),
   `tune2fs -c 30 -i 180d`. ≈ 921 GiB usable.
2. **UUID fstab** with `defaults,noatime,nofail` + 10 s systemd mount/device timeouts, after
   `/etc/fstab.bak.<ts>`. `nofail` keeps the disk off the boot-critical path (a dead backup drive must
   never take a hypervisor down).
3. `chattr +i` on the empty mountpoint **before** first mount; if mount refuses, the guard is removed
   and recorded — `is_mountpoint` + `nofail` remain the real controls.
4. `pvesm add dir hdd-backup --path /mnt/hdd-backup --content backup --is_mountpoint yes --nodes pve-prod-hv02`
   — **node-scoped** (hv02 only) and **backup content only** (no ISO/vztmpl/snippets/images ever target it).
5. Fail-closed mount gate: with the volume unmounted, `pvesh … /storage/hdd-backup/status` must fail
   with the mountpoint message and nothing may land under `/`.

## D. SMART self-test + health monitoring (SA-7 — a backup drive must not be unmonitored)

SA-7 found the drive `PASSED` at 11 167 h but **no self-test since the erase** and `smartd` running
only the distro `DEVICESCAN` line with **no `-s` schedule** — so a drive whose entire job is holding
backups would get no periodic self-test. Folded into this change:

- **D-1 (in-script)**: v4 §10 starts an immediate `smartctl -t short` on the target and reports
  `smartctl -H`, so the drive is not left untested at hand-off. Non-fatal if a test is already in
  progress.
- **D-2 (operator, separate config change)**: add a `-s (O/04:..../..)24` self-test schedule to the
  `smartd` config for this serial (hv01 runs a 24 h cadence — match it), and install
  `scripts/maintenance/hv02-health-check.sh` as the node watchdog. Editing `/etc/smartd.conf` and
  installing a systemd unit are their own §0.3 actions; they are named here, not performed by Phase C.
- **D-3 (read-back)**: after D-1, `smartctl -l selftest /dev/sda` must show a completed offline test
  dated after the erase.

## E. Operator verification and approvals (the human executor owns these)

This change carries **two distinct approvals** — the prompt requires the live unmount test to be
separately approved, and v4 enforces that with `ALLOW_UNMOUNT_TEST`:

**Approval #1 — the build (steps B, C, D-1).** Pre-conditions the operator verifies, then reads back:

| □ | Check | Command (run as root on pve-prod-hv02) | Expected |
|---|---|---|---|
| 1 | erase proof accepts | `hv02-erase-proof.sh --log /root/zerofill-20261201.log --dev sda --size 1000204886016 --serial S30CJ9CF783401 --actual-serial S30CJ9CF783401` | `VERDICT=COMPLETE_END_OF_DEVICE`, rc 0 |
| 2 | snapshot pre-change | `qm` is N/A here (disk is not a guest); use `cp -a /etc/pve/storage.cfg` + fstab `.bak` | backups exist |
| 3 | dry pass | `DRY_RUN=1 bash hv02-phaseC-diskprep-v4.sh` | log shows identity + erase proof OK, no mutation |
| 4 | filesystem present | `blkid /dev/sda` | `LABEL="JOL-HV02-BACKUP" TYPE="ext4"` |
| 5 | mount by UUID | `findmnt -no TARGET,SOURCE,OPTIONS /mnt/hdd-backup` | ext4, `nofail` visible |
| 6 | storage exists | `pvesh get /storage/hdd-backup --output-format json` | `nodes=pve-prod-hv02`, `content=backup`, `options is_mountpoint=yes` |
| 7 | storage active while mounted | `pvesm status \| grep hdd-backup` | `active` |

**Approval #2 — the live unmount test (CR §C5).** `ALLOW_UNMOUNT_TEST=1` only. This unmounts and
remounts the volume, so it is itself a mount change and must be named on its own; §B is re-run
immediately before it (no restore may be in flight). Expected: with the volume down, the mountpoint
refuses a write and `pvesh … /storage/hdd-backup/status` returns
`directory is expected to be a mount point but is not mounted`; nothing appears under `/`; then it
remounts for service. Until this second approval runs, **the gate is ⚠ UNVERIFIED — manual check
required** (the object will exist but its fail-closed behaviour is unproven).

## F. Scope boundaries carried forward from STEP 5

- **`sdb` (TOSHIBA MQ01ABF050 `83PGS8QDS`) — untouched.** Not referenced by v4 (all access is by
  Seagate serial/by-id); SA-8 proved it unmounted, absent from fstab/`storage.cfg`, not an LVM PV. It
  stays issue #173 open item 1, outside this VM layout.
- **Local-root backup exposure is tracked separately.** While `hdd-backup` is absent, the only
  `backup`-capable storage is `local` on the 96 GiB NVMe root — the latent hv01 root-filling class
  (SA-9, 2B-B3). This change closes it **by completing Phase C**; the interim alternative (remove
  `backup` from `local`'s content list) is its own storage change needing its own approval and is
  recorded under #173, not silently bundled here.
- **Seagate = optional secondary; PBS = main recovery path.** This volume is copy 1, same chassis,
  consumer 5400 rpm media — it satisfies neither 3-2-1 nor ISO A.8.13 alone (CR-20261201-01 §7).
  Off-host PBS (`docs/runbooks/hv02-offsite-pbs-onboarding.md`) remains the primary path; a scheduled
  vzdump job with `prune-backups` and the PBS namespace/key custody are owed **before** any workload
  lands and are not in this change.

## Rollback

The build is reversible and each artefact is stamped:
- `pvesm del hdd-backup`; restore `/etc/fstab` from `/etc/fstab.bak.<ts>`; `umount /mnt/hdd-backup`
  (if mounted) and `chattr -i` if the guard is retained;
- the filesystem may be left (it is empty) or destroyed with `wipefs -a /dev/sda` under a fresh
  identity guard; the erase itself is never re-run;
- `smartd.conf` reverts from its own `.bak`; the health-check unit is `systemctl disable --now`.

## Change History

| Date | Change | Evidence |
|------|--------|----------|
| 2026-12-01T17:56:35Z | **Prepared the reviewed correction to the Phase C precondition (issue #173 STEP 5).** Root cause restated from CR-20261201-01 §6a/SA-6: `hv02-phaseC-diskprep.sh:40` `grep -qx 'rc=0'` is unsatisfiable for a whole-device dd (ends `rc=1` on ENOSPC). Correction: outcome-based proof via new `scripts/maintenance/hv02-erase-proof.sh` (stable identity + byte count + zero sampling), accepting `rc=0` or `rc=1`-with-ENOSPC and blocking `TRUNCATED`/`WRONG_DEVICE`/`UNEXPECTED_ERROR`/`UNVERIFIABLE`; offline-tested by `scripts/maintenance/tests/test-hv02-erase-proof.sh` (11/11 PASS, incl. negative controls). Re-armed build as `.staging/hv02-phaseC-diskprep-v4.sh` with pre-action identity/signature/running-task re-checks, UUID mount + `nofail`, node-scoped backup-only `is_mountpoint` storage, and the live unmount test gated behind a SEPARATE approval (`ALLOW_UNMOUNT_TEST=1`). Added SMART self-test trigger + `smartd -s` schedule to the completion plan. Erasure NOT re-run (proven complete); `sdb` Toshiba untouched; local-root backup exposure tracked separately; PBS stays the main path, Seagate optional secondary. **No host mutation — this record is PREPARED ONLY, awaiting operator approval + read-back.** No CHANGELOG row (lands only when the change executes, per CR-20261201-01 stance) | this file; `hv02-storage-baseline-20261201.txt` §22 SA-1…SA-9; `change-record-hv02-sda-backup-disk-20261201.md` §6a; `scripts/maintenance/hv02-erase-proof.sh`; `scripts/maintenance/tests/test-hv02-erase-proof.sh`; `.staging/hv02-phaseC-diskprep-v4.sh` |
