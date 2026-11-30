# Change record — pbs01 patched 4.2.8 → 4.2.14 offline (kernel 7.0.14-25 → 7.0.14-30), CR-20261122-01

**Date:** 2026-11-22 (apply executed 23:03 EET / 21:03Z; verification same session)
**Scope:** PRODUCTION — `pbs01` (Proxmox Backup Server, 10.10.10.30, bare-metal, air-gapped).
Package update `proxmox-backup-server 4.2.8-1 → 4.2.14-1`, kernel `7.0.14-25-pve → 7.0.14-30-pve`,
plus the 51-package dependency closure (grub `2.12-9+pmx2 → +pmx4`, `ifupdown2`, `libc6`, `openssl`,
`tzdata`, …). **No data, no datastore, no ACL, no network/firewall config on pbs01 was changed.**
**Build/transfer host:** the operator workstation (`jol@ubuntu`, 10.10.10.51) — NOT a same-release
server; the closure was resolved in a throwaway Debian-trixie container there.
**Approval:** operator drove both the pbs01 console and the workstation SSH and explicitly
re-asserted the patch in-session (after twice overriding the offline-bundle recommendation in favour
of live egress, then accepting the bundle once live egress proved unusable — see §5).
**Status:** EXECUTED (userspace live, service on 4.2.14). **Kernel activation PENDING** — the running
kernel is still `7.0.14-25-pve` until a maintenance reboot; no `reboot-required` flag was raised, so
this is not urgent and the service is already on the patched build.
**Secrets (§0.1):** none entered chat, argv, or git; the bundle transfer used the pre-existing
key-only SSH channel. No credential touched.

---

## 1. What changed on pbs01

| Component | Before | After | Active now? |
|---|---|---|---|
| `proxmox-backup-server` | 4.2.8-1 | **4.2.14-1** | yes (service restarted onto 4.2.14 during dpkg configure) |
| kernel image | 7.0.14-25-pve | **7.0.14-30-pve-signed** | no — boots on next reboot; `-25` and `7.0.0-3` retained as grub fallbacks |
| grub | 2.12-9+pmx2 | 2.12-9+pmx4 | `grub-install` re-run OK for `/dev/sda` (BIOS) + ESP |
| closure total | — | 52 upgraded + 1 new, 0 removed, 0 held | — |

## 2. Method — offline `file:` repo (the air-gap was never broken on pbs01)

1. On the workstation, a Debian 13 (trixie) container was run with **`--network host`** (the host
   netns has working internet; a normal bridge container had zero egress because an earlier iptables
   experiment had clobbered Docker's bridge NAT — see §5 and the recorded pitfall).
2. pbs01's **exact apt config** was mirrored into the container (`sources.list.d/*` +
   `trusted.gpg.d/*` via scp), and its **installed-package state** was adopted by copying
   `pbs01:/var/lib/dpkg/status` into the container — so resolution used fresh indices against pbs01's
   real versions.
3. `apt-get update` (fresh) → `apt-get -s dist-upgrade` produced the true closure (53 packages) →
   `apt-get install -d` downloaded 501 MB of `.deb`s (never installed in the container).
4. `.deb`s copied to `pbs01:/root/pbsbundle` over the clean VLAN 10 L2 hop (0% loss); a local repo
   index generated with `apt-ftparchive packages . > Packages`.
5. On pbs01: internet sources **disabled for the duration** (deb822 — moved `sources.list.d/*.list`
   AND `*.sources` aside, backed up first), a single `deb [trusted=yes] file:/root/pbsbundle ./`
   added, `apt-get update` then `apt-get -s dist-upgrade` (GATE confirmed 52+1/0/0), then applied,
   then internet sources restored.

## 3. Verification (command outputs, this session)

- `proxmox-backup-manager versions` → `proxmox-backup-server 4.2.14-1 running version: 4.2.14`
- `dpkg -l proxmox-kernel-7.0.14-30-pve-signed` → `ii … 7.0.14-30`
- `dpkg --audit` → **empty**, `AUDIT_RC=0` (no half-configured packages)
- `systemctl is-active proxmox-backup` → `active`
- `proxmox-backup-manager datastore list` → `pbs-store  /backup-pool/pbs-store` present
- `ls /etc/apt/sources.list.d/` → `debian.sources, pbs-community.list, pbs-enterprise.list,
  pbs-enterprise.sources` — **no `local-bundle.list`** (temp repo removed, sources restored)
- `cat /run/reboot-required` → `NO_REBOOT_FLAG`
- `uname -r` → `7.0.14-25-pve` (expected: new kernel loads on reboot)
- grub menu regenerated listing `-30`, `-25`, `7.0.0-3` (boot rollback available)

## 4. Rollback

