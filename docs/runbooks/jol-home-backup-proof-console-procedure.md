# Standalone console procedure — obtain a migration-valid backup proof

**Purpose only:** produce a proof younger than 6 h so `jol-migrate-home.sh` will accept it.
**This is not authorization to migrate.** A backup-only session and a cutover are separate
decisions, and nothing here changes fstab, crypttab or any keyslot.

Read this before stopping the desktop. Copy it somewhere off `/home` first —
`sudo cp /opt/jol/delivery/jol-home-migration-PROOF-CONSOLE-PROCEDURE.md /mnt/jol-backup/` —
because `/opt/jol` survives `/home` being unmounted and a console session is a poor place to be
hunting for a file.

> **Re-measured 2026-11-09T11:13Z, and one premise of this file was falsified by the re-measurement.**
> Device *letters* re-enumerated on this host between 2026-11-08 and 2026-11-09: `/opt/jol` is now
> `/dev/nvme0n1p8` and `/home` is now `/dev/nvme0n1p7`, while `st_dev` (66315 and 66314) and every UUID
> are unchanged. **Expect nothing in this file by node name; resolve `/dev/disk/by-uuid/<uuid>`.**
> Separately, `/dev/nvme2n1` today is a *different physical disk* — a 238.5 GB Intel carrying LVM
> `vgopt` with `/opt/viavitae` and `/opt/jolarca` mounted on it. Any instruction elsewhere that says
> "partition `/dev/nvme2n1`" is now aimed at live data belonging to two other trees.

---

## Why the desktop session cannot be relied on for this

```
/home is mounted rw,relatime from the Samsung (ext4 UUID cfe5c075-…; node /dev/nvme0n1p7 today)
verification re-scan ceiling  CHURN_MAX=500 differing entries   (line 55)
```

