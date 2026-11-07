# Workstation storage plan — claim the new NVMe, retire the repartition plan

**Host:** custodian workstation (`hostname -s` = `ubuntu`, called `admin01` in fleet docs)
**Raised:** 2026-11-04, during `/home` capacity triage
**Status:** PLAN — not executed. Every mutating phase needs root, which the operator holds.
**Supersedes:** the 2026-08-22 `jol-home-grow.sh` offline repartition of the OS disk's p7/p8. That plan
is retired, not deferred — see §1.3.

> ## ⚠ 2026-11-05 HARDWARE CHANGE — read before using any device name in this document
>
> The Windows-bearing Samsung 990 PRO was **physically removed** and replaced with an **ADATA LEGEND 900
> 1 TB**. Removing a controller **renumbered every NVMe device node**: the OS disk that this document
> called `nvme0n1` on 2026-11-04 is **`nvme1n1`** today, and the Intel 256 GB that was `nvme1n1` is now
> **`nvme0n1`**. Measured from `/sys/class/nvme/*/model`:
>
> | today | device | model | raw bytes | GiB |
> |---|---|---|---|---|
> | `nvme0n1` | Intel SSDPEKKW256G8 | 256 GB, PCIe **3.0** x4 | 256,060,514,304 | 238.5 |
> | `nvme1n1` | **Samsung 980 PRO 1TB** — the OS disk | PCIe **4.0** x4 @ 16 GT/s | 1,000,204,886,016 | 931.5 |
> | `nvme2n1` | **ADATA LEGEND 900** — the new blank disk | PCIe **4.0** x4 @ 16 GT/s | 1,024,209,543,168 | 953.9 |
>
> Nothing broke, and the reason is the point: **every fstab entry except the known-broken `/dev/sdb1`
> line is UUID-based**, so all 10 block mounts re-validated on their own paths after the renumbering
> (`gate 2: 10 fstab block mount(s) verified`). Swap is active on `nvme1n1p4`. The ESP holds only
> `BOOT` and `ubuntu` — no `Microsoft` directory — so removing the Windows disk did not take the
> bootloader with it.
>
> **The one thing that did break is this document.** Device names in it are stale. This is the same
> failure class that produced the four-day backup outage: a remembered `sdXn`/`nvmeXn1` letter treated
> as a stable identity. **Use UUIDs in every command below, and re-read
> `/sys/class/nvme/*/model` before running anything.** §3 is rewritten accordingly.

---

## 0. The two findings that outrank capacity

Capacity was the question. Measuring it surfaced two defects that matter more, and both change the
plan. Verified 2026-11-04, read-only; no file content was opened.

| # | finding | evidence |
|---|---|---|
| **D-1** | **`/home` has no backup anywhere.** 76 GiB containing IDE config, personal data, SSH private keys and Tier-1 secret material exists in exactly one copy. | `crontab -l \| grep -ic home` → **0**. The backup HDD holds only `jol-control` and `jol-state-backup` (Terraform state). `/opt/jol/backup` holds `tfstate` and `log-residue-20260221`. Nothing reads `/home`. |
| **D-2** | **`/home` is unencrypted at rest and holds key material.** The `/home` partition is plain ext4 — no dm-crypt layer. | `lsblk -o NAME,FSTYPE /dev/nvme1n1p7` → `ext4` (reported as `nvme0n1p7` when measured on 2026-11-04; the node moved in the 2026-11-05 enumeration shift, the finding did not). Present: `/home/jol/.ssh/id_ed25519` (private key), `/home/jol/secrets/` (Tier-1 forbidden path), `/home/jol/.hermes/.env`. |

D-1 and D-2 are why the migration order below is **backup first, then move**. A disk migration is the
worst possible moment to discover that a filesystem was never copied: it converts a single copy into a
single copy on new hardware, and any mistake during the move is unrecoverable.

> **Scope note on D-2:** `/opt/jol` (the Tier-1 church-platform tree, GDPR Art. 9 / PCI-DSS scope) is a
> separate filesystem on `p8` of the OS disk and is NOT part of this migration. `/home/jol/secrets/**` is on the
> Tier-1 FORBIDDEN list — this runbook names its path and never its contents, and no step below reads,
> lists, copies-into-logs or prints anything under it.

---

## 1. Why no purchase and no reinstall

### 1.1 The machine already contains the capacity

Superseded by the hardware change above; retained for the audit trail of what was measured on
2026-11-04. The 990 PRO was removed by the owner rather than repurposed, and an ADATA LEGEND 900 1 TB
took its place — see the banner. Both are PCIe 4.0 x4 and the new one is **larger in usable binary
capacity than the OS disk** (953.9 GiB vs 931.5 GiB).

Measured from `/sys/block/*/device/model`, not from documentation:

| device | model | size | used by Linux? |
|---|---|---|---|
| `nvme0n1` | Samsung **980 PRO** 1TB | 931.5 GiB | yes — the entire OS, **100 % partitioned**, 3504 sectors (1.8 MiB) spare *(this is `nvme1n1` today — see the banner)* |
| `nvme2n1` | Samsung **990 PRO** 1TB | 931.5 GiB | **no** — Windows layout, nothing mounted, absent from `/etc/fstab` |
| `nvme1n1` | Intel SSDPEKKW256G8 | 238.5 GiB | yes — `vgopt` (`/opt/viavitae`, `/opt/jolarca`) |
| `sda` | Seagate ST9320423AS, **5400 rpm** | 298.1 GiB | yes — Terraform state backup target |

`nvme2n1` partition table: `p1` vfat 200 M (EFI) · `p2` 16 M (MSR) · `p3` **ntfs 930.5 G** · `p4` ntfs 846 M (WinRE).
The 990 PRO is a **faster** drive than the 980 PRO the OS currently runs on.

Owner decision recorded 2026-11-04: **the Windows install is not used and may be wiped.**

### 1.2 Total Linux data fits on one of these drives twice over

```
272 GiB used across all Linux filesystems
1074 GiB free across all Linux filesystems
```

A single 931 GiB volume holds everything currently on the machine with ~660 GiB spare. Buying 2 TB adds
capacity the machine already has but has not allocated to the right mount point.

### 1.3 This retires the OS-disk p7/p8 repartition

The 2026-08-22 plan grew `/home` by moving `p8`'s **start** sector, because `p7` and `p8` are contiguous
with 0 gap and the disk has no free space — which means no in-place resize is possible and the only route
was backup → recreate → restore of `/opt/jol` (138 GiB payload, staged to a same-disk target with ~14 GiB
margin).

Claiming `nvme2n1` is strictly better on every axis that mattered in that design:

| | p7/p8 repartition (retired) | 990 PRO migration (this plan) |
|---|---|---|
| touches the disk holding the OS | **yes** | **no** |
| touches the Tier-1 `/opt/jol` tree | **yes** (138 GiB moved) | **no** |
| staging target | same physical disk, ~14 GiB margin | not needed — new disk is empty |
| result for `/home` | 93 → ~193 GiB | 93 → up to ~900 GiB |
| fixes D-2 (encryption) | no | **yes, free** |
| failure blast radius | whole fleet checkout root | `/home` only |

Do not execute `jol-home-grow.sh` if it still exists in `/root`. Its premise is superseded.
⚠ Its existence is **UNVERIFIED** — `/root` is not readable without sudo.

---

## 2. Phase 0 — back up `/home` (blocking; do this before any disk work)

### 2.0 A free capacity win available today, before any migration

`/home` is 93.13 GiB with the ext4 default **5 % reserved for root**. That reserve is ~4.6 GiB
(arithmetic checks out: 79 GiB used + 8.4 GiB available + ~4.6 GiB reserved ≈ 92 GiB), and root
never writes to `/home`. Dropping the reserve to 1 % returns roughly **3.7 GiB immediately** —
which is nearly half of the current free space, for free, with no data movement:

```bash
sudo tune2fs -m 1 /dev/nvme1n1p7
df -h /home        # Avail should rise by ~3.7 GiB
```

This is mitigation, not a fix.

