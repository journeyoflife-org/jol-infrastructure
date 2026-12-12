# Change Record CR-20261201-01 — pve-prod-hv02 `/dev/sda` retired as mount-gated VZDump storage

> **Issue**: journeyoflife-org/jol-infrastructure **#173**
> **Host**: pve-prod-hv02 (10.60.60.21, VLAN 60, PVE 9.3.1, ext4 root on NVMe)
> **Executed**: 2026-11-30T22:07Z onward (host local `2026-12-01 00:07 EET`, UTC+2)
> **Operator authorisation**: erasure depth, preservation scope and mount semantics were
> offered as choices on 2026-11-30T22:12Z and the recommended option was accepted in each case.
> **Secrets**: none read, printed, transcribed or placed in argv at any step (§0.1).

## 1. Why this disk needed a change record before it needed a filesystem

`/dev/sda` on hv02 arrived undocumented. It is not a spare: it is
**pve-prod-hv01's former evidence/ISO HDD**, proven four independent ways on 2026-11-30.

| Test | hv02 measurement | hv01 record | Result |
|------|------------------|-------------|--------|
| `lsblk -o MODEL,SERIAL` | `ST1000LM024 HN-M101MBB` / `S30CJ9CF783401` | same model, 1 TB 5400 rpm 2.5″ in `docs/servers/pve-prod-hv01.md` §Storage | match |
| `blkid` UUIDs | `sda1 1094ed1c-458e-4bac-b2b9-2c835f9548cc`, `sda2 39c5baab-068f-420c-868c-5b91a08b907f` | `1094ed1c…` → `hdd-iso`, `39c5baab…` → `hdd-archive` | match |
| ext4 superblock `Last mounted on` | `/mnt/hdd-iso`, `/mnt/hdd-archive` | those are the hv01 mount paths | match |
| `sda2` used blocks (139 198 464 − 136 732 902) | 2 465 562 | 2 465 562 in the 2026-10-21 `e2fsck -f -p` output, evidence §3 | identical |

The disk's newest content is `pve-config-20261108.tar.gz` (weekly cron 03:00) and a
`health/` directory whose mtime is 2026-11-10 06:00, while its last SMART short self-test on the
previous owner ran at 10 848 power-on hours against 11 151 now — a 303 h (≈12.6 day) gap that
matches hv01 falling off the network around 2026-11-10. Its superblock was clean and mount count 1,
so it was unmounted deliberately, not yanked.

Consequences recorded: hv01 lost both `hdd-iso` and `hdd-archive` roles, the media crossed hosts with
no §0.3 record, and two archives inside it are the key-bearing pair from finding **F-3**.

## 2. SMART health check (read-only) — `sda` is fit to hold backups

`smartctl 7.5 2025-04-30 r5714` on `7.0.14-31-pve`.