Quieting the desktop plausibly brings the **re-scan** churn under 500. That is not the
failure. The failure is the **copy phase** `rsync` returning **exit 24** ("some files
vanished before they could be transferred"), which the job treats as fatal and which no
ceiling covers — a single transient cache or index file deleted mid-copy is enough. The two
paths that vanished in the last run were `~/.cache/google-chrome/Profile 5/Cache/Cache_Data/…`
and `~/.qoder/shared_client/index/memory_text/v1/…00000001c151.zap`.

So: a quiet desktop *might* succeed, and is worth one attempt because it costs nothing.
It is **not** the method to plan on. The method that works is a read-only source, where a
file cannot vanish because nothing can delete it.

**Do not relax the exit-code policy to make a live run pass.** Exit 24 carries no
information about what vanished, so accepting it certifies a snapshot that silently omitted
a project file exactly as readily as one that omitted only cache shards.

---

## Option A — one attempt on the quiet desktop (2 minutes, no reboot)

```bash
# 1. stop writers: quit Chrome completely, close PyCharm and Qoder (this ends the agent),
#    and stop the file indexer:
systemctl --user stop tracker-miner-fs-3.service tracker-extract-3.service 2>/dev/null
pgrep -a chrome | head -3          # must print nothing before you continue

# 2. verify BOTH ends before starting — the job reads the PATH /home, not a device:
findmnt -no SOURCE,FSTYPE,OPTIONS,UUID /home
     # must carry UUID cfe5c075-… (Samsung ext4), rw. Node is /dev/nvme0n1p7 today; the
     # letter is not the assertion. st_dev 66314 ≠ root's 66310.
findmnt -no SOURCE,FSTYPE,OPTIONS,UUID /mnt/jol-backup
     # must carry UUID 32f7e56a-… — this is /dev/sdd1, st_dev 2097. Earlier revisions of this
     # file said /dev/sda1 / device 2049; both were wrong even before the renumbering.
df -h /mnt/jol-backup | tail -1                 # measured 2026-11-09: enough for the 79.7 GiB payload

# 3. plan, then run
sudo env DRY_RUN=1 /usr/local/bin/jol-backup-home.sh
sudo env DRY_RUN=0 /usr/local/bin/jol-backup-home.sh; echo "rc=$?"
```

Require `rc=0`. If `rc=1` and the log shows exit 24, **do not retry hoping for luck** — go
to Option B. Repeat failures are not a flake; they are the desktop writing.

---

## Option B — rescue console with a read-only source (the reliable path)

```bash
sudo systemctl isolate rescue.target
```

Then, at the root shell:

```bash
# 1. /home must be a real mount of the Samsung — the job reads this path.
findmnt /home >/dev/null || mount /home
findmnt -no SOURCE,UUID,OPTIONS /home    # UUID cfe5c075-… ext4 (node may be nvme0n1p7)
ls /home                                 # jol/  testuser/  lost+found/ — never empty

# 2. verify the destination is a different block device and has room
findmnt -no SOURCE,UUID /mnt/jol-backup  # UUID 32f7e56a-… (node sdd1 today)
[ "$(stat -c %d /mnt/jol-backup)" != "$(stat -c %d /)" ] && echo "OFF-DISK PASS" || echo "ABORT"
df -h /mnt/jol-backup | tail -1

# 3. run the reviewed job, then read the proof it wrote
sudo env DRY_RUN=0 /usr/local/bin/jol-backup-home.sh; echo "rc=$?"
sudo cat /var/lib/jol-workstation/home-backup-proof
sudo journalctl -u jol-home-backup.service -n 8 --no-pager
```

**The job's own verification is the restore check** — do not add a substitute:
`rc=0` means all three of its gates passed: destination device identity, churn re-scan
within `CHURN_MAX`, and **a file chosen from the snapshot itself copied back out and
byte-compared**. It also proves the Tier-1 secrets tree survived using only `diff -rq`'s
exit status, contents never read or printed. If instead you see
`fail "the snapshot reports 0 entries — an empty measurement is not a backup"` or
`no suitable file found in the snapshot to restore-probe`, then `/home` was empty — the
source was not mounted. Fix that before anything else.

**Then, and only then, take `/home` away for the copy** (a later, separate session):
`umount /home` and mount the same device read-only at `/mnt/home-src` for `COPY_SRC`.
Never take the proof with `/home` unmounted: `SOURCE="${SOURCE:-/home}"` reads the path, so
an unmounted `/home` is an empty directory on the root filesystem.

```bash
sudo systemctl isolate multi-user.target     # end the backup-only session; do not migrate
```

---

## Timing the proof against the six-hour gate

The gate is `PROOF_MAX_AGE_H=6`, measured from the proof file's own mtime — which is
legitimate for this file because the job creates it at run time, unlike snapshot
directories whose mtimes `rsync -a` copies from the source and therefore say nothing.

**Proof age as of 2026-11-09T11:13Z: NOT MEASURABLE from uid 1000.** The gate reads
`/var/lib/jol-workstation/home-backup-proof`, inside a `drwx------ root:root` directory, so an
unprivileged seat can neither confirm nor deny it — `stat` returns *Permission denied*, which is not
evidence of absence. Read it as root:

```bash
sudo cat /var/lib/jol-workstation/home-backup-proof
```

What **is** measured: seven snapshot directories exist, newest `home-20261109T101504Z` (59 min old at
measurement) and `home-20261108T115500Z` before it — both produced by the **scheduled** timer, which
contradicts this file's earlier prediction that a live-desktop run could only fail with exit 24. A
snapshot directory is not a proof: the interrupted run `home-20261107T224004Z` exists precisely
because the job writes the tree first and refuses to certify it afterwards. **So the two recent
snapshots make a fresh proof plausible, not established.** The last proof whose text was read here was
`utc=20261107T191925Z`, long past any limit.

A proof taken at time **T** is valid until **T + 6 h** under the operator's rule, and the cutover's
copy must *start* inside that window (the shipped gate's integer division is looser — green until
T + 7 h — and is not the one to plan against). Practical consequence: **schedule the copy within about
four hours of the proof**, leaving margin for the preflight and the boot prompt. Do not take a proof
the evening before. Note also that `provision-jolhome-disk.sh` gate 0 accepts up to **7 days**
(`PROOF_MAX_AGE_DAYS=7`), so passing gate 0 is **not** cutover readiness — the two gates disagree by
design and only the six-hour one governs Phase 2. Since step 9 of the console checklist re-takes the
proof from the read-only source, the window never depends on this arithmetic.

## What is not verified here

Nothing about the generator, any more. `/usr/local/bin/jol-backup-home.sh` is mode **`755 root:root`**
and readable, and its digest was measured against the reviewed blob: `96039c4df64227ac…` — the hardened
revision that sets snapshot modes, not the drifted `78e63ff8…` that did not. The earlier version of
this section said the installed copy was `750 root:root` and therefore *unverifiable*; that is obsolete
as of the rev-8 install.

Still genuinely unverified, and stated as such: the **contents** of today's proof (readable only by
root), and whether the hardening is deterministic — measured 2026-11-09, six snapshots are `750` but
`home-20261109T101504Z` is `755`, and owners split `root:jol` / `root:root`, which means two code paths
publish with different modes. That is a defect to fix in the job, not a reason to skip it. The
third-party exposure is limited regardless: `jol-home-backup/` is `750 root:jol` and the inner `jol/`
is `750 jol:jol` with `.ssh` at `700`; the standing gap is group `jol` itself.

## Report afterwards, separately

1. Future protection: unchanged by this procedure — the nightly job still writes cleartext
   snapshots to unencrypted media, and issue #156 remains open.
2. Historical plaintext copies: **seven** snapshot directories as measured 2026-11-09T11:13Z, of which
   one (`home-20261107T224004Z`) is an uncertified interrupted run. Retention and disposal stay an
   owner decision; nothing here deletes or rewrites them.