> **Both rates this section has carried are wrong, and the second one was mine.**
>
> Measured 2026-11-07 17:15Z from 106 samples of `capacity-samples.tsv`, spanning
> **1.91 days**: availability ran 8512 → 7684 MiB, a net **−828 MiB**, i.e.
> **≈ −434 MiB/day**. Taken per local day by the *minimum* availability observed:
>
> | day | min avail | max avail | day-over-day change of min |
> |---|---|---|---|
> | 2026-11-05 | 8512 MiB | 9249 MiB | — |
> | 2026-11-06 | 8066 MiB | 9010 MiB | **−446 MiB** |
> | 2026-11-07 | 7674 MiB | 7950 MiB | **−392 MiB** |
>
> So the original claim of **3–4 GiB/day was ~8× too high**, and my 2026-11-06
> replacement of **27 MiB/day was ~15× too low** — and I wrote into this file that
> the original was wrong "by roughly two orders of magnitude", which is itself now
> falsified. The direction of my error is the part worth dwelling on: it made the
> problem look like it could wait.
>
> **Why both went wrong the same way.** They extrapolated from a short window. This
> filesystem is dominated by episodic IDE/agent cache writes and cleanups, so free
> space oscillates within a day by ~700–1100 MiB (compare each day's min with the
> next day's max). Any window shorter than a full oscillation cycle measures the
> phase, not the trend. A 584-minute window that happened to catch a cleanup
> produced +0.4 GiB and a reassuring "27 MiB/day"; a 15-minute burst produced
> multi-GB/day and an alarming one.
>
> **Method, so the next reader does not repeat it:** derive the rate from the
> per-day **minimum**, over at least three days, and report the two-day deltas
> alongside. Never from first-to-last sample, and never from a window shorter than
> the oscillation amplitude.
>
> **What that means for urgency.** At ≈ 400 MiB/day and `CAP_MIN_FREE_MIB=4096`,
> `/home` crosses the watchdog's alert floor in roughly **8–9 days**, or about
> **20 days** if §2.0's reserve change is applied first. It is not a today
> emergency and it is not the near-steady-state my last figure implied. Both
> numbers are projections from 1.9 days of data; re-measure rather than restate.

Nothing in this runbook proceeds until Phase 0 passes its gate. This is the step that makes every later
step reversible.

### 2.1 Choose the target — corrected by measurement on 2026-11-05

The first version of this section recommended pbs01 via `proxmox-backup-client` and flagged reachability as
unverified. **It has now been verified, and the recommendation was wrong.** Measured from this workstation
(`192.168.88.249` — exactly the address ADR-008 authorises):

| probe | result | meaning |
|---|---|---|
| `ping 10.10.10.30` | **0 % loss, 0.57 ms** | the routed path exists |
| `tcp/22` | **open** | the ADR-008 SSH grant works |
| `tcp/8007` | **rc=124 — timeout** | **the PBS API is firewalled off from this box, by design** |
| `proxmox-backup-client` | **not installed** | the client is absent as well |
| `proxmox-backup-file-restore` | absent | removes one route to a local restore drill, not all of them (a mounted PBS image, `pbs-proxy`, or an extracted group would each work). The absence describes the tool; the absence of a *record* is the finding — see §4.4e |

ADR-008 added `tcp dport 22 ip saddr 192.168.88.249/32 accept` and **deliberately left 8007 alone** — it
stays restricted to `10.10.10.0/24`, `10.60.60.0/24` and `10.30.30.10`. So the §2.2/§2.3 procedure below
cannot run as written from this machine.

| option | what it takes | protection | status |
|---|---|---|---|
| **A. HDD `sda1`** — `rsync --link-dest` snapshot chain onto the 290 GiB volume | root only. No package, no firewall change | same **machine**, different disk: real protection against drive failure and against a bad migration step; none against theft or fire | **was "available today" — FALSIFIED at 12:58 by a reboot. `sda1` is now unmounted; see §6.1a** |
| **B. pbs01 over an SSH tunnel** — `ssh -N -L 18007:127.0.0.1:8007 pbs01`, client pointed at `localhost:18007` | install `proxmox-backup-client`; **no firewall change**, because it rides the already-granted :22 | genuinely **off-host** — the correct steady state, and the `llm-prod-lt01` / `jol-llm` fleet precedent | needs an apt install |
| C. widen 8007 for the workstation | an ADR-008 amendment, a second `nft -c -f` gate and a dead-man rollback on a host with **no IPMI** | same as B | **rejected — B gets there without touching a firewall** |
| `/opt/jol/data` | — | same **disk** as `/home` | **rejected — a same-device copy is not protection** |

**Therefore: A now, then B.** A is one root command and immediately removes the single-copy risk that makes
every later step dangerous. B is the right end state. Do not let "B is better" delay A.

> **Correction written 2026-11-05 14:20.** "A is one root command" was true only while the desktop
> automounter happened to have mounted `sda1`. The ADATA insertion required a reboot at **12:58**, and
> after it `sda1` came back **unmounted**: `lsblk -no MOUNTPOINTS /dev/sda1` returns empty, `/proc/mounts`
> has no `sda1` entry, and `/media/jol/` now contains only an unrelated `charity-vol` directory — the
> `/media/jol/<UUID>` path itself is gone. So the prerequisite for A is **§6.1a**, and
> `fix-jol-backup-mount.sh` has moved from "should go first" to "blocks everything". The backup script
> caught this itself and refused to proceed rather than guessing a path — which is the guard working.

Two fragilities of B, both already logged as open in ADR-008 and neither hypothetical:

1. **The DHCP reservation was never created** — `192.168.88.249` is still `proto dhcp`, so the `/32` grant
   can rot into intermittent access that reads like a backup regression rather than an address change.
2. A tunnel makes every backup depend on a live SSH session. It needs its own systemd unit and its own
   liveness check, or it becomes the next control that fails silently while looking configured.

### 2.2 Procedure — option A (the HDD), implemented by `scripts/maintenance/backup-workstation-home.sh`

Option B's original procedure is retained below for when the client is installed, but **it does not work
from this host today** — see §2.1. The script is the authoritative version; this is the audit trail.

```bash
# Option A is executed by the script; the steps it performs, in order, are:
#   1. resolve sda1 by UUID and prove stat -c %d of the mount differs from that of /
#   2. free-space preflight: require >= 110 % of the expected payload before writing anything
#   3. rsync -aHAX --link-dest=<previous> so unchanged files are hardlinks, not copies
#   4. verify with a dry-run rsync diff — an empty diff, not an exit code, is the gate
#   5. PROVE a restore: copy one known file back to scratch and byte-compare it
#   6. prove the secret tree survived WITHOUT printing it: diff -rq on /home/jol/secrets
#   7. only then write the proof artifact that provision-jolhome-disk.sh gate 0 reads
#
#   sudo DRY_RUN=0 scripts/maintenance/backup-workstation-home.sh

# --- retained for option B (blocked today: :8007 filtered, client not installed) ---
# export PBS_REPOSITORY='backup@pbs:<fingerprint>@localhost:18007/jol-workstation'   # via the SSH tunnel
# sudo proxmox-backup-client backup home.pxar:/home --repository "$PBS_REPOSITORY" --allow-shrink
```

`--allow-shrink` is required, not cosmetic: `/home` changes constantly (IDE caches, agent sessions), and
without it a shrinking tree aborts the backup mid-run.

### 2.3 Gate — a backup is not a backup until a restore is proved

```bash
proxmox-backup-client snapshot list --repository "$PBS_REPOSITORY"
proxmox-backup-client snapshot show <latest>            # must list home.pxar with a non-zero size
# then prove readability by restoring ONE file to a scratch path:
sudo proxmox-backup-client restore --repository "$PBS_REPOSITORY" <latest> \
     home.pxar/<some-known-path> /tmp/restore-probe/
diff <(sudo cat /tmp/restore-probe/<file>) <(sudo cat /home/<file>) && echo "RESTORE PROBE PASS"
```

**PASS = a restored file byte-compares equal to the original.** "Snapshot list shows an entry" is not
proof — this fleet has already been bitten by a backup that was registered but never ran.

### 2.4 Rollback
Phase 0 is additive. Rollback = delete the namespace. Nothing on the workstation changed.

---

## 3. Phase 1 — claim the new NVMe

> **Steps §3.1–§3.6 are implemented by `scripts/maintenance/provision-jolhome-disk.sh`**
> (`DRY_RUN=1` by default, `--verify-only` for a read-only report, root refused otherwise). The commands
> below are kept so the procedure is auditable independently of the script, and so a partial or manual run
> is possible. The script additionally enforces **gate 0 in code** — it refuses to run at all unless a fresh
> `/home` backup proof artifact exists — which is the only reason that gate is real rather than advisory.
> Its guard matrix was tested against the OS disk, the LVM-bearing Intel disk, a USB stick and an unknown
> model; three of those four guards were broken in the first draft and are described in the CHANGELOG row.

### 3.1 Pre-flight: identify the disk by UUID, and prove it is blank

The 2026-11-04 revision of this section said "prove the Windows volume is empty before wiping it".
The owner resolved that by removing the disk physically. The equivalent risk today is **wiping the wrong
disk**, because enumeration shifted — so identity is established by model string and by an explicit
empty check, never by a device letter.

> ### ⛔ The machine has SIX block devices, and two of them are not spare capacity
>
> Measured 2026-11-05 via `lsblk -d -o NAME,SIZE,TRAN,ROTA,RO,MODEL` and `/sys/block/*/removable`:
>
> | node | what it is | transport | removable | state |
> |---|---|---|---|---|
> | `nvme0n1` | Intel SSDPEKKW256G8 238.5 GiB — **holds LVM `vgopt`** (`/opt/viavitae`, `/opt/jolarca`) | nvme, PCIe 3.0 | 0 | in use |
> | `nvme1n1` | Samsung 980 PRO 1TB — **the OS disk** | nvme, PCIe 4.0 | 0 | in use |
> | `nvme2n1` | ADATA LEGEND 900 953.9 GiB | nvme, PCIe 4.0 | 0 | **blank — the target** |
> | `sda` | Seagate ST9320423AS 298.1 GiB 5400 rpm, internal ATA (`wwn-0x5000c50029c7d01f`) | sata | 0 | in use (state backups) |
> | `sdb` | "General UDisk" **14.6 GiB USB stick, whole-disk `crypto_LUKS`** | usb | **1** | container **CLOSED** |
> | `sdc` | identical second USB stick, whole-disk `crypto_LUKS`, different serial | usb | **1** | container **CLOSED** |
>
> **Do not touch `sdb` or `sdc`.** Two matching small-capacity USB sticks, each wholly LUKS-encrypted,
> each currently unopened, are the signature of **dual-control key-custody media** — consistent with the
> fleet's SOPS dual-identity custody plan and the dual-account four-eyes control. Their contents were not
> read and must not be read by this procedure; what is known is only that they are encrypted, removable,
> and present. Treat them as the most valuable objects in the building.
>
> This is not a hypothetical: **`/etc/fstab` line 27 already points at `/dev/sdb1`** — one of these two
> sticks. That means the original intent of the `/mnt/jol-backup` mount was plausibly *"the opened LUKS
> volume from removable backup media"*, which is a better off-premises design than the HDD, and it failed
> for three compounding reasons: the stick has **no partition table** (so `sdb1` can never exist), the
> container is **closed** (so no `/dev/mapper/…` exists either), and a removable USB device must never be
> a hard fstab dependency for a scheduled job. §6 item 1 is revised accordingly.

Before selecting anything, print the full inventory and confirm the target is the only blank non-removable
disk:

```bash
# 3.1.0 inventory + hard exclusions. Run this and READ it before continuing.
lsblk -d -o NAME,SIZE,TRAN,ROTA,RO,RM,MODEL,FSTYPE
lsblk -o NAME,FSTYPE,SIZE,MOUNTPOINTS /dev/sd* /dev/nvme*
# A target is only acceptable if ALL THREE hold:
TRAN=$(lsblk -dno TRAN "$CANDIDATE"); RM=$(lsblk -dno RM "$CANDIDATE"); SIG=$(sudo wipefs -n "$CANDIDATE")
[[ "$TRAN" == nvme && "$RM" == 0 && -z "$SIG" ]] \
  || { echo "ABORT: target is transport=$TRAN removable=$RM signature='${SIG:-none}'. Refusing to proceed."; exit 1; }
```

```bash
# 3.1.1 find the target by MODEL, not by nvmeXn1
for d in /sys/class/nvme/*; do printf '%-9s %s\n' "$(basename $d)" "$(cat $d/model | xargs)"; done
# the ADATA is the one reporting "ADATA LEGEND 900"; capture its node into a variable and use it once
TARGET=$(for d in /sys/class/nvme/*; do [[ "$(cat $d/model | xargs)" == "ADATA LEGEND 900" ]] && basename $d; done)
TARGET="/dev/${TARGET}n1"; echo "TARGET=$TARGET"
# ⚠ Re-read this line before every command below. If it prints anything other than the ADATA, STOP.

# 3.1.2 prove it is blank — no partition table, no filesystem, no data
sudo blkid -o list -w path "$TARGET" 2>/dev/null || true
lsblk -o NAME,FSTYPE,SIZE "$TARGET"
sudo wipefs "$TARGET"          # no-argument form: LIST only, writes nothing

# 3.1.3 health and identity, which cannot be read unprivileged
sudo nvme smart-log "$TARGET"        # critical_warning must be 0; temperature; percentage_used
sudo nvme id-ctrl "$TARGET" | grep -E '^(mn|fr|sn|nn|tnvmcap|vid|ssvid)' \
  || echo "UNVERIFIED: controller identity not readable without root"
```

**Abort conditions:** `wipefs` lists any signature, `smart-log` reports `critical_warning != 0`, or
`percentage_used` is not 0 on a supposedly new drive. Any of those means the disk is not what it appears.

> **Model-revision caveat (not measurable locally):** the LEGEND 900 is a **DRAM-less, HMB** drive with
> TLC NAND, rated 7000/4700–5400 MB/s and **600 TBW / 5 years** for the 1 TB part. Reviewers have
> documented ADATA changing this model's internals mid-production **without announcement**, so two units
> carrying the same name can differ. `sudo nvme id-ctrl` (controller/vendor id) plus the sustained-write
> test in §3.6 is how you establish what *this* unit actually is, rather than trusting the label.

### 3.2 Wipe, encrypt, format

```bash
# $TARGET was resolved by MODEL in §3.1.1 — re-read it here, do not rely on the earlier echo.
sudo wipefs -a "$TARGET"
sudo sgdisk --zap-all "$TARGET"
sudo parted "$TARGET" --script mklabel gpt mkpart jolhome ext4 1MiB 100%
PART="$(lsblk -no NAME "$TARGET" | tail -1)"     # re-derived, never hard-coded

# LUKS first — this is what closes D-2, and it is free because the filesystem is new.
sudo cryptsetup luksFormat --type luks2 "/dev/$PART"
sudo cryptsetup open "/dev/$PART" jolhome_crypt
# -m 1 : reserve 1 % for root instead of the ext4 default of 5 %. On 953.9 GiB that is the
#        difference between 9.5 GiB and 47.7 GiB held hostage from a filesystem whose only
#        writer is an unprivileged user. See §2.0 — the same knob is available on the
#        CURRENT /home today, with no migration at all.
# No stride/width/block-group tuning: this is one drive, not a stripe, and guessing at
# RAID geometry on a single NVMe makes the metadata layout worse, not better.
sudo mkfs.ext4 -L jolhome -m 1 /dev/mapper/jolhome_crypt
sudo tune2fs -c 30 -i 180d /dev/mapper/jolhome_crypt    # matches the hv01 HDD fsck convention
```

### 3.2b Mount options — two of them matter specifically on this drive

```
defaults,noatime,nodiratime
```

- **`noatime`** is not cosmetic here. The LEGEND 900 is **DRAM-less**, so every metadata write
  costs a read-modify-write against the host for mapping; an atime touch on each read is pure
  waste and shows up as unexplained write amplification on a drive with no local cache.
- **Do not put `discard` in fstab.** Continuous TRIM on a DRAM-less controller turns random
  reads into synchronous flushes. Enable the periodic instead:
  `sudo systemctl enable --now fstrim.timer` (weekly, and it will pick up the new mount
  automatically).
- `nofail` is **correct for a data disk** and **wrong for a scheduled backup destination** — the
  `/mnt/jol-backup` outage is what a `nofail` mount does to a job that never checks. If this
  filesystem ever hosts a backup target, the job must verify device identity itself
  (`stat -c %d` vs `/`), which is what `fix-jol-backup-mount.sh` and watchdog gate 2 do.

### 3.2c Layout decision — one filesystem, several directories, never several partitions

**Do not carve this disk into 3–5 partitions.** The whole of this thread is the argument:
`/home` reached 91 % with 8.4 GiB free while `/opt/jol`, **on the same physical disk**, had
383 GiB free. Partitions do not share a free-space pool; directories do. Splitting 953.9 GiB
into fixed slices reproduces that defect on new hardware, and each extra partition also costs
its own LUKS header, UUID, fstab line, mount unit and watchdog threshold — while gate 1's
absolute floor had to be capped at 20 % of each filesystem's own size *precisely because small
partitions mis-alert*.

Separate by **policy**, not by size — and policy differences are what make a directory earn its
place:

| directory | contents (measured in `/home` today) | backup policy |
|---|---|---|
| `tooling/` | JetBrains Toolbox 9.7 G, `.pyenv` 2.8 G, `Applications` 2.2 G, `snap` 3.6 G | **excluded** — reinstallable |
| `cache/` | `.cache` 13 G, regenerable part of `.qoder` 8.5 G | **excluded** — safe to purge |
| `archive/` | `Downloads` 3.6 G, `Documents` 4.4 G, stale worktree `wt-20261008` 0.75 G, `Dropbox` 1.1 G | **included** |
| `agent/` | `.hermes` 3.0 G, `.codex` 0.67 G | mixed — config in, caches out |

**Two exclusions that are not optional:**

1. **No marketplace-tree data on this volume.** `/opt/jolarca` deliberately lives on a different
   filesystem from `/opt/jol` (Intel LVM vs `nvme1n1p8`). That separation *is* the AGENTS.md
   §0.2 dual-tree boundary and the ISO 27001 A.8.13 org-transfer rationale. Placing a
   `jolarca*` dataset on a filesystem that also holds church-tier or developer data merges two
   audit surfaces into one and would require a DPIA.
2. **Do not move Docker here.** The data-root is already `/opt/jol/data/docker` (verified in
   `/etc/docker/daemon.json`) on a 152 GiB-free filesystem. Duplicating it creates two images
   stores and an ambiguous `docker context`.

> **If you choose the data-root shape instead of making this disk `/home`:** it works only via
> bind mounts or symlinks, and a bind mount that silently resolves to its parent filesystem is
> exactly what watchdog gate 2 was written to catch. Two consequences to plan for: `du -x` and
> `rsync --one-file-system` will skip the new mount unless it is named explicitly, and a backup
> job that enumerates mount points will quietly stop covering it — the same silent-gap class as
> D-1, which is still open.

**Key custody — do not skip.** The LUKS passphrase is now a Tier-1 secret. It goes into the existing
custody path (Vaultwarden / the SOPS-age custody plan in `docs/compliance/sops-age-key-custody-plan.md`),
entered by the operator, never into a file in a repo, never into `/etc/crypttab` as plaintext, never as a
CLI argument. Add a recovery key with `cryptsetup luksAddKey` and store that separately — a LUKS volume
with one passphrase and no recovery path is a self-inflicted data-loss event.

### 3.3 Mount via `/etc/crypttab` + `/etc/fstab`, by UUID

```bash
sudo blkid "/dev/$PART"        # take the UUID — never write /dev/nvmeXn1pN into fstab or crypttab
```

This is the exact lesson from the `/mnt/jol-backup` defect: a device **letter** in fstab, plus `nofail`,
plus a swallowed stderr, produced four silent days of lost backups. Reference UUIDs, and verify the mount
resolves to a different block device than `/`:

```bash
sudo systemctl daemon-reload
sudo mkdir -p /mnt/jolhome-staging
printf 'jolhome_crypt UUID=<luks-uuid> none luks,discard,noauto\n' | sudo tee -a /etc/crypttab
sudo cryptsetup open --test-passphrase "/dev/$PART" && echo "luks slot OK"
sudo mount /dev/mapper/jolhome_crypt /mnt/jolhome-staging
[ "$(stat -c %d /mnt/jolhome-staging)" != "$(stat -c %d /)" ] && echo "OFF-DEVICE PASS" || echo "FAIL: resolves to /"
```

### 3.5 Gate
`stat -c %d /mnt/jolhome-staging` differs from `stat -c %d /`, and `df` reports ~900 GiB free.

### 3.6 Sustained-write characterisation — run this BEFORE planning the Phase 2 window

The LEGEND 900 is **DRAM-less** and relies on a dynamic SLC write cache. A short burst benchmarks at the
rated ~4.7 GB/s; a large sequential copy runs *past* the cache and drops to native TLC speed. Phase 2 is
a 76 GiB `rsync`, which is exactly the workload that crosses that boundary — so measure it now, on an
empty disk, rather than discovering it mid-migration with `/home` unmounted.

```bash
# Executed by scripts/maintenance/benchmark-jolhome-writes.sh (installed as
# /usr/local/bin/jol-write-bench.sh). Read-only plan first:
bash scripts/maintenance/benchmark-jolhome-writes.sh                    # DRY_RUN=1
# then, as root:
DRY_RUN=0 sudo jol-write-bench.sh
```

The script exists rather than the pasted command because the manual form is three steps
where the middle step is the evidence and the last is the one people skip. It writes
32 GiB as sequential 1 GiB `oflag=direct` steps, **each at its own seek offset** —
rewriting a growing file from offset zero yields a cumulative average that hides the
very cache transition being looked for — records every interval to
`~/.local/share/jol-fleet-health/write-bench-<utc>.tsv`, removes its test file on any
exit path, and **verifies that removal by post-state** rather than by having run `rm`.

> **The evidence path is resolved from the invoking operator, not from `$HOME`.** The
> mutating path requires uid 0, so under `sudo` `$HOME` is `/root`, and the first version
> of this script wrote the samples under a `700 /root` while `--report` — deliberately
> reachable without root — looked in the operator's own home and answered "no benchmark has
> been run yet" for a measurement that had. It now resolves the home of `SUDO_USER` via
> `getent`, hands the file over with `chown`, and prints the resolved path plus the invoking
> uid in the plan so the operator can see where the evidence will land before writing 32 GiB.
> In a genuine root shell (`rescue.target`, which is where this is meant to run) there is no
> `SUDO_USER` and `/root` is correct.

Read the last measurement without root:

```bash
/usr/local/bin/jol-write-bench.sh --report
```

Refusals, each its own token and each fixture-tested: the target is not mounted, the
target resolves to `/` (the exact `/mnt/jol-backup` failure from this thread), the
backing source is not `/dev/mapper/jolhome_crypt`, or the target already holds
something. An empty input, one sample, two samples or all-zero rates produce a refusal
token, never a number.

What it reports: peak, **sustained** (the mean of the last third of intervals, not of
all of them — a whole-run mean averages the fast SLC phase into the slow TLC phase and
describes neither), the collapse time, and the resulting copy window for a 76 GiB
payload **rounded up**, because a truncated window is a window that runs out.

> A note on how this section was verified rather than assumed: the first draft of the
> collapse detector scanned for any sample at or below half the eventual maximum, which
> reported a cache cliff at 20 s on synthetic data where the drive was simply speeding
> up from 100 to 1000 MiB/s. A collapse is now only searched for after the last peak
> sample. Mutation counts, stated per suite because an earlier draft of this line merged
> two different harnesses: **12 mutants against this script's three pure functions**
> (`plateau_summary`, `target_verdict`, `operator_home`) — 7 from the t8/t9 harness plus 5
> targeting `operator_home`'s individual decisions — and **4 separate mutants** against
> `boot_posture_verdict` in the migration suite. All 16 are recorded red; the `operator_home`
> set is in
> `scripts/maintenance/tests/test-write-bench.sh` (36 fixtures), including the
> whole-run-mean and truncate-instead-of-ceil variants.

**Expected:** a high rate for the first chunk, then a visible plateau. The plateau is
the speed that sets the Phase 2 copy window — at 300 MB/s, 76 GiB is roughly 5 minutes;
if the plateau is near 100 MB/s it is closer to 15, before verification passes. Plan the
rescue-mode window from the measured plateau, not from the vendor's peak figure.

The script's own summary already applies that rule, so the number to write into the
Phase 2 booking is the `WINDOW_MIN_FOR_76GIB` line it prints, not the peak.

> If `fio` is available, `fio --name=seq --rw=write --bs=1M --size=32G --runtime=120 --time_based
> --direct=1 --filename=/mnt/jolhome-staging/.fio` gives the same answer with a per-interval breakdown,
> which makes the collapse point obvious.

### 3.7 Rollback
`wipefs` and `sgdisk` are destructive to whatever was on that disk — which is why §3.1 proves it is blank
first. Everything after that is recoverable by deleting the partition and reformatting; no Linux data has
been touched yet.

---

## 4. Phase 2 — move `/home`

> **Decision recorded 2026-11-05 (owner): TPM2 auto-unlock is NOT wanted now — "maybe later".**
> `provision-jolhome-disk.sh` already defaults `TPM2_ENROLL=0`, so nothing changes; the opt-in and its two
> failure modes stay documented so a future reader knows this was decided rather than overlooked. The
> volume therefore requires **a human passphrase at every boot**, which means an unattended reboot after a
> kernel update will sit at the unlock prompt until someone types. That is the accepted cost of the
> decision, and it is why the recovery keyslot in §3 step 3 is mandatory rather than optional.

This phase requires `/home` to be quiet. **The IDE, this agent, and every browser are writing to it.**
Do it from a rescue target, not from the running desktop.

> **Executed by `scripts/maintenance/migrate-home-to-jolhome.sh` (installed as
> `/usr/local/bin/jol-migrate-home.sh`).** The steps below are what that script does; run the
> script rather than retyping them. `--preflight` is read-only and safe from the desktop — it
> reports readiness, the free-reserve win, and the boot-prompt consequence.
>
> **Rewritten again on 2026-11-06, after the cutover was audited line by line against the live host.**
> Seven further defects were reproduced by execution, and every one of them was load-bearing:
>
> 1. **The cutover could never have run.** The resolver demanded `$1 ~ /^UUID=/`; the live `/home` line
>    is `/dev/disk/by-uuid/cfe5c075-… /home ext4 defaults 0 1`. Measured: **0 matches**, so it died at
>    its own identity guard before copying anything. `--preflight` never opened `/etc/fstab` at all,
>    so it reported `PREFLIGHT CLEAN` over a guaranteed abort. Both source forms are now normalised to
>    a UUID and resolved by one function that preflight and cutover **share** — a readiness check that
>    measures something other than what the run will measure is not a readiness check.
> 2. **The post-condition shared the blind spot.** Feeding the real tokens to `rewrite_fstab` left
>    **two live lines mounting `/home`** while the guard counted only `/^UUID=/` lines, saw exactly 1,
>    and PASSED. Booting that file silently shadows one filesystem with another. Fixing only the
>    resolver would have shipped a bricked boot behind a green gate — the counter now ignores the
>    source form entirely.
> 3. **The quiescence guard was unsatisfiable.** It counted processes by the uid owning `/home` —
>    `root`, on every Ubuntu — measured **411** of them against a limit of **8**, of which 753 `/proc`
>    entries are kernel threads present in *every* target including rescue. It refused in the correct
>    state as well as the wrong one, and the population it ignored (the operator's 240 processes, the
>    ones actually writing) is the one that can corrupt a copy. Quiescence is now measured directly:
>    processes whose cwd/exe/open-fd resolve under the source, live login sessions, nested mounts,
>    whether the source is mounted read-only, and whether rescue.target is the active target.
> 4. **An interrupted copy could neither be resumed nor identified.** The empty-destination guard
>    treated "half a migration" and "someone else's data" as one finding and refused both, so the
>    only way forward was to delete the partial copy — the destructive act the guard exists to prevent.
>    A state marker is now written **before** any data, and resume requires `RESUME=1` explicitly.
>    Foreign data is still refused, and nothing is ever erased to make room.
> 5. **Verification compared metadata, not content.** `rsync -aHAXn` decides by size+mtime; the entry
>    count was `dst >= src`, which the script's own comment excused for `lost+found` — measured on a
>    fixture holding one of two source files, **src=2 dst=3 PASSED**. Zero content checksums existed
>    in the whole file. There are now five checks, and the whole tree is compared by checksum.
> 6. **`lost+found` broke the metadata comparison.** It is generated by mkfs, so it legitimately
>    exists on one side only; a byte-perfect copy produced 1 diff line and died. It is now normalised
>    out of the diff and accounted for explicitly in the count.
> 7. **Nested mounts were neither inventoried nor excluded.** The copy used `rsync -aHAXS` with no
>    `-x` while the counts used `find -xdev`: anything mounted under `/home` would have been
>    materialised onto the new volume as ordinary files and then been invisible to the check that is
>    supposed to prove the copy worked.
>
> The original four defects, retained because they still shape the design:
>
> 1. **`sed -i.bak 's|UUID=<old-home-uuid>.*|…|'` contained a literal placeholder.** A sed
>    pattern that matches nothing is a *silent no-op* — the same class as every "passed and
>    never ran" gate in this thread. The script resolves both UUIDs from the live fstab and
>    refuses unless each matches **exactly one** line.
> 2. **It wrote `/dev/mapper/jolhome_crypt` as a device path into fstab**, contradicting the
>    identity-by-UUID rule this repo enforces everywhere else — and contradicting §3.3, which
>    mounted the same filesystem by UUID minutes earlier.
> 3. **It used `nofail`** — the exact option that let `/mnt/jol-backup` degrade into an
>    ordinary directory on `/` and silently lose four nights of Terraform state backups.
>    §3.2b rejects `nofail` for this volume on purpose; §4.4 reintroduced it. A `/home` that
>    fails to mount **must** be loud: a silent empty `/home` means no SSH keys, no repos, and
>    a desktop that looks fine.
> 4. **It never removed the staging line.** After the swap the *same* ext4 UUID would be
>    declared at both `/home` and `/mnt/jolhome-staging` — two systemd mount units for one
>    device, and the `0 2` fsck pass applied twice. The correct edit **repurposes** the
>    staging line: same UUID, same options, new mount point. One line commented, one line
>    changed, nothing added. That rewrite is a pure function with 153 fixtures
>    (`tests/test-home-migration.sh`), because it is the one edit here that can stop the
>    machine booting into a usable state.

```bash
# 4.0 from the desktop, now: is the window ready? (read-only, no root needed)
/usr/local/bin/jol-migrate-home.sh --preflight

# 4.1 optional headroom, not a prerequisite — ~3.7 GiB, no reboot, reversible (§2.0)
sudo tune2fs -m 1 /dev/nvme1n1p7 && df -h /home

# 4.2 refresh the backup so the safety net describes the tree being moved.
#     The cutover refuses a proof older than PROOF_MAX_AGE_H (6 h), so do this
#     inside the window, not the night before.
sudo DRY_RUN=0 /usr/local/bin/jol-backup-home.sh

# 4.3 leave the desktop. rescue.target stops the user sessions; local-fs.target
#     still runs, so the LUKS volume is unlocked and the staging mount is present.
sudo systemctl isolate rescue.target

# 4.4 take the source OFFLINE. This is the step the old §4.4 never had, and the
#     reason the quiescence guard could not be satisfied: while /home is mounted
#     read-write, *something* is always writing into it.
#     Resolve the partition by UUID — node names moved on 2026-11-05.
sudo umount /home
sudo mkdir -p /mnt/home-src
sudo mount -o ro /dev/disk/by-uuid/cfe5c075-9637-4b8d-9912-d8e6acdc2472 /mnt/home-src
findmnt -no SOURCE,OPTIONS /mnt/home-src        # must show ,ro and the p7 device

# 4.5 plan, then execute. The script refuses unless the source is provably quiet,
#     the staging mount is real and off-disk, the destination is empty OR a marked
#     partial run of this very script with RESUME=1, the backup proof is fresh,
#     the recovery keyslot is VERIFIED and attested, and the target has >=110 %
#     of the payload free. DRY_RUN=1 now reaches and prints the fstab plan instead
#     of dying in its own verification of a copy it deliberately did not make.
# COPY_SRC says where to READ the bytes from. It is NOT the fstab entry being
# rewritten: HOME_MOUNT stays /home, which is the whole reason these are two
# variables. The 11:05Z batch used one name for both jobs and so documented a
# procedure the script could not execute.
sudo COPY_SRC=/mnt/home-src DRY_RUN=1 /usr/local/bin/jol-migrate-home.sh
sudo COPY_SRC=/mnt/home-src DRY_RUN=0 CONFIRM_CUTOVER=1 /usr/local/bin/jol-migrate-home.sh
```

**If the copy is interrupted** (power loss, Ctrl-C, a full destination): re-run the **same**
command with `RESUME=1` added. The script recognises its own state marker at
`/mnt/jolhome-staging/.jol-home-migration-state`, and resumes without `--delete`. If the
destination holds entries that are **not** in the source tree it reports `FOREIGN_DATA` and
stops; if it holds entries that **are** in the source but no marker exists, it reports
`ORPHAN_PARTIAL` and stops. In neither case does it merge into or erase anything — that
refusal is the control, and an operator who wants to discard a partial copy must do it by
hand, having looked at it.

```bash
# 4.6 REBOOT — deliberately not `mount -a`. The retired partition is still mounted
#     read-only at /mnt/home-src while the new fstab points /home at the encrypted
#     volume; `mount -a` would try to stack one over the other. A reboot resolves both
#     cleanly, and it is where the LUKS passphrase prompt appears on the console — which
#     is served before local-fs and therefore before sshd, so it needs a person at the
#     physical terminal; SSH cannot answer it.
sudo umount /mnt/home-src
sudo reboot
```

The script's own verification gate — **six** independent checks, because the rsync exit code
is the thing being checked, not the check. Every one runs through `probe()`, which separates
stdout from stderr into files and returns the command's REAL status: a comparison that could
not read anything must not be able to report agreement.

```text
verify 1/6  rsync -c (CONTENT, whole tree) reports ZERO differing entries. The transfer root
            "./" is excluded here — it carries directory attributes, not content — and is
            compared for mode and ownership in 3/6 instead, so the exclusion is not a gap.
verify 2/6  entry count is EXACT: dst == src. lost+found, the resume marker and
            .rsync-partial are excluded at the PROBE, on both sides, so the decision function
            never re-derives the same exclusion. An earlier draft did both and aborted a
            perfect copy whenever the source had no lost+found.
verify 3/6  STRUCTURE: type, mode, owner:group, LINK COUNT and symlink TARGET for every
            entry, plus the root's own attributes, plus recursive ACL and xattr dumps.
            A hard link collapsed into two independent files changes no path, mode, owner,
            content or entry count — link count is the only field that sees it, and nothing
            in the previous five checks could.
verify 4/6  content checksums — sha256 manifests over the critical paths (sample mode) or
            both whole trees (bytes), with the manifest ROW COUNT cross-checked against an
            independent file count so an unreadable file cannot vanish from both sides and
            look like agreement. CONTENT_VERIFY=off is refused.
verify 5/6  secret tree byte-identical via `diff -rq` EXIT STATUS ONLY — never printed. rc 1
            is a mismatch; any other non-zero is an ABORT, not a pass and not a verdict.
verify 6/6  no rsync .rsync-partial directory survives on the destination.
```

getfacl has no `-x` on this host and getfattr is not installed at all. Both builders report
rc=127 when their probe is unavailable and the caller refuses, rather than reading an empty
dump as "no ACLs" or "no xattrs" — which is exactly how the first draft of the ACL check
passed on a tree it had not read.

and its post-conditions on the rewritten fstab, which is what turns a bad rewrite into an
abort instead of a machine that will not log anyone in:

```text
exactly ONE live line mounts /home, in ANY source form  ·  ZERO lines still mount the staging
path  ·  the PHASE2-CUTOVER rollback marker is present (its absence means nothing was matched)
·  it references the mapper's real UUID  ·  it has NO nofail  ·  no OTHER mount point's line
count changed  ·  the file is built to a temp name, re-read and compared, then renamed atomically
·  after install, the same predicates are re-run against the file on disk
```

Installing the new fstab additionally requires the operator token `CONFIRM_CUTOVER=1`. Printing
a plan is safe from a desktop; writing the line that decides what this machine mounts as `/home`
is not, and that difference is now an argument rather than a judgement call.

**Do not delete the old `nvme1n1p7` contents** (this is `p7` on the OS disk — note it was reported as
`nvme0n1p7` on 2026-11-04, before the enumeration shift). Leave them in place as the rollback for at least
a week of normal work. That partition becomes free capacity only after that.

> A cleaner variant of 4.4, preferred if you want it reversible by hand: keep `/home` on `p7` and bind-mount
> the new volume over the specific heavy directories instead. That avoids a rescue-mode window entirely, at
> the cost of `/home` staying small. Decide before §4.0, not during it.

### 4.0 Prerequisites before the window is booked (all measured 2026-11-05)

> Statuses in the table below use the three labels defined in
> `docs/compliance/sops-age-key-custody-plan.md` §3a — **OBSERVED** (a command ran
> and its output is reproducible), **ATTESTED** (a human declared it; not a
> measurement), **UNVERIFIED** (the check could not be performed from this
> vantage; says nothing about the underlying state). An absence may only be
> asserted from somewhere that could have seen the thing.

Each of these is checked by `jol-migrate-home.sh --preflight`, so none of them has to be
remembered. They are listed here because the window is short and a surprise inside it is
expensive.

> **What the Phase 0 backup evidence does and does not prove, measured 2026-11-06.**
> The snapshot `/mnt/jol-backup/jol-home-backup/home-20261106T093000Z` is listable,
> holds 1,075,383 entries of which 936,290 are regular files, and `jol/.ssh` (13
> entries) and `jol/secrets` (7 entries) are **present** — presence was checked by
> name, their contents were not read, per Tier-1. Forty sampled small regular files
> were read and hashed cleanly by uid 1000. **1,351 entries are NOT readable by uid
> 1000** (concentrated in `jol/.cache` 1048 and `jol/snap` 260), so "the backup is
> readable" is true of what was sampled and false as a universal statement.
> **No restore drill of this snapshot is recorded anywhere in this repository.**
> That is the honest form of the claim, and it is narrower than the one this
> paragraph carried before 2026-11-07. The earlier version read "no restore drill
> has ever been performed on this host", supported partly by
> `proxmox-backup-file-restore` being absent. That inference is invalid: the tool
> is one route to a drill, not the only one — a PBS mount, a loop-mounted image,
> `pbs-proxy`, or a manual `tar`/`rsync` of an extracted group would all have
> worked, and none leaves the binary installed. Absence of a tool describes the
> tool.
>
> So: readability of a sample was OBSERVED; restorability is **UNVERIFIED**, and
> the gap is an outstanding action rather than a completed one. Reading files
> proves that files can be read. Only restoring them and comparing byte-for-byte
> proves the backup can carry the host.

| # | Precondition | Status | Who closes it |
|---|---|---|---|
| 1 | Recovery keyslot **verified to open the volume**, attested into custody, **and reachable when /home is not** | **OPEN** — no attestation exists; `/var/lib/jol-workstation` is `drwx------ root:root`, so an unprivileged run can only report UNVERIFIED. Since 2026-11-06 the gate also refuses an artifact without `reachable_without_home=yes`: after the cutover the passphrase is typed at a boot prompt with no `/home` mounted, so a secret whose only copy lives under `/home` is not a recovery path at all, and the old artifact would still have read PASS | owner: place the passphrase in Vaultwarden, then `sudo jol-record-custody.sh` and answer the reachability question |
| 2 | A **current** Phase 0 backup proof (≤ 6 h) | **STALE BY DESIGN** — the 13:10Z snapshot ages out; re-run before the window | owner: `sudo jol-backup-home.sh` |
| 3 | The scripts are actually installed on the host | **FAILING** — probed against the names derived from the installer's own `TARGETS` array: three of six are absent from `/usr/local/bin` (`jol-migrate-home.sh`, `jol-record-custody.sh`, `jol-write-bench.sh`), and the three that exist (`jol-fix-backup-mount.sh`, `jol-backup-home.sh`, `jol-provision-home-disk.sh`) are all mode `750 root:root` and so unreadable by uid 1000 — and after the reclassification landed in this same thread, **all three** of them are manifest-`755` but deployed-`750`, i.e. the per-target-mode change is not on the host at all. Their content is therefore **UNVERIFIABLE** by uid 1000 — not "drifted", unreadable | owner: one `DRY_RUN=0 sudo install-workstation-scripts.sh` (or the repo copy) re-run |
| 4 | §3.6 sustained-write measurement recorded | **OPEN, and it is a planning prerequisite, not a code-enforced gate** — measured 2026-11-06: nothing in `migrate-home-to-jolhome.sh` or `backup-workstation-home.sh` reads the benchmark evidence, so no gate will refuse the cutover without it. Its stated purpose is to size the copy window; until it exists the window is a guess, and a window that runs out mid-migration leaves `/home` unmounted. Run it, but do not describe it as blocking when it is not | owner, as root |
| 5 | Boot posture is not a trap | **PASS** — crypttab options `luks`, and both `Automatic-Reboot` and `Automatic-Reboot-Time` are commented out in `50unattended-upgrades`, so nothing reboots the machine into a prompt nobody is there to answer. The gate fails if the pair ever becomes real | automatic |
| 6 | `tune2fs -m 1` on `/home` | **OPEN — and the cheapest risk reduction available on this host, wrongly deprioritised twice.** Re-measured 2026-11-07 over 106 samples / 1.91 days: drain ≈ **400 MiB/day** (§2.0 has the method and the per-day table), so at `CAP_MIN_FREE_MIB=4096` the alert floor is ~**8–9 days** away untreated and ~**20 days** after this change. The row previously read "not urgent" and claimed "no fill rate is derivable yet"; that rested on a 9-sample / 0.773 h window and on a 27 MiB/day figure that was ~15× too low. Both now superseded. It returns ≈4.7 GiB of the 5 % root reserve for one command and no data movement | owner, as root |
| 7 | **NEW 2026-11-06** — the source can be staged offline: `/home` unmounted and its partition mounted read-only at `/mnt/home-src` | **NOT YET EXERCISED** — the corrected quiescence gate treats a live read-write `/home` as `LIVE_RW_SOURCE` and refuses the cutover from it. This is the intended shape, not a regression: the old guard could never be satisfied at all | owner, inside the rescue.target window (§4.4) |

Item 3 blocks items 1, 2 and 4 in practice: the operator cannot run what is not installed.
Item 3 is also the only one that closes itself: `install-workstation-scripts.sh` needs no
prior installation to run, because it is read from this repo — one `sudo DRY_RUN=0` against
the repo copy puts all six in place at their manifest modes, and its verify pass then
compares each installed sha256 against the repo and fails on a mode mismatch.

### 4.4b What the installed tooling is allowed to depend on (added 2026-11-06)

The recorder used to default `GATE_SCRIPT` to
`/opt/jol/repos/jol-infrastructure/scripts/maintenance/migrate-home-to-jolhome.sh` and
`awk` the custody gate out of it. That path is owned by uid 1000 and edited by
whichever session is working in the checkout, so the file deciding whether a
custody attestation is valid was whatever that file said at the moment it was
read. A gate read from a writable source is not a gate.

The replacement is an **interface, not a path**. `migrate-home-to-jolhome.sh` is
the single owner of `custody_verdict` and exposes it as:

```
jol-migrate-home.sh --check-attestation <artifact-path>
    stdout : exactly one verdict token from the branch table
    rc     : 0 PASS · 1 any other verdict · 2 the artifact could not be read
```

**Revised 2026-11-07.** The first version of this resolved the helper through a
candidate list — `$MIGRATE_HELPER`, then the installed copy, then the recorder's
own sibling in the same checkout — accepting any helper writable by nobody but its
owner, and its final trust step was to **execute** the candidate and inspect the
answer. Three separate problems, all real:

- **A fallback makes the strict path optional.** If `/usr/local/bin` was absent or
  replaced, the recorder degraded to a checkout instead of failing. A control that
  silently steps down is a preference.
- **"Writable by nobody but its owner" is not root control.** It was chosen to keep
  this host's `664 jol:jol` review checkout usable; the effect was that on a
  privileged run the accepted file did not have to belong to root at all.
- **Execution is not evidence.** Trust was finalised by running the helper and
  checking that it printed `EMPTY`. But running unreviewed code as root is the
  objective of a substitution attack, not a test of it — the answer arrives after
  the side effects.

What is in place now, in this order, with every fact gathered **without executing
anything**:

| step | requirement | source of the fact |
|---|---|---|
| 1 | location is the fixed `/usr/local/bin/jol-migrate-home.sh`; under uid 0 a `CUSTODY_HELPER_ROOT` override is **refused**, not honoured | constants in the recorder |
| 2 | no symlink at the helper path or anywhere in its ancestor chain | `test -L` |
| 3 | regular file, readable | `test -f`, `test -r` |
| 4 | owner is **uid 0** while privileged | `stat -c %u` |
| 5 | no group or other write bit on the file | `find -perm /022` |
| 6 | every ancestor (`/`, `/usr`, `/usr/local`, `/usr/local/bin`) owned by uid 0 with no group/other write — because replace-by-rename needs write on the **directory** and none on the file, so a writable parent voids every property the file has | `ancestors_trusted` |
| 7 | **sha256 equals the committed pin** | `sha256sum` |
| 8 | only now: run it and require `EMPTY` / rc 1 | the interface probe |

Measured on this host, the privileged chain satisfies steps 1–6 as it stands:
`/usr/local/bin`, `/usr/local`, `/usr` and `/` are all `uid=0 mode=755`. So this is
a control that actually passes here, not an aspiration that would be disabled.

The probe at step 8 is an **interface-conformance and liveness check**. It is not
what trusts the helper, and it must not be described that way — fixture 15d proves
why: a helper at the right path, mode 755, answering `EMPTY` correctly and then
`PASS` to everything is refused at step 7 and **never executed**. That ordering is
asserted with a tripwire rather than by reading stdout: the candidate's own first
command writes a sentinel file, so "the sentinel is absent" is direct evidence that
execution did not happen. Fixture 15g2 is the alive check that makes those
negatives meaningful — with the tripwire's own digest pinned, the sentinel DOES
appear, so its absence elsewhere means refused-before-exec, not "nothing ever ran".

**Development and test are separate from the privileged path.** `CUSTODY_HELPER_ROOT`
is honoured only when the process is unprivileged, and unprivileged the recorder
cannot write an artifact at all (it dies at the uid 0 check first). The seam
therefore relocates a directory that grants nothing, while the digest, symlink and
writability rules still bind — which is what keeps it honest. An earlier draft
applied the full strict ancestor walk to the seam too; the seam lives under `/tmp`,
which is root-owned and `1777`, so no unprivileged fixture could ever satisfy it.
An unsatisfiable rule is not a safer rule: it gets switched off.

### 4.4c Verification added, and what still is not verified

| control | what it proves | how |
|---|---|---|
| hard-link **equivalence groups** | not that link *counts* match but that the **same paths share an inode**. Four files, identical content, `nlink=2` everywhere on both sides, re-paired across the copy: the structure manifest compares byte-identical and cannot see it. Groups are keyed by inode *within* each side and the resulting **path sets** are compared | fixture 25 reproduces that exact partition and asserts 4 differing rows on the crossed tree and 0 on a faithful `rsync -aHAXSX` |

**Retraction, 2026-11-07.** The report that introduced the group check also claimed
a residual limit: that two separate hard-link groups holding identical content at
identical sizes would still be indistinguishable. **That claim was wrong and is
withdrawn.** It described the first draft, which keyed groups by
`(content hash, nlink)` and therefore merged all four paths into one row on both
sides. The shipped design keys by **inode within each side** and emits one row per
inode containing that inode's path set, so two identical-content groups remain two
rows with different membership, and re-pairing them changes the rows. Measured
directly: source rows `a/f1,a/f1b` and `b/f2,b/f2b` versus crossed rows
`a/f1,b/f2b` and `a/f1b,b/f2` give **4 differing rows**, and a faithful
`rsync -aHAXSX` copy gives **0**. There is no residual limit in this check beyond
the obvious one — a group whose members lie partly outside the scanned tree is
reported by the members inside it, identically on both sides. The wording survived
from the discarded draft; the code did not.
| `df` is read via `-P` | a long device or mount name cannot wrap the row and feed the continuation line back as data. The old `\| tail -1` form did exactly that, and an empty result made the reserved-block arithmetic report a healthy `0 MiB` | fixture 27 captures the argv the caller actually sends |
| path characters | a newline in a mount point splits it into two entries in every line-oriented probe, so a nested mount could slip past the guard that exists to refuse it. Refused before anything is read or written. **Spaces are accepted** — they are handled correctly, and refusing them would be an overreach that breaks real mounts | fixtures 26 and e2e 17 |
| post-install window | a failed `daemon-reload` after the rename is reported as `WARN` with the re-run instruction, the fstab on disk is proven installed, and the rollback backup is proven to exist. Exit status stays 0 **by design**: the file is already correct and the generator re-reads it at boot, so a non-zero exit would invite an operator to "fix" a file that needs no fixing | e2e 16 |

**Not covered, and not claimed as covered:** the recorder's interactive half —
keyslot prompt, `cryptsetup` verification against a real volume, location choice,
reachability answer, artifact write — is not exercised end to end by any fixture.
It resolves `LUKS_DEV` and asserts it is a real block device *before* it reaches
the terminal, and no unprivileged temp fixture can provide one. That path needs
one scripted run against the real volume, and until then it is an open item rather
than a green tick. `reachable_without_home=yes` is separately an **operator
attestation**, not a measurement: no code can verify where a human keeps a secret,
and the proof of it is a drill that has not been performed.

### 4.4d Installing the reviewed tooling: exact scope, capture, and rollback

**Prepared 2026-11-07 and NOT executed.** Nothing in this section has been run
against the host; it is the plan that requires approval.

The installer takes no filter argument: it loops a fixed `TARGETS` array and
installs all six. Narrower installation is therefore **not supported by the tool** —
hand-copying a subset works but forfeits the sha256 parity check, the per-target mode
assertion, the dirty-source guard and the new gate-interface verification, so it is
not recommended and is not what is planned here.

#### The six destinations, inspected individually

Measured on this host at 2026-11-07 by uid 1000. No wildcard was used for the
inspection or recommended for the capture, because a glob silently changes meaning
when a file appears or disappears between the capture and the restore.

| installed name | existed before? | mode / owner | size | mtime | ACL | xattrs | prior digest |
|---|---|---|---|---|---|---|---|
| `jol-fix-backup-mount.sh` | **YES** | `750 root:root` | 17712 | 2026-11-05 16:29:49.489 +0200 | plain POSIX `rwx r-x ---`, no extended entries (OBSERVED, `getfacl` rc=0) | **0** (OBSERVED, `os.listxattr`) | **UNVERIFIED** — unreadable at uid 1000 |
| `jol-backup-home.sh` | **YES** | `750 root:root` | 16573 | 2026-11-05 16:29:49.646 +0200 | plain POSIX, no extended entries | **0** | **UNVERIFIED** |
| `jol-provision-home-disk.sh` | **YES** | `750 root:root` | 34033 | 2026-11-05 16:29:49.919 +0200 | plain POSIX, no extended entries | **0** | **UNVERIFIED** |
| `jol-migrate-home.sh` | **NO — absent** | — | — | — | — | — | n/a |
| `jol-record-custody.sh` | **NO — absent** | — | — | — | — | — | n/a |
| `jol-write-bench.sh` | **NO — absent** | — | — | — | — | — | n/a |

Two things this table is careful about. The three prior digests are **UNVERIFIED, not
unknown-and-therefore-absent**: `/usr/local/bin` is `755 root:root` so the names are
listable, while the files themselves are `750` and unreadable to uid 1000 — which is
exactly why root must take the capture. And `lsattr` returned `Permission denied`, so
**ext2 flags on those three files are UNVERIFIED** as well; only xattrs were settled,
by `os.listxattr`, which needs no read permission on the file.

#### Capture before installing — a tool, not a shell block

The installer overwrites in place and keeps **no** copy of what it replaces, so a
capture is the only rollback point for the three pre-existing files.

This step used to be the fenced bash block above. It was wrong three times, and an
operator found all three by pasting it into a login shell:

1. It wrote to `/root/jol-bin-capture-<TS>`. `/root` is `700 root:root`, so the
   `mkdir` failed for an unprivileged caller, the `cp` then targeted a directory
   that did not exist, and the run produced only errors.
2. Even aimed somewhere writable it could not work without root, because the three
   pre-existing files are `750 root:root` and unreadable to uid 1000 — the very
   reason their prior digests were recorded as UNVERIFIED.
3. It aborted with `exit 1`. In a script that is right; pasted into a terminal it
   closes the session, so the failure handler destroyed the place reporting it.

A procedure whose correct use depends on the operator noticing it must be run as
root, in a script, and not pasted, is not a rollback plan. It is now a tool:

```bash
# plan, no root, writes nothing — read what it found before escalating
/opt/jol/delivery/jol-infrastructure-home-migration/scripts/maintenance/capture-installed-workstation-scripts.sh

# capture
sudo env DRY_RUN=0 \
  /opt/jol/delivery/jol-infrastructure-home-migration/scripts/maintenance/capture-installed-workstation-scripts.sh

# prove the capture before relying on it (read-only)
.../capture-installed-workstation-scripts.sh --verify /var/backups/jol-workstation/pre-install-<TS>
```

What the tool guarantees, and why each one is not decoration:

- **Names are derived from the installer's own `TARGETS` array**, never recalled
  here. A hand-copied list has already produced a probe wrong in both directions on
  this host. An empty derived list aborts; a capture of nothing looks exactly like
  success.
- **Every copy is re-hashed against its original** before the run is called good.
  `cp -a` exiting 0 is not evidence that the copy equals the source.
- **`_CAPTURE_COMPLETE` is written last**, so an interrupted directory can never be
  mistaken for a rollback point — and `--rollback` refuses one.
- **`--verify` reports how many entries it examined** and fails on zero. The first
  draft of that function filtered on the wrong manifest field, matched nothing, and
  printed "capture verified" about files it had never opened; fixtures 4c/4d and the
  entry-count check are what keep that from coming back.
- **`xattrs:` is read via `python3 os.listxattr`**, because `getfattr` is not
  installed on this host (measured: command not found). A missing binary reports
  nothing, and nothing must not be written as "no xattrs".
- **Destination is `/var/backups/jol-workstation`** — on `/`, so it survives a
  reboot (unlike `/tmp`) and survives Phase 2 (unlike `/home`). Each directory level
  is chmod 700 explicitly, because `mkdir -p -m` applies the mode only to the
  deepest component.

Abort rule unchanged: **if the capture fails, do not install.**

Abort rule: **if capture fails, do not install.** A failed capture leaves the three
existing files with no prior copy, and `install -o root -g root` will have replaced
them by the time the loop notices. `ABSENT-PRE-INSTALL` is recorded per name because
that record is what licenses deletion during rollback — "demonstrably introduced by
this installation", evidenced rather than remembered.

#### Prerequisite order — this is not interchangeable

Removing the checkout fallback (see §4.4b) turned the installed gate helper into a
hard prerequisite for recording custody. The chain is therefore strictly ordered, and
running it out of order now fails rather than quietly degrading:

```
1. capture-installed-workstation-scripts.sh             (root for the capture; abort on failure)
2. install-workstation-scripts.sh                     (root)
3. jol-record-custody.sh                              (root, DRY_RUN=0, at a terminal)
4. jol-migrate-home.sh --preflight                    (root; expect rc 0 or 1)
5. book the rescue.target window, then Phase 2
```

Step 3 cannot precede step 2. Measured directly, on 2026-11-07, an operator hit
exactly this: `sudo env DRY_RUN=0 /usr/local/bin/jol-record-custody.sh` failed with
`env: '/usr/local/bin/jol-record-custody.sh': No such file or directory` because
installation had not been approved yet, and only three older scripts were present.

That first failure is the benign one. The dangerous version of the same
mis-ordering was in the tooling itself and is now fixed: the recorder used to check
the gate helper **92 lines after** prompting for the keyslot and invoking
`cryptsetup` for the passphrase. So a pre-installation run would ask a human to type
the recovery secret, choose a location class, answer the reachability question and
write the artifact — and only then discover there was nothing trustworthy to check it
against, delete the artifact, and exit. The transcript looks like a verification that
failed, and the natural (wrong) inference is that the passphrase is bad.

The recorder now resolves the helper **before** it requires a terminal, and says so
in those words (`Nothing has been asked of you yet, and nothing was written`).
`DRY_RUN=1` reports the same chain read-only, so the prerequisite can be checked in
advance rather than discovered mid-run. The point-of-use re-check was kept as well:
the window between the two contains a human typing a secret, which is minutes of
filesystem change, and settling trust once at the front would have traded a wasted
passphrase entry for a TOCTOU gap.

Fixtures 32a-32l pin the ordering. They assert it against the source by line number,
**not** behaviourally, and the reason is a real coverage limit rather than laziness:
no unprivileged fixture can reach that code at all, because the recorder asserts
`LUKS_DEV` is a genuine block device before it touches `/dev/tty` and the passphrase
exists only in a vault. Three locator alive-checks (32a-32c) guard against the
failure mode that makes line-number tests worthless — a grep matching nothing and
thereby making every "<" comparison trivially true.

#### Then install, from the durable checkout

```bash
sudo env DRY_RUN=0 /opt/jol/delivery/jol-infrastructure-home-migration/scripts/maintenance/install-workstation-scripts.sh
```

`sudo env VAR=…` rather than `sudo VAR=…`: the latter depends on a `setenv`
permission in sudoers and fails without it, and an installation step should not hinge
on a policy setting nobody checked. `DRY_RUN` defaults to `0` in this installer, so
the value is written out loud anyway — the habit that matters is stating the mode
that performs the mutation rather than trusting a default.

Then, at a terminal, to record custody (step 3):

```bash
sudo env DRY_RUN=1 /usr/local/bin/jol-record-custody.sh   # plan; reports the trust chain, writes nothing
sudo env DRY_RUN=0 /usr/local/bin/jol-record-custody.sh   # verifies the keyslot; the passphrase goes to cryptsetup alone
```

Measured from the shipped script, not assumed: `DRY_RUN` **defaults to 1**, and that
mode prints `Nothing was verified and nothing was written. Re-run with DRY_RUN=0.`
So **`DRY_RUN=0` is the value that actually performs verification**, and it requires
uid 0 (measured abort: `needs root for DRY_RUN=0`) plus a usable `/dev/tty` — the
recorder refuses a run with no controlling terminal, which is what stops it being
scripted into fabricating an attestation. The passphrase is typed by the operator
into `cryptsetup` directly; the script never sees, captures, stores, echoes or hashes
it, and no agent must ever be given it.

Sources are the six files in that clone's `scripts/maintenance/`; destinations are the
seven rows above. `install -m "$mode" -o root -g root` creates a new inode, so the
pre-install inodes are released rather than modified in place — a crash mid-loop can
leave some targets new and others old, which is the next section.

#### Can installation leave a partial update? Yes — and it is now tested

Three separate mechanisms, all confirmed by reading the installer and one of them by a
fixture (`test-home-migration-e2e.sh` scenario 18):

1. The target loop `continue`s on a refused source, so earlier targets are already
   installed when a later one is rejected. A dirty working tree therefore yields a
   **partial install plus a non-zero exit**, not an all-or-nothing transaction.
2. `run install … || { FAILED=1; continue; }` behaves the same for an I/O failure
   partway through (full `/usr/local/bin`, denial, signal).
3. The verify pass and the new gate-interface check run **after** the loop, so a run
   can copy everything and still exit 1.

Scenario 18 forces case 1 and observes it: targets ordered before the refused one are
present, targets after it are absent, and the exit is non-zero. Recovery is not a
special operation — it is re-running the same command, which is idempotent by design
(`install` overwrites; nothing is removed), after the source problem is fixed:

```bash
# re-run from a clean, committed checkout; the guard is what refused it, so fix that first
cd /opt/jol/delivery/jol-infrastructure-home-migration
git status --porcelain    # must be empty, or the installer will refuse the dirty file
sudo DRY_RUN=0 scripts/maintenance/install-workstation-scripts.sh
```

#### Rollback

Restore the three that existed, remove only the three recorded as
`ABSENT-PRE-INSTALL`, and never with a wildcard:

```bash
sudo env DRY_RUN=0 \
  /opt/jol/delivery/jol-infrastructure-home-migration/scripts/maintenance/capture-installed-workstation-scripts.sh \
  --rollback /var/backups/jol-workstation/pre-install-<TS>
```

This replaced a hand-written loop that hardcoded `install -m 750 -o root -g root`
for all three files. That number was this host's *current* mode, read off a
directory listing, not a recorded invariant: the tool restores the mode and owner
from the manifest row captured for that specific file, and re-hashes the restored
file against the recorded digest before declaring success. It also removes only the
names the capture measured as `ABSENT-PRE-INSTALL`, and refuses outright if
`_CAPTURE_COMPLETE` is missing — so a half-finished capture cannot be used to
delete a file whose prior state was never recorded.

The judgement about `750` versus `755` still stands and is the operator's, not the
tool's: restoring the recorded `750` reinstates the state where uid 1000 cannot read
the scripts it runs, which is exactly what made those three files unverifiable. If
the intent is to undo a *bad script* rather than to undo *the change*, install the
copy at `755` afterward and say which was meant in the ledger row.
systemctl daemon-reload    # unit files do not reference these, but the PATH cache may
/usr/local/bin/jol-backup-home.sh --report   # the pre-existing trio still functions
```

Mode `750` is restored deliberately on the three pre-existing files, matching the
captured attribute record rather than the manifest's `755`. That is a judgement worth
naming: rolling back to `750` reinstates the state where uid 1000 cannot read the tool
it runs, which is precisely the condition that made those three files' content
UNVERIFIABLE and hid the per-target-mode defect for a day. If the intent of a rollback
is only to undo a *bad script*, restore `755`. If it is to undo the *change*, restore
`750`. Ask which one is meant before running it, and record the answer in the ledger
row.

#### Post-install verification

```bash
sha256sum /usr/local/bin/jol-migrate-home.sh /usr/local/bin/jol-record-custody.sh
#   expect  jol-migrate-home.sh   = 9684e278969316a16bcb8dd937133d76644ae5164ba66e69ca53dff645693644
#           jol-record-custody.sh = ef0160bb63028eb4c47b62739abc2a8e6233c0fde07953214fb4733b1def15f4
#   (full values on purpose: a truncated digest cannot be diffed by eye, and the
#    recorder's own CUSTODY_HELPER_SHA256 must equal the first of these exactly.)
stat -c '%n %a %U:%G' /usr/local/bin/jol-*.sh        # six rows, all 755 root:root
/usr/local/bin/jol-migrate-home.sh --check-attestation /dev/null; echo rc=$?
#   EMPTY, rc=1 — proves the pinned interface is live
CUSTODY=$(grep -oE "^CUSTODY_HELPER_SHA256='[0-9a-f]{64}'" /usr/local/bin/jol-record-custody.sh | cut -d"'" -f2)
sha256sum /usr/local/bin/jol-migrate-home.sh | grep -q "^$CUSTODY " && echo "PIN MATCHES INSTALLED HELPER"
sudo /usr/local/bin/jol-migrate-home.sh --preflight
```

The last line is the read-only root preflight. It does not copy, mount or write.

### 4.4e A production artifact that exists in no commit (found 2026-11-07 by the capture)

The pre-install capture made readable, for the first time, the three installed
scripts that uid 1000 could never open. Two match committed content byte for byte.
The third does not, and that is a finding in its own right:

| installed name | captured sha256 | committed HEAD blob | verdict |
|---|---|---|---|
| `jol-fix-backup-mount.sh` | `8278a0c31bc14ecf…` | `8278a0c31bc14ecf…` | identical — install changes mode only |
| `jol-provision-home-disk.sh` | `b58c737f8ff8032e…` | `b58c737f8ff8032e…` | identical — install changes mode only |
| `jol-backup-home.sh` | `78e63ff8f0f235e8…` (16573 B) | `96039c4df64227ac…` (18231 B) | **DIFFERS — and the installed content is in no commit, in no ref, in no stash** |

The search behind that last claim was validated positively before being trusted
negatively: the same object scan **does** find HEAD's version (one blob of size
18231, digest matching) in both repositories, so "zero blobs of size 16573" is a
result and not a broken probe. Tracked history for `backup-workstation-home.sh`
begins at `cd8fdc5`, stamped 2026-11-05 **17:41** — 72 minutes after the 16:29
install that placed the file. So the host has been running a draft that was never
committed, and the committed version is a later evolution of it.

Three consequences, in order of importance:

1. **The capture is the only reason this is recoverable.** `install` replaces the
   inode; had step 2 run first, the 16573-byte version would have been destroyed
   with no copy anywhere — not on the host, not in git, not in a stash. This is the
   concrete justification for §4.4d's capture step, and it is why the installer now
   prints a destination survey *before* writing (see below).
2. **Review the difference before installing.** The committed file is 1658 bytes
   larger, which most likely means the draft is simply older. But "most likely" is
   not a check: if any host-only fix went into that draft, installing discards the
   behaviour the host has actually depended on since 2026-11-05.
3. **This is a CC8.1 finding, not just a curiosity.** An unversioned production
   artifact ran for two days undetected because the file was unreadable to the
   account doing the reviewing, and the parity check that would have named it runs
   *after* the writes. The guard the installer already had compares the SOURCE
   against HEAD; nothing compared the DESTINATION against HEAD until now.

Tooling change made in response: `install-workstation-scripts.sh` now classifies
every destination **before** it writes — `ABSENT`, `IDENTICAL`, `DIFFERS` (with both
digests), or `UNVERIFIED` when the destination exists but cannot be read — prints a
survey tally, and names the capture tool whenever content would be replaced or
cannot be inspected. The existing parity check still runs afterwards; what changed is
that the operator learns it while the file is still there. `UNVERIFIED` is kept
separate from `ABSENT` deliberately: that collapse is exactly what hid this drift.
Covered by fixtures 1a-1o in the new `tests/test-installer-survey.sh`, including 1g,
which asserts the two tokens are not the same answer. A separate suite rather than a
group inside `test-installer-guard.sh` because that suite's group 5 depends on its
pinned `BIN_DIR` staying empty, and this one's whole purpose is to populate a
`BIN_DIR` with destinations in four different states.

### 4.5 Gate
`df -h /home` shows the new volume; `ls -Z`/`stat` permissions match; the IDE starts; the agent starts;
`git -C /opt/jol/repos/jol-infrastructure status` is clean; SSH keys still authenticate
(`ssh -T git@github.com`).

### 4.6 Rollback
The old partition was never modified — it **is** the rollback.

**Where the failure window actually closes.** Every check that can fail without touching
configuration runs before the atomic rename. Once `fstab installed atomically` has been
printed, the boot configuration is already changed, and three later failures leave it
changed: the two post-install predicates, a failed `systemctl daemon-reload` (reported as
WARN), and anything after the script exits — the reboot, the passphrase, the mount. The
claim that any abort leaves fstab untouched is true only before the rename, and the script
now prints that boundary rather than leaving it to be assumed.

**From the rescue or emergency root shell** — no `sudo`, which may be unusable when `/home`
is the thing that failed, because the shell is already uid 0:

```bash
cp -p /etc/fstab.bak.<TS> /etc/fstab
systemctl daemon-reload
reboot
```

The script prints the exact backup path and timestamp at the end of every run. If even that
will not boot, edit `/etc/fstab` on the console: uncomment the line marked
`# PHASE2-CUTOVER: previous /home retained as rollback` and comment the new one. The old
entry is kept in the file deliberately so the rollback is a visible, greppable edit rather
than a restoration that could silently fail.

**The gap no rollback closes.** Anything written to the new `/home` between the reboot and a
rollback decision exists only there. Restoring the old fstab line returns the machine to the
old partition **as of the copy**, and those writes are lost. Salvage them first:

```bash
mkdir -p /mnt/salvage
cp -a /home/jol/.ssh /home/jol/secrets /home/jol/.config /mnt/salvage/   # then revert
```

The stale copy on the new volume is left in place, never deleted, so reverting destroys
nothing by itself.

---

## 5. Phase 3 — re-derive the compliance surface

A new filesystem is a new audit object. Skipping this is how a machine ends up with a control that looks
configured and measures nothing — the pattern behind gate 10's dead branch and the `/mnt/jol-backup` lie.

| # | action | verification |
|---|---|---|
| 3.1 | **AIDE — NOT APPLICABLE on this workstation.** Verified 2026-11-05: `command -v aide` returns nothing and `/var/lib/aide/` does not exist. The `sudo aide --check` lines in `AGENTS.md` are **fleet-host** controls (`rag-prod-lt01`, `llm-prod-lt01`, `mcp-prod-lt01`), not custodian-workstation controls. This row is kept rather than deleted so the next reader does not go looking for a baseline that was never created — a control listed in a runbook with no producer on the host is the same defect class as gate 0 having no producer. If workstation file-integrity monitoring is wanted, that is a **new decision requiring its own issue**, not a Phase 3 checkbox. | `command -v aide` → empty (documented as absent, not silently skipped) |
| 3.2 | **auditd** — re-apply watches on the secret paths at their new device. Existing rules watch `/opt/jol/rag/.env` and `/etc/jol-mcp/mcp.env`; `/home/jol/secrets` and `/home/jol/.ssh` must be watched too if they are not already. | `sudo auditctl -l \| grep -E 'jol_secrets\|home/jol'` |
| 3.3 | **Backup scope** — add `/home` to the Phase 0 job as a **scheduled** run, not a one-off. A backup taken once during a migration is not a backup policy. | next scheduled snapshot exists and is fresh |
| 3.4 | **Capacity watchdog** — it re-reads `/etc/fstab` and the mount table every run, so gates 1/2/4 adapt automatically. Confirm the new volume appears in its census and that the old `p7` is no longer reported as `/home`. One hardcoded device string does need attention: gate 1's `/home` annotation matches `nvme0n1p7|/home$`, and the first alternative is now stale (the mount field still matches on the second). | `~/.local/bin/jol-workstation-capacity-check.sh` → the new mount is listed |
| 3.5 | **Docs** — update the workstation disk-layout record and `docs/servers/` if it describes this host; the fleet docs call this machine `admin01` while its hostname is `ubuntu`, and that mismatch already caused one near-miss in this thread. | grep the old partition table out of the docs |
| 3.6 | **CHANGELOG** — one CC8.1 row per mutating phase, with the ticket reference raised before close (§0.3). | `check-changelog-table.py` + `check-record-stamps.py` rc=0 |

---

## 6. What this does not fix

Named so nobody mistakes a storage plan for a resolved risk register:

1. **`/mnt/jol-backup` — RESOLVED 2026-11-05T12:33Z, retained as history.** The original defect: `/etc/fstab`
   named `/dev/sdb1`, a node that could never exist (`sdb` is a whole-disk LUKS USB stick with no partition
   table), so the mount silently became an ordinary directory on `/` and four nights of off-device Terraform
   state were lost. `fix-jol-backup-mount.sh` rewrote line 27 to resolve by UUID to `sda1`, added the missing
   `systemctl daemon-reload`, and gate 2 went from 10 mounts + 1 CRITICAL to 11/11 verified. The analysis
   below is kept because the *choice* it records is still live:

   > **`nofail` on this entry is a deliberate decision, and it is the OPPOSITE of the right choice for
   > `/home`.** Line 27 still reads `defaults,nofail,noatime`. That is not an oversight carried over from
   > the original defect. The asymmetry is the point:
   >
   > - **`/home` must fail loudly.** An absent `/home` means no SSH keys, no repos and a desktop that
   >   *looks* fine — so §3.2b and the Phase 2 fstab rewrite both refuse `nofail`, and a failure drops
   >   the boot into emergency mode.
   > - **A backup target must not.** Taking the whole workstation down into emergency mode because a
   >   backup disk is missing is a worse outcome than running without that night's backup.
   >
   > Two compensating layers make `nofail` safe here rather than merely tolerated: the backup service
   > carries `Requires=` on the mount unit, and the capacity watchdog's gate 2 compares each fstab
   > mountpoint's `stat -c %d` against `/` and fires CRITICAL within 15 minutes if the path has degraded
   > into a directory on the root filesystem. **If either layer is ever removed, `nofail` becomes the
   > original defect again.** The two defensible targets discussed at the time were:
   - **`sda1` (the HDD)** — what the existing data says the answer is; simple, always present, same box.
   - **the opened LUKS USB volume** — what the fstab line *says* the answer is; genuinely removable, so
     it is the only option that provides any off-premises protection. Needs a `/dev/mapper/<name>` UUID
     reference, an opener that runs before the timer, and a policy for "stick is absent" that is not
     `nofail`-and-hope.
   Either way the fix must reference a UUID that exists, and the job must keep failing loudly.

1a. **NEW, and it raises the urgency of item 1: `sda1` is no longer mounted at all.** The reboot at
    **2026-11-05 12:58** (required by the ADATA insertion) came back with the backup disk unmounted —
    `lsblk` reports no mountpoint, `/proc/mounts` has no `sda1` line, and `/media/jol/<UUID>` no longer
    exists. The volume was never in `/etc/fstab`; it was riding on **udisks desktop automounting**, which
    is session-scoped and does not survive a reboot into a non-desktop state.

    Consequences, in order:
    - The most recent off-device Terraform state copies are on a disk the OS cannot currently see.
      Nothing is lost, but **nothing is restorable until it is mounted**.
    - `jolarca-state-backup.service` last activated `2026-11-05 12:02:15`, is `inactive`, and will retry at
      `Fri 09:17` — where it will fail the same way, exhaust `StartLimitBurst` again, and halt. The cycle
      is now self-repeating.
    - This is the empirical proof of the warning in §2.1 about option B: **a removable or automounted
      device is not a backup dependency.** It also means my own watchdog, which correctly alerts, is
      reasoning from the wrong premise — `gate 2` only audits devices that are *in fstab*, so a disk that
      was never declared cannot be reported missing. `gate 5` catches it by artifact absence instead,
      which is why the alert fired at all.

    Fix: run `fix-jol-backup-mount.sh`, which puts `sda1` into fstab by UUID at `/mnt/jol-backup` so it
    mounts at boot rather than when a desktop feels like it.
2. **The HDD remains a ~2009 5400 rpm consumer drive** holding the only off-device Terraform state. This
   plan gives `/home` a fast disk; it does not make the backup chain durable. If money is eventually
   spent, that is the device to replace.
3. **`REQUIRE_OFF_HOST` still means "different block device", not "different machine."** Same PSU, same
   UPS, same building. pbs01 remote sync (the off-site leg) has been pending since 2026-08-01.
4. **`/home` growth is not stopped, only housed.** The consumers found on 2026-11-04 were regenerable
   caches — an abandoned JetBrains update extraction (3.6 G), an orphaned Go build cache (4.2 G with no Go
   toolchain installed), Chrome's on-device model (4.0 G). A bigger partition delays the problem; the
   watchdog's trend gate is what actually detects it.

---

## 7. Order of operations

```
1. fix-jol-backup-mount.sh           DONE 2026-11-05T12:33Z — fstab by UUID, gate 2 clean
2. Phase 0  back up /home + restore  DONE 2026-11-05T13:10Z — proof accepted by gate 0
   └ daily recurrence                 DONE — jol-home-backup.timer 03:40, gate 6 monitors it
3. Phase 1  provision-jolhome-disk   DONE 2026-11-05T14:29Z — LUKS2 + ext4 + crypttab + fstab,
                                        boot chain verified
   └ §3.6 sustained-write test       TOOLING DONE 2026-11-05 (jol-write-bench.sh, 36 fixtures,
                                        12 mutants red); EXECUTION still owner action
   └ custody gate (t6)               DONE — record-jolhome-custody.sh + a 12-branch
                                        custody_verdict; Phase 2 refuses without verify=PASS
4. Phase 2  move /home               PENDING — blocked on §4.0 items 1–4; jol-migrate-home.sh
5. Phase 3  re-derive AIDE / auditd / backup scope / watchdog / docs / CHANGELOG
```

One correction to this section's own history: it previously referred to a "§4.1" for the
`tune2fs -m 1` capacity win. **No §4.1 exists** in this document — that content is in
§2.0. A todo citing §4.1 was written from recollection of an edit rather than from the
file's actual headings, which is the same remembered-letter failure this runbook
documents at §3.1 and in the `/mnt/jol-backup` outage.

List items 1–3 (the backup-mount repair, Phase 0 and Phase 1) are complete and independently verified,
including the boot chain (cryptsetup.target → device → fsck → mount, all present in
`/run/systemd/generator/`). **Item 4 — the Phase 2 cutover — is the only remaining storage work, and it
is the only step that can leave the machine unable to log anyone in**, which is why it is scripted,
gated, fixture-tested and rehearsed in DRY_RUN rather than typed at a prompt. Item 5 (Phase 3,
re-deriving the compliance surface) follows it and is not started.

**D-2 does not close until item 4 completes.** Phase 1 produced an *empty* encrypted volume; as
long as `/home` is still `nvme1n1p7` plain ext4, the SSH private key and the Tier-1 secret material
remain unencrypted at rest. A correction to an earlier claim in this runbook's history: provisioning
the container is not the same as protecting the contents.

One consequence of Phase 1 that is already live and must be planned around: `/etc/crypttab` unlocks
`jolhome_crypt` with `none` as the key file, so **every boot now prompts for the passphrase on the
console**. An unattended reboot after a kernel update will sit at that prompt until someone types.
TPM2 enrolment was declined on 2026-11-05 ("maybe later"); §3.2 keeps the opt-in documented, and the
recovery keyslot from §3 step 3 is what makes that decision survivable.