| Item | Value |
|------|-------|
| Overall-health self-assessment | **PASSED** |
| `5 Reallocated_Sector_Ct` | 0 (threshold 10) |
| `197 Current_Pending_Sector` | 0 |
| `198 Offline_Uncorrectable` | 0 |
| `196 Reallocated_Event_Count` | 0 |
| SMART Error Log | **No Errors Logged** |
| Self-test executed in-session | `# 1 Short offline — Completed without error`, 00 % remaining, at 11 151 h |
| Prior self-tests | nine consecutive `Completed without error` at 24 h cadence (hv01's `smartd`) |
| `9 Power_On_Hours` | 11 151 |
| `12 Power_Cycle_Count` / `4 Start_Stop_Count` | 2 490 / 4 848 |
| `225 Load_Cycle_Count` | 150 592 (head-unload tally on a 2.5″ green drive — watch, not a fault) |
| `191 G-Sense_Error_Rate` | 3 570 shock events — consistent with the drive having been handled and moved |
| `199 UDMA_CRC_Error_Count` | 1 (single cable-class event) |
| `194 Temperature_Celsius` | 20 °C now, min/max 3 / 47 |
| Identity | firmware `2BA30001`, 1 000 204 886 016 bytes, 512 logical / 4096 physical, SATA 3.0 negotiating 6.0 Gb/s, 5400 rpm |
| ATA security | `supported: enhanced erase`, not locked, **frozen**, drive quotes 214 min |

**Verdict**: healthy enough for a backup role. The `frozen` ATA security state is why a firmware purge
was rejected in favour of an in-band single-pass zero fill — unfreezing needs a SATA re-seat or an S3
cycle, and this board has no IPMI/BMC.

## 3. Phase A — pre-change capture and preservation (non-destructive)

Script `.staging/hv02-phaseA-preserve.sh`, run as `ssh root@10.60.60.21 'bash -s'` at
2026-11-30T22:13Z. Refused to proceed unless `hostname` was `pve-prod-hv02` and uid was 0.

1. Pre-change copies (`700`) → `/root/prechange-hv02-backupdisk-20261201-0120/`:
   `fstab`, `/etc/pve/storage.cfg`, `smartd.conf`.
2. Read-only inspection mounts `/mnt/aud-sda1`, `/mnt/aud-sda2` — released again afterwards.
   Verified non-intrusive: after the probe `sda2` still reported `state clean`,
   `Last mount time Wed Oct 21 15:23:31 2026`, `Mount count 1`, i.e. unchanged.
3. Actual occupancy measured on the read-only mounts (my earlier `debugfs`+`awk` size probe was
   **wrong** — it summed the gid column, reported `bytes=0`, and is recorded here as a probe defect):

   | Tree | Size | Files |
   |------|------|-------|
   | `sda1:/template/iso/noble-server-cloudimg-amd64.img` | 624 105 472 B (596 MiB) | 1 |
   | `sda1:/dump`, `/images`, `/lost+found` | 4.0 K / 4.0 K / 16 K | — |
   | `sda2:/config-backup` | 820 K | 6 tarballs |
   | `sda2:/health` | 472 K | 74 logs + `ALERTS.log` |
   | `sda2:/system` | 64 K | prechange rollback copies |
   | `sda2:/access`, `/mcp` | 4.0 K each | **empty** |
   | **visible total** | **≈ 597 MiB** | 87 + 1 files |

   `sda2` nonetheless reports 2 465 562 allocated blocks ≈ 9.4 GiB, so roughly **8.8 GiB of
   previously deleted content is still on the media** — the reason a logical wipe was insufficient.
4. Provisioning media preserved **onto the NVMe**, into the PVE `local` dir storage:
   `/var/lib/vz/template/iso/noble-server-cloudimg-amd64.img`,
   SHA256 `d1940f7d69d343355e183dff1e08a59852d32e7309baa7a4bad8365b11b005ac` — identical to the value
   recorded in `docs/servers/pve-prod-hv01.md` and to the documented SHA, so the copy is proven.
5. Post-fix evidence staged `/root/preserved-hv01-evidence-20261201-0120/` (`700`), pulled to the
   workstation at `/opt/projects/journeyoflife/scratch/hv01-evidence-from-hv02-sda-20261201/`:
   **85 files, 1.1 MiB, 0 world-readable, 0 world-readable directories**, and the two key-bearing
   archives excluded by an explicit `rm -f` guard after the copy.

   | Archive (preserved) | SHA256 (source ≡ workstation) |
   |---|---|
   | `pve-config-20261021.tar.gz` | `93fbb43c6aca6b55aa2223adce55dbba474e6b2a582159370bd1cceb57a39d08` |
   | `pve-config-20261025.tar.gz` | `0c0b81bd6f2035e35790fb36074f8070d0cd01240ff2fa5037bc47f386f20f12` |
   | `pve-config-20261101.tar.gz` | `27cbcd5486c21c80b6e0d951ee889a4802f4ac18a8f22b6dcc425b6c420e6af8` |
   | `pve-config-20261108.tar.gz` | `a8ba47aa16801bce230ba2f74958245c510efd93fb89bbf0081ff104223e0db7` |

6. Key-bearing pair — **content never read**, names and hashes recorded so the destruction is
   auditable (F-3 option (a)):
   - `pve-config-20261011.tar.gz` SHA256 `7eb7c4bc26ebf540c0fdae86ca376104fabb01861c0dd8989d02292926b3efd9`
   - `pve-config-20261018.tar.gz` SHA256 `f3311855a706f3ade5945d094479cefce7f83e4bacd61a325feec0ebb9a26f60`
   - key-entry names present in each: `etc/pve/pve-root-ca.pem`, `etc/pve/priv/`,
     `etc/pve/priv/pve-root-ca.key`, `etc/pve/priv/pve-root-ca.srl`, `etc/pve/priv/authorized_keys`,
     `etc/pve/priv/authkey.key`, `etc/pve/priv/lock/`, `etc/pve/priv/acme/`, `etc/pve/pve-www.key`,
     `etc/pve/nodes/pve/pve-ssl.key`, `etc/pve/nodes/pve/pve-ssl.pem`,
     `etc/pve/nodes/pve-prod-hv01/pve-ssl.key`, `etc/pve/nodes/pve-prod-hv01/pve-ssl.pem`

## 4. ⚠ UNVERIFIED before the destructive step

- **Off-host copies on pbs01 could not be re-verified from here.** The workstation gets
  `ssh: connect to host 10.10.10.30 port 22: No route to host`; hv01 (`10.60.60.20`) is likewise
  `No route to host`. hv02 **does** reach pbs01 (`10.10.10.30` ping 0 % loss / 0.756 ms avg,
  `8007/tcp` OPEN) but holds no PBS credential, and acquiring one is an operator-only act.
  Mitigation actually in hand: the four post-fix archives plus 85 evidence files are hash-verified on
  the workstation, and the destroyed pair is the one F-3 recommended deleting.
- `docs/compliance/evidence/hv01-backup-baseline-20261031.txt` records nightly pxar pushes of
  `/mnt/hdd-archive` to pbs01 since 2026-10-25, so `pve-config-20261025/1101/1108` should also exist
  on pbs01. That remains a documentary inference, not a re-measurement.

## 5. Phase B — NIST SP 800-88 `Clear` (single pass of zeros)

`.staging/hv02-phaseB-zerofill.sh` → transient unit **`jol-hv02-zerofill`**, started
`2026-11-30T22:13:56Z` (host local 00:13:56 EET):

```
ionice -c3 dd if=/dev/zero of=/dev/sda bs=16M oflag=direct
```

Guards that had to pass before any write: hostname, uid 0, `MODEL` **and** `SERIAL` equal to
`ST1000LM024 HN-M101MBB` / `S30CJ9CF783401` (identity by serial, never by a device name the kernel
may re-assign), no mountpoint on `sda`, and `/` proven to live on `nvme0n1`.

Measured rate 22:14:07Z → 22:15:52Z: 7.90 GB → 12.90 GB → **≈ 110 MB/s**, so ≈ 2 h 25 m for the whole
device (ETA ≈ `2026-12-01T00:45Z`). Host load during the fill stayed ≈ 1.0 under the idle I/O class.
Completion publishes `/root/zerofill-20261201.done` and dd's stats land in
`/root/zerofill-20261201.log`. ⚠ Retrospective correction: for a fill of an entire block device the
terminal state is `rc=1` on `No space left on device` **after** every byte has been written — "done"
and "rc=0" are not the same claim, and §6a records what conflating them cost.

## 6. Phase C — whole-disk filesystem, mount gate, PVE storage (**result recorded in §6a: never executed**)

**Design revision 2026-11-30T22:28Z**: the operator's instruction is a directory storage over
**the entire disk**, so phase C (v2) writes **one ext4 filesystem directly on `/dev/sda` with no
partition table at all** — the earlier draft (`sgdisk` GPT + `sda1`) was stopped before it could run
and the armed unit was replaced. This is clean here precisely because the phase-B pass destroyed the
old two-partition layout; the zero fill also leaves no stale signature for `blkid` to misread.

`.staging/hv02-phaseC-diskprep.sh` (v3) — sha256 `537b6c5326100da3a5ee2717b6f7a7a7e6fde924b6f4803c6141b0e14084f8c1`,
installed on the host as `/root/hv02-phaseC-diskprep.sh` (sha verified identical, `bash -n` clean both
ends) and armed as transient unit **`jol-hv02-diskprep`**. The unit first holds until the done marker
appears, runs a **dry pass** to `/var/log/jol-hv02/diskprep-dry.log`, then the real pass to
`/var/log/jol-hv02/diskprep-20261201.log`. **v3 added a gate found while reviewing v2**: phase B
publishes `/root/zerofill-20261201.done` whether or not `dd` succeeded, so the marker alone would let
the rebuild proceed on media whose erase failed mid-pass. v3 now requires a literal `rc=0` line in
`/root/zerofill-20261201.log` and aborts otherwise. Real steps:

1. `wipefs -a /dev/sda` **only if no signature exists** (an unconditional wipe would destroy the new
   filesystem on an idempotent re-run — found while reviewing my own script), `partprobe`,
   `udevadm settle`, then assert `lsblk` reports **zero child partitions**.
2. `mkfs.ext4 -L JOL-HV02-BACKUP -m 1 /dev/sda` + `tune2fs -c 30 -i 180d` (fleet integrity policy).
3. fstab line by **UUID** of `/dev/sda`: `defaults,noatime,nofail,x-systemd.mount-timeout=10s,x-systemd.device-timeout=10s 0 2`,
   after `/etc/fstab.bak.<ts>`.
4. `chattr +i` on the empty mountpoint **before** the first mount; if `mount` refuses, the guard is
   removed, that outcome recorded, and `is_mountpoint` remains the control.
5. `pvesm add dir hdd-backup --path /mnt/hdd-backup --content backup --is_mountpoint yes --nodes pve-prod-hv02`
   — `backup` content only, so no ISO/vztmpl/snippets/images can ever target it.
6. Verification and the **negative test**: with the filesystem unmounted, the mountpoint must refuse a
   write and `pvesh get /nodes/pve-prod-hv02/storage/hdd-backup/status` must fail with
   `directory is expected to be a mount point but is not mounted`, and nothing may appear under `/`.

**Capacity note for a whole-disk volume**: `-m 1` reserves 1 % (5400 rpm HDD, no other filesystem
shares it), leaving ≈ 921 GiB usable for `vzdump` files.

Log: `/var/log/jol-hv02/diskprep-20261201.log`. Result to be appended to this record before the
CHANGELOG row is declared complete.

### 6a. Phase C result — RECORDED: never executed (STEP 5 reconciliation, 2026-12-01T14:29:55Z)

Five read-only probes (14:18:54Z, 14:20:32Z, 14:21:19Z, 14:21:42Z, 14:21:59Z;
`docs/compliance/evidence/hv02-storage-baseline-20261201.txt` §22) settle what this record owed:

| Phase C step | Expected end state | Measured |
|---|---|---|
| 1 wipe/assert no partitions | `sda` bare, no signatures | ✅ already true from phase B — `blkid` rc=2, `wipefs` silent, 0 child partitions |
| 2 `mkfs.ext4 -L JOL-HV02-BACKUP` | ext4 on the whole disk | ❌ **no filesystem at all** |
| 3 fstab by UUID + `.bak` | one line + backup file | ❌ fstab has only the 4 install lines, **no `fstab.bak.*` exists** |
| 4 `chattr +i` + mount | `/mnt/hdd-backup` mounted | ❌ path does not exist, unit `mnt-hdd\x2dbackup.mount` not-found |
| 5 `pvesm add dir hdd-backup …` | node-scoped, `content backup`, `is_mountpoint yes` | ❌ **storage does not exist** — scope therefore UNVERIFIED, not misconfigured |
| 6 negative test | refuse when unmounted | ⛔ never ran (needs a mounted volume; the test itself unmounts/remounts, so it is a mount change needing approval) |

**Why it stalled — a defect in this record's own gate, not a failed erase.** The armed v3 script
(host ≡ repo, sha256 `537b6c53…` verified) requires a literal `rc=0` line in
`/root/zerofill-20261201.log` (line 40) before doing anything. A whole-device `dd` **cannot** exit 0:
it ends on `No space left on device` after writing exactly the device size, and the log shows
`1000204886016 bytes … copied / rc=1` — i.e. all 1 000 204 886 016 bytes. The gate is therefore
unsatisfiable, both logs end at `2026-12-01T01:38:29Z ABORT: zero fill did not exit 0 — refusing to
build on incompletely erased media`, and `jol-hv02-diskprep.service` exited 1 (03:38:29 local). The
gate failed in the **safe** direction — nothing was written to `sda` afterwards, so the host is in a
clean rather than a broken state — but as armed this change can never complete. The erase it was
protecting against is independently **proven complete**: zero sampling at six offsets including the
final 16 MiB returned `nonzero_bytes=0` everywhere. Re-running the erasure is not needed and is
excluded by STEP 5.

**Owed by the completion change (its own approval, §0.3) — now prepared as the SEPARATE change
[CR-20261201-02](change-record-hv02-sda-phasec-completion-20261201.md) (issue #173 STEP 5); it corrects
only the gate below, re-arms the build, and does NOT re-run the erase. Flagged on issue #173:**
(1) replace the `rc=0` assertion with a satisfiable proof rule — bytes-copied ==
`/sys/block/sda/size × 512` (modulo the final partial record) **and** zero sampling, accepting `rc` 0
or 1-with-ENOSPC; (2) re-prove immediately before any mount change that no backup or restore is using
the mount — measured true now: 0 guests, `total=13 running=0` tasks, `--typefilter vzdump` → `[]`,
`/var/lib/vz/dump` empty, no `hdd-backup` reference anywhere under `/etc/pve` (`grep -rn` rc=1);
(3) run steps 2–6 as armed; (4) close the SMART gap found in the same pass — `smartd` runs the distro
`DEVICESCAN` line with **no `-s` self-test schedule**, so a drive intended to hold backups gets no
periodic self-test (last one 11 151 h, before the erase); (5) accept that until this lands hv02 has
no VZDump volume other than `local`, whose `content` still includes `backup` on the 96 GiB NVMe root —
the hv01 root-filling class, latent.

## 7. What this storage is and is not

- It is **copy 1**, on consumer 5400 rpm media inside the same chassis as the VMs it protects.
  It does not satisfy 3-2-1, ISO A.8.13 or the fleet backup gate on its own.
- The PBS datastore on hv02 (namespace per tenant, client-side encryption, key escrowed off-host) and
  a scheduled vzdump job remain owed before any workload lands — the same gate that closed on hv01
  through `docs/runbooks/hv01-storage-backup-reconfiguration.md`.
- Retention on this disk is deliberately **not** configured yet: `prune-backups` is a job-level
  decision and there are no VMs to size it against. Capacity arithmetic to settle before the first
  job: ~916 GiB usable at `−m 1`, against planned guests of 50–100 GiB each.
- `sdb` (TOSHIBA MQ01ABF050 `83PGS8QDS`, 465.8 GiB, single NTFS partition, 14 274 power-on hours;
  re-read 2026-12-01T14:18:54Z = 14 290 h, `PTTYPE="dos"`, `sdb1` ntfs `D4E232BBE232A222`) was **not**
  touched, mounted or enumerated by this change, is absent from fstab and storage.cfg, and is **not an
  LVM PV** (`pvs` lists only `/dev/nvme0n1p3`). Its provenance is still unknown and it is issue #173
  open item 1.

## Change History

| Date | Change | Evidence |
|------|--------|----------|
| 2026-12-01 | Disk identified, SMART-checked, ISO + post-fix evidence preserved, key-bearing pair manifested, NIST Clear zero fill started, phase C armed | this file; issue #173; `/root/prechange-hv02-backupdisk-20261201-0120/`; `/var/log/jol-hv02/` |
| 2026-12-01T14:29:55Z | **Phase C result landed (§6a) — the operation is NOT complete: phase C never executed.** Read-only reconciliation of `/dev/sda`: identity proven four ways (SEAGATE `S30CJ9CF783401`, WWN `0x50004cf20da231a0`, by-id/scsi-udev links), **no filesystem** (`blkid` rc=2, `wipefs` silent, no LABEL), **no mount**, **no fstab line and no `fstab.bak.*`**, **no `hdd-backup` storage** (`pvesh get /storage/hdd-backup` → does not exist; `storage.cfg` is `dir: local` + `lvmthin: local-lvm` only), so node-scoping / `content backup` / `is_mountpoint` are UNVERIFIED — the object is absent, not misconfigured. The **erase is proven complete** (six-offset zero sampling incl. the final 16 MiB → `nonzero_bytes=0`; 1 000 204 886 016 B copied) and must not be re-run. Root cause of the stall found in this record's own gate: `hv02-phaseC-diskprep.sh:40` demands a literal `rc=0`, which a whole-device `dd` can never emit (it ends `rc=1` on ENOSPC) — the abort is fail-safe and left the host clean. Nothing uses the mount (0 guests, `running=0` of 13 tasks, `vzdump` `[]`, `grep -rn hdd-backup /etc/pve` rc=1), so the precondition for a future completion change is measured. SMART `PASSED` at 11 167 h but no self-test since the erase and `smartd` has no `-s` schedule. `sdb` Toshiba untouched and not a PV. **No mutation in this pass** — no format, mount, storage write or erasure re-run; completion needs its own approved change, flagged on #173 | §6a of this file; `docs/compliance/evidence/hv02-storage-baseline-20261201.txt` §22; `.staging/hv02-step5-sata-probe{,2}.sh`; `.staging/hv02-phaseC-diskprep.sh`; https://github.com/journeyoflife-org/jol-infrastructure/issues/173#issuecomment-7314355262 |
