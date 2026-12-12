# PHASE 2 CONSOLE CHECKLIST — `/home` cutover, revision `d021ec1` (rev 8 wrapper)

Root-owned and root-run. No IDE, no browser, no network inside the window. Ask for ONE command;
run it; read it; report the line; then ask for the next. **A red line that is correctly expected is
a green line.** Every artifact below sits on `/opt/jol` (st_dev **66315**) or on `/` (**66310**) or on
the backup HDD (**2097**) — **none on `/home` (66314)** — so all of it is reachable with `/home`
offline. Re-measured 2026-11-09T11:13Z by uid 1000.

> **2026-11-09 — nvme letters re-enumerated. Read this before you compare any line.**
> The three identities below are unchanged; the *node names* are not. `lsblk` today:
> `/home` = **`/dev/nvme0n1p7`** (Samsung 980 PRO, ext4 UUID `cfe5c075-…`), the LUKS container =
> **`/dev/nvme1n1p1`** (ADATA LEGEND 900, header UUID `4fc2ae29-…`), and **`/dev/nvme2n1` is now a
> different disk entirely — a 238.5 GB Intel SSDPEKKW256G8 carrying LVM `vgopt` with `/opt/viavitae`
> (2.1 GiB used) and `/opt/jolarca` (12 GiB used) mounted live on it.** Nothing in this procedure
> names a device letter as an expectation, and nothing should: probe order changed the letters between
> 2026-11-08 and 2026-11-09 while `st_dev` and every UUID stayed identical (verified: `/`=66310,
> `/opt/jol`=66315, `/home`=66314, staging=64514). If a `findmnt` answer differs from this file only
> in its letter, **that is not a STOP** — resolve `/dev/disk/by-uuid/<uuid>` instead. `SRC_DISK_UNRESOLVED`,
> a UUID mismatch, or a second disk appearing under `/dev/nvme2n1` are STOPs.

## A. The installed revision, re-measured (not recalled)