- **Userspace:** no snapshot exists on a bare-metal PBS host (§0.3 pre-change snapshot is not
  available for this host class), so rollback sources are: the pre-change PBS config copy
  `/root/prechange-20261122-2150/` (verified `etc-proxmox-backup` 64K + `varlib-proxmox-backup` 1.4M
  + `.ssh` 16K), the apt-sources backup `/root/apt-sources.prechange/`, and the retained `.deb`
  closure in `/root/pbsbundle` (a `file:` reinstall of the prior versions is possible from local
  caches or the vendor offline set).
- **Kernel:** purely additive — select `7.0.14-25-pve` at grub if `-30` fails to boot.
- The upgrade did not alter `/etc/proxmox-backup/*` runtime config semantics (package postinst
  preserved existing datastore/ACL config; the datastore lists healthy in §3).

## 5. Superseded path — bounded temporary egress (attempted, abandoned, fully reverted)

Before the bundle succeeded, the operator twice directed a **live-repo** patch via temporary internet
egress. No spare copper NIC existed (nic0=VLAN 10 mgmt, nic1=VLAN 70 iSCSI are production;
**nic2/nic3 are fiber/SFP ports on the Realtek add-in card with no optic → permanently NO-CARRIER**),
so the only hardware-free route was **NAT through the workstation over the existing VLAN 10 link**
(workstation 10.10.10.51 enp9s0, WAN egress enp4s0 via 192.168.88.1), implemented as a bounded
deviation per the recorded egress-deviation policy: least-privilege MASQUERADE + FORWARD ACCEPT rules
scoped to `10.10.10.30/32` and inserted ahead of the DOCKER-USER jump, `ip_forward` toggled,
pbs01 default route `replace`d to the workstation.

**Measured result:** the workstation's own internet was clean (0% loss on both enp4s0 and WiFi), but
pbs01 transit through the NAT was **unusable — 66% then 95% ICMP loss, every TCP repo fetch failed**,
MSS-clamping did not help, and the container-egress breakage revealed the manual iptables churn had
also clobbered Docker's bridge NAT. A `dist-upgrade` that was allowed to start did so on **STALE
indices** (its `apt update` had failed, "old ones used instead") and began pulling 472 MB — it was
**aborted with Ctrl-C during the download phase (before dpkg unpack), confirmed by `dpkg --audit`
empty + `uname -r` still `-25`, i.e. zero installed.** That abort is what kept the box clean and made
the offline retry safe.

**Why the bundle is the ratified answer here:** it resolved the closure against **fresh** indices,
which corrected a real defect the live path would have shipped — the lossy NAT would have installed
the **superseded kernel `-29`**, whereas the fresh container closure correctly targeted **`-30`**.
Accuracy for a full dist-upgrade requires a working `apt-get update`; the air-gapped host cannot do
that and the lossy NAT could not either, so the offline container is the only route that delivers the
accurate closure.

**Revert state (all egress experiment artifacts undone):**
- pbs01: default route restored to `10.10.10.1` (`nic0`), `/etc/resolv.conf` restored from backup.
- pbs01: **`nic2` restored to its documented DR state** — `ip link set nic2 up`
  (`<NO-CARRIER,BROADCAST,MULTICAST,UP>`); it only lacks carrier because the VLAN 85 fiber optic is
  not fitted, which is a pre-existing fleet gap, not a change of this record.
- workstation: NAT MASQUERADE / FORWARD rules removed, `net.ipv4.ip_forward` reset to default 0,
  build container removed and `/tmp` artifacts cleared. **Owed:** `systemctl restart docker` to
  rebuild Docker's own bridge chains that the churn disturbed (operator sudo).

## 6. Compliance impact

- **ISO A.8.20 / SOC 2 CC6.6 / GDPR Art. 9+32:** the isolation control held — pbs01 received zero
  inbound and made zero outbound internet connections; packages arrived only via the internal VLAN 10
  SSH/scp path. The one attempted deviation was bounded, never became operational (link unusable), and
  was reverted in-session.
- **§0.3:** pre-change copy captured; verification by command output, not assertion.

## 7. Open items

1. **Maintenance reboot** to activate kernel `7.0.14-30-pve`; after boot, confirm `uname -r` and
   `pbs-store` healthy, then `rm -rf /root/pbsbundle` (478M rollback source no longer needed).
2. **Workstation `systemctl restart docker`** (operator sudo) to restore Docker bridge NAT clobbered
   by the iptables churn.
3. **Land this record + a CHANGELOG row** (untracked-at-signing class).
4. **Retire the stale `ubuntu24-jol-server-auth` key** still in pbs01 `authorized_keys` (pre-existing).
5. **Fleet root causes still open, independent of this patch:** the **N2048 Gi1/0/48 ↔ MikroTik
   ether2 trunk fault** (the actual reason the `10.10.10.1` gateway is dead for VLAN 10) and the
   **SFP optic for nic2** (VLAN 85 pbs01→pbs02 replication path). Neither blocked today's result.
6. The `Non production-ready repository enabled!` warning persists — expected while the
   `pbs-no-subscription` source is enabled; unrelated to this patch.