`cryptsetup`, `e2fsck`, `fsck.ext4`, `rsync`, `mount`, `lvm`, `busybox` all present.
Reviewed revision: `d021ec140dc1074a1724c5b3cc0bf62dff954534` (`fix/disk-identity-d3c98ea`).
Wrapper rev 8 `/usr/local/sbin/install-d3c98ea.sh`, `755 root:root`, sha `a597ee5c6c7bf979…`,
byte-identical to the repo copy; rev 7 kept as `.bak.20261107T202432Z`.
Manifest `/opt/jol/delivery/MANIFEST-d021ec1.sha256`: **19 OK, 0 FAILED** (verified from the
revision's own tree — an earlier `4` in this thread was `sha256sum -c` run from the wrong directory).

Six installed tools, `755 root:root`, each attributed by digest against the reviewed blobs:

```
8278a0c31bc14ecfb120a1dd87f0586176f3570d19113474def3b9f141dfeb7e  jol-fix-backup-mount.sh
96039c4df64227acef72a394b63f526af3777ac360266155aeb0a519da08942f  jol-backup-home.sh
b58c737f8ff8032ee81c64035aad00391faf36c047ac4b0dce4c7040bc0136bf  jol-provision-home-disk.sh
8babf8784e44523e30cc11bdb10d89c8b8e1194762bc7307309d22f2951510fb  jol-migrate-home.sh   <- the gate
331dcae0c061e3f0931fb914546976c910176f6b3f2ff8194b696e98996f65ef  jol-record-custody.sh
20baa4dd19ef2a1941abae1939021905ed1540557c1889290b7a4ee51582d4f6  jol-write-bench.sh
```

`install-workstation-scripts.sh` is deliberately **not** installed — it runs from the delivery
checkout. The recorder's `CUSTODY_HELPER_SHA256` is pinned to the digest of **`jol-migrate-home.sh`**
(the gate it must consult), which is why the pin above reads `8babf878…` and not the recorder's own.

> **Correction, 2026-11-08.** An earlier version of this file paired three of these digests with the
> wrong names and cited a `jol-verify-home-migration.sh` with "11 checks / `VERIFICATION_RC=0`".
> **That tool does not exist** in the reviewed revision and never did — nothing in `scripts/` contains
> `VERIFICATION_RC`. Running it during the window would have failed with "No such file or directory"
> and looked like a migration problem. Post-boot verification is §4.5 of the runbook and is manual;
> see step 12. The missing automated post-cutover check is itself an open item, not a green tick.

Rollback capture for the *installer* itself: `PRE_INSTALL=/var/backups/jol-workstation/pre-install-20261107T202617Z`
(path recorded in `/root/jol-capture-path`; its `manifest.txt` carries the six rows above,
`capture-completed=2026-11-07T20:26:18Z`). Roll back the tooling by restoring that capture and
re-running rev 7 (`…sh.bak.20261107T202432Z`, pins `9c568a1`). **Never** use the pre-d3c98ea capture
`pre-install-20261106T205709Z` to undo this change — it holds `78e63ff8`, i.e. the binary *without*
snapshot-mode hardening, so restoring it re-opens the drift that was just closed.

## B. Proof freshness — read this before you book anything

**Current state, 2026-11-09T11:13Z.** Seven snapshots exist. The newest is
`home-20261109T101504Z`, produced by the **scheduled** timer run — 59 min old at measurement, so the
6 h rule is satisfied *right now* and would expire at **16:15Z = 18:15 Vilnius**. What the gate
actually reads is the proof file, not the directory, and that file sits in `drwx------ root:root`:

```
sudo cat /var/lib/jol-workstation/home-backup-proof      # UNVERIFIED from uid 1000 — this is the remedy
```

⚠ **UNVERIFIED — manual check required.** Nothing below about today's proof is a claim I can make
from this seat; the last proof whose text I read was `utc=20261107T191925Z` (`entries=1119688
churn=411 probe=byte-identical secrets=match`, mtime 2026-11-07T19:22:38Z), long expired. Two
different crossings exist because two different rules exist — do not mix them up:
* the shipped gate: `(now − mtime)/3600 > 6` → integer division, so it stays green until **7 h** after the mtime;
* the operator's stricter rule: actual age ≤ 6 h. **Use this one.**

Either way the window does not depend on it: step 9 re-takes the proof from the read-only source,
which resets the age to ~0. Freshness only decides whether the *desktop* preflight in step 1 passes.

**A refresh attempted from the live desktop FAILED on 2026-11-07 at 22:44Z and wrote no proof.** rsync
exit 24, five files under `/home/jol/.cache/yandex-browser/Default/Cache/Cache_Data/` vanished mid-scan;
the job's ratified policy treats any non-zero rsync as fatal, so it left the partial snapshot
`home-20261107T224004Z` for inspection and refused to certify it. Nothing was pruned.
(Code 24 is structurally impossible against a read-only tree, which is why the runbook refuses blanket
exit-24 acceptance instead of relaxing the gate.)

> **Snapshot-mode finding, 2026-11-09, measured.** Modes across the seven snapshots are
> `750 ×5` plus **`755` on `home-20261109T101504Z`**, and owners split `root:jol` ×2 / `root:root` ×5 —
> i.e. the hardening is **not deterministic** between the timer path and a root-shell path.
> This is *not* an exposure of key material, and saying so plainly matters because I overclaimed it
> once already: inside the snapshot, `jol/` is `750 jol:jol` and `jol/.ssh` is `700 jol:jol`, and the
> parent `jol-home-backup/` is `750 root:jol`, so no third-party uid reaches the contents either way.
> The delta from 755 is the *entry names of the snapshot root*, visible to anyone who can already
> traverse the parent. The real, still-open gap is the one already recorded: **group `jol` can read
> every snapshot by design.** Fix to land separately: chmod the published snapshot deterministically
> in the job, and tighten `home-20261109T101504Z` to 750 now.

## C. Phase 1 — desktop, before anything is closed

1. `sudo -i` → `date -u; /usr/local/bin/jol-migrate-home.sh --preflight; echo "PREFLIGHT_RC=$?"`
   Custody must already be recorded (step 2). Expect a device-identity line reading
   `physical disks differ (<A> vs <B>)` where the two names are the **Samsung and the ADATA** — on
   2026-11-09 those resolve to `/dev/nvme0n1` and `/dev/nvme1n1`. Confirm by UUID, never by letter:
   `ls -l /dev/disk/by-uuid/cfe5c075-9637-4b8d-9912-d8e6acdc2472 /dev/disk/by-uuid/4fc2ae29-3dd3-43c7-b43b-325ba9ed2690`.
   `SRC_DISK_UNRESOLVED` means the installed revision is not the one above — STOP.
2. **Custody — RECORDED 2026-11-08T12:12:51Z, so step 1's preflight is no longer blocked by it.**
   Observed on a real volume (the first time this code path ran end to end, which closes the §4.4c
   "never exercised" item): keyslots reported `4 (0 1 2 2 )`, slot **1** offered and **verified** by
   `cryptsetup luksOpen --test-passphrase --key-slot 1`, location class `usb-safe:DR-JOL`,
   `reachable_without_home=yes` attested by `jol`, artifact installed `600 root:root`, helper
   accepted `provenance: installed-pinned` sha `8babf878…`. Re-check it any time with
   `sudo /usr/local/bin/jol-migrate-home.sh --check-attestation /var/lib/jol-workstation/jolhome-custody`
   → need `PASS` / rc `0`; the artifact is valid 90 days (until 2027-02-06).
   **Two known blemishes, both open, neither blocking:** (a) the slot count it recorded is wrong —
   `slots_total=4` where the header holds exactly **two** slots (`0 1`), because the deployed recorder
   harvested the digit from the literal word `luks2`; the fix is authored, tested (37 fixtures, 6
   mutants killed) and **not yet deployed**, so preflight still prints "slot 1 of 4" and a re-record is
   owed after the deploy. (b) Do not answer `2` to that prompt: the phantom index is in the offered
   list, cryptsetup would fail on an unoccupied slot, and the recorder would write nothing.
3. Resolve the three identities **by UUID** (measured 2026-11-09T11:13Z; the letters in the right-hand
   column are today's answer, not a requirement):
   ```
   findmnt -no SOURCE /home                  # → the node behind UUID cfe5c075… (today /dev/nvme0n1p7)
   findmnt -no SOURCE /mnt/jolhome-staging   # → /dev/mapper/jolhome_crypt   (fs UUID 15325864…)
   findmnt -no SOURCE /mnt/jol-backup        # → the node behind UUID 32f7e56a… (today /dev/sdd1)
   ls -A /mnt/jolhome-staging                # → lost+found only             (measured: 1 entry)
   ```
   Both `findmnt -no UUID /home` → `cfe5c075-…` and `lsblk -no UUID /dev/mapper/jolhome_crypt` →
   `15325864-…` are the assertions that must hold. `/dev/sda1` written in earlier revisions of this
   file was wrong even before the renumbering — the backup HDD is `sdd1`, st_dev **2097**, not 2049.
4. Confirm the pre-cutover fstab copies still equal live fstab:
   `sha256sum /etc/fstab /etc/fstab.pre-cutover-20261107T210844Z /mnt/jol-backup/fstab.pre-cutover-20261107T210844Z`
   → all three `b337ec9c86796642…`. **Re-verified 2026-11-09T11:13Z: all three identical.** Nothing has
   written to fstab since the copies were taken, which is itself the precondition for rollback A.
5. Close every `jol-admin` session and confirm PyCharm is gone before the window.

## D. Phase 2 — one console

6. `sudo systemctl isolate rescue.target` → root password at the prompt.
7. `loginctl; ps -eo pid,user,comm | grep -E 'gnome|kde|Xorg|wayland'` → no jol-admin session, no
   desktop. **Read this before using `terminate-session`:**
   * `login_session_count()` counts every row of `loginctl list-sessions --no-legend`, with **no uid
     filter**, and `quiescence_verdict` refuses on `sessions > 0`. So opening a fresh login on
     TTY2/TTY3 to "get a console" re-fails the gate — and if you log in as `jol`, `user@1000` returns
     with `cwd=/home/jol`, which `procs_bound_to()` counts as a bound process → `BUSY_PROCS_BOUND`.
   * The rescue shell is exempt because `rescue.service` runs
     `/usr/lib/systemd/systemd-sulogin-shell`, and sulogin creates no logind/PAM session. That is the
     only reason `sessions` can be 0 while a human is typing.
   * Do not run `loginctl terminate-session 2` **from inside session 2** — `sudo` keeps the child in
     that session's cgroup, so it kills the shell you would type the next command in. Isolating
     `rescue.target` already stops `graphical.target` (it `Conflicts=` with rescue), so terminate only
     what survives, and from the rescue shell.
   * `systemd-logind` is **static** (no `[Install]`, D-Bus activatable). If it is not running in
     rescue, `loginctl` cannot answer and the gate reports `UNMEASURED_SESSIONS` — a refusal, not a
     pass. Remedy: `systemctl start systemd-logind`, then `loginctl list-sessions` must print nothing.
8. `findmnt /home` → **it is probably still mounted; that is correct.** `rescue.target` pulls
   `sysinit.target`, which pulls `local-fs.target`. Stage it read-only, do not unmount:
   ```
   sudo mkdir -p /mnt/home-src
   sudo mount -o remount,ro /home
   findmnt -no OPTIONS /home          # must contain ,ro
   ```
   "target is busy" → go back to step 7; never force an unmount.
9. **Take the proof here, read-only** (this is what step B says cannot be done on the desktop):
   ```
   sudo KEEP=8 DRY_RUN=1 /usr/local/bin/jol-backup-home.sh   # read the plan: it must print "prune to KEEP=8"
   sudo KEEP=8 DRY_RUN=0 /usr/local/bin/jol-backup-home.sh   # ~4-5 min
   ```
   **`KEEP`, not `JOL_HOME_BACKUP_KEEP`.** The name used in revisions of this file up to
   2026-11-09 is invented — it appears nowhere in `backup-workstation-home.sh` — so it bound nothing and
   the real default applied: `KEEP="${KEEP:-3}"` (L53). Pruning is gated on success, not on time:
   `if (( COUNT > KEEP ))` at L283 then `rm -rf` on the oldest `COUNT - KEEP`, reached only after the new
   snapshot is proven (L280). Seven snapshots exist today **because every recent scheduled run failed
   before that line** (rsync exit 24; the timer sets only `Environment=DRY_RUN=0`). Therefore the first
   run that SUCCEEDS — which is precisely what step 9 exists to do — would delete five at KEEP=3:
   `home-20261105T131022Z`, `home-20261106T093000Z`, `home-20261107T112927Z`,
   **`home-20261107T191925Z` (the snapshot the current proof cites)** and
   **`home-20261107T224004Z` (the retained record of the exit-24 failure)**. Issue #156's plaintext-copy
   retention is an open owner decision and `docs/.../sops` says nothing here should delete history, so
   the window must prune nothing: 7 existing + 1 new → **`KEEP=8`**. Read the plan line before the real
   one; it prints the number the job will honour.
   Require rc=0 and read the new proof: it must name the new snapshot, carry
   `probe=byte-identical`, `secrets=match` and a `churn` at or under 500.
   The job resolves its source **by path** — `/home` still resolves to the real data read-only ✓.
10. Re-check the three identities and quiescence, then plan and copy from the read-only stage:
    ```
    sudo /usr/local/bin/jol-migrate-home.sh --preflight; echo rc=$?     # expect 0 (or 1 = desktop-only findings)
    sudo COPY_SRC=/mnt/home-src /usr/local/bin/jol-migrate-home.sh --dry-run
    time sudo COPY_SRC=/mnt/home-src STRUCT_VERIFY=1 /usr/local/bin/jol-migrate-home.sh
    ```
    `COPY_SRC` is where the tree is *physically readable*; `HOME_MOUNT` stays `/home` as the final
    mount point — the script's own comment at L116–L135 says these must never be conflated, and
    `HOME_SRC=` is accepted as a synonym. Measured basis, not a promise: 79.3 GiB payload,
    1.1 M entries, ADATA large-write ≈1.8 GB/s, metadata walk ≈4–8 min per side.
11. **fstab confirmation boundary.** Before the atomic install, show the operator the exact entry and
    get explicit confirmation. Both configurations were generated by the deployed `rewrite_fstab` and
    asserted, not described (full files kept at `.staging/fstab.expected-cutover`,
    `…-rollbackA`, `…-rollbackB`):

    | configuration | active `/home` lines | points at | verified |
    |---|---|---|---|
    | **CUTOVER** | exactly 1 | `UUID=15325864-4913-4983-a8cb-d214aa33f516` (ADATA ext4 inside the mapper) | PASS |
    | **ROLLBACK-A** restore pre-cutover copy | exactly 1 | `…/cfe5c075-…` (Samsung ext4) | PASS |
    | **ROLLBACK-B** console edit: uncomment the `PHASE2-CUTOVER` line, comment the active one | exactly 1 | Samsung `cfe5c075-…` | PASS |

    Also verified on the cutover file: staging line count `1 → 0`, `nofail` absent on `/home`
    (fail loudly is the design), and the three UUIDs distinct —
    Samsung ext4 `cfe5c075…`, ADATA ext4 `15325864…`, ADATA LUKS header `4fc2ae29…` (crypttab binds the
    **header** UUID; fstab binds the **filesystem** UUID; never interchange them).
12. `reboot` — **never `mount -a`** (it would stack the new filesystem over the live one).

## E. Phase 3 — first boot (runbook §4.5; there is no automated tool for this)

- `findmnt -no SOURCE,FSTYPE,OPTIONS /home` → `/dev/mapper/jolhome_crypt ext4 …noatime`, not `nofail`;
  device id `64514` ≠ `/` `66310`.
- `df -h /home` → 938 GiB class, not 92 GiB. `df -i /home` → 62.5 M inodes.
- `grep -c PHASE2-CUTOVER /etc/fstab` → 1. `awk '!/^#/ && $2=="/home"' /etc/fstab | wc -l` → **1**.
- Permissions: `ls -ld /home/jol /home/jol/.ssh` → `750 jol:jol` and `700 jol:jol`.
- The IDE starts; the agent starts; `git -C /opt/jol/repos/jol-infrastructure status` is clean;
  `ssh -T git@github.com` still authenticates (keys came across, not regenerated).
- `loginctl` → jol-admin sessions back; desktop running.
- Backup coverage of the **new** `/home`: `systemctl status jol-home-backup.timer --no-pager` →
  active+enabled, then next night's proof must name a snapshot newer than the cutover and
  `probe=byte-identical`. The unit's throttling keys were invalid until commit `8cd3094`
  (`IONiceClass/IONiceLevel` → `IOSchedulingClass/Priority`) and the LIVE unit still carries the old
  keys until `sudo /usr/local/bin/install-workstation-backup-timer.sh` is re-run.
- User capacity monitoring survives the move: `systemctl --user status jol-workstation-capacity.timer`
  and `jol-fleet-health.timer` (both defined under `/home/jol/.config/systemd/user/`, so they move with
  `/home` — and a broken `/home` takes them with it).
- **The Samsung is rollback material.** `/mnt/home-src` stays unmounted-but-present until the owner
  accepts the end-to-end report; §4.6 is the rollback procedure and the salvage rule for anything
  written to the new `/home` before that decision.
- Phase 3 items still owed (§5): auditd watches at the new device, the capacity watchdog's device
  annotation (its `nvme0n1p7` text became **accidentally correct** when the letters re-enumerated on
  2026-11-09 — re-check it after the cutover rather than trusting the coincidence), `docs/servers/`
  layout record, one CC8.1 CHANGELOG row per mutating phase.

One line at close: `PASS: /home on 64514 vs / on 66310, one active fstab entry on the ADATA fs UUID,
perms intact, IDE+agent+git+ssh verified, timer armed and next proof covering the new volume,
Samsung retained at /mnt/home-src.`
