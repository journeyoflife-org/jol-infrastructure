# pve-prod-hv02 — reinstall pre-flight checklist

**Status**: DRAFT — agent-authored. Not executed. A reinstall is a §0.3 production change:
open a change issue and land a CHANGELOG row when the operator runs it. The host is currently
empty (0 VMs, 0 templates) which is the only reason a reinstall is cheap.

**Why reinstall**: close the `ext4`-on-NVMe deviation from the fleet ZFS convention, give the OS
a **mirrored** boot pool (option (a)), and bake per-tenant VLANs / storage separation into the
build *now*, before 8–14 tenants are placed. See
[`docs/architecture/hv02-tenant-placement-layout.md`](../architecture/hv02-tenant-placement-layout.md)
and the staging risk acceptance.

---

## 1. HARD STOP — preserve before any destructive step

⚠ The reinstall wipes the boot device. These objects cannot be recovered from anywhere else.

| # | Object | Why it is irreplaceable | Action |
|---|--------|-------------------------|--------|
| 1 | `/var/lib/vz/template/iso/noble-server-cloudimg-amd64.img` | **the fleet's ONLY copy** of the base that VMIDs 100–102 were built from (hv01 `hdd-iso` was zero-filled) | copy off-host to the workstation + a second location; record SHA256 **`d1940f7d69d343355e183dff1e08a59852d32e7309baa7a4bad8365b11b005ac`** and re-verify after copy |
| 2 | `/root/zerofill-20261201.log` + the `sda` erase state | evidence for CR-20261201-01/02 (NIST Clear); re-proving needs the log | preserve the log; **do not let the installer target `/dev/sda`** (it is the backup disk, not the OS disk) |
| 3 | `/etc/pve/` (storage.cfg, datacenter.cfg, nodes, `pve-root-ca.*`, `authkey.key`) | cluster root of trust | tar to off-host; note the pre-2026-10-21 backups leaked the CA key (F-3) — store the new archive encrypted, never in a world-readable path |
| 4 | `/etc/network/interfaces` (vmbr0/vmbr1 stanzas) | the anti-squat bridge design (vmbr1 `inet manual`, `bridge-vids 30 40`) | save verbatim; it is the source you re-derive the new `bridge-vids` from |
| 5 | Root SSH key + `/etc/ssh/sshd_config.d/90-jol.conf` | key-only access to a **no-BMC** board (a bad config = physical visit) | confirm the workstation pubkey (`SHA256:Km0l…`) is registered off-host; keep the web/serial console open throughout |
| 6 | `pbs01` TLS pin + `known_hosts` | the only TLS trust path to the backup custodian | record pin **`4B:93:A9:7E:0B:9A:89:EE:1A:9F:64:2C:40:E1:8F:3A:4A:91:92:D4:29:ED:F5:A6:1B:1D:B3:26:E6:4C:54:92`** |

**Verify the destination disks before pressing install.** Confirm which device the installer will
format and that it is the intended OS device (the 2×124 GB mirror), NOT the 1 TB VM disk, NOT
`/dev/sda` (Seagate backup), NOT `/dev/sdb` (Toshiba — disposition pending, untouched).
Enumerate by **serial/by-id**, never `sd*` name (a known re-enumeration hazard on this board).

## 2. Pre-install environment gates (already true; re-confirm — they don't survive by themselves)

- BIOS **AMD-V / SVM enabled** (was disabled; set at console 2026-12-01). Firmware state — re-check after install.
- N2048 **Gi1/0/7** (mgmt, access VLAN 60) and **Gi1/0/8** (guest trunk) administratively up; if the reinstall is a wipe-and-rebuild, keep them up so the installer can reach the network.
- Installer **DNS = 10.60.60.1** (VLAN 60 gateway). `10.10.10.1` is not reachable and the installer rejects an out-of-subnet resolver with "IP address is not valid".
- Hostname FQDN `pve-prod-hv02.jol.lan`, address **10.60.60.21/24**, gw **10.60.60.1**.

## 3. Installer choices (target state)

| Item | Choice | Basis |
|---|---|---|
| Filesystem | **ZFS** | closes the ext4 deviation; checksums + scrub for regulated data |
| ashift | **12** | 4 KiB sectors (fleet convention) |
| RAID level (OS) | **mirror** over the 2×124 GB SSDs | option (a); removes the single-OS-disk SPOF |
| Compression | **lz4**, **dedup OFF** | fleet convention (dedup is RAM-hostile here) |
| ARC cap | set `zfs_arc_max`; ≤ 8 GiB if RAM stays 80 GB, ≤ 4 GiB if RAM drops to 64 GB | ARC competes with guest RAM; see layout §RAM |
| VM pool | separate ZFS pool on the 1 TB NVMe; **do NOT** add the OS mirror or the HDD to the same vdev set | per-tenant datasets live here (layout §3) |
| Repo | pve-no-subscription (enterprise + ceph `.sources` disabled via deb822 `Enabled: no`) | prior pass — the `sed 's/^deb /#deb/'` trick does nothing on deb822 |

## 4. Post-install rehydrate (re-prove every runtime gate; do not trust the pre-reinstall values)

1. `zpool status` / `zfs list` — mirror healthy, datasets created per layout.
2. Rebuild `vmbr0` + `vmbr1`; set `bridge-vids` to the ratified tenant tag set (needs the
   **ADR-004 amendment** first — today only `30,40` are legal on the trunk). `bridge vlan show`
   must list them on `nic0`; the kernel `vid 1 PVID Egress Untagged` is restored at ifup and is
   expected (documented, not a leak).
3. Re-scope **N2048 Gi1/0/8** `switchport trunk allowed vlan …` to exactly the ratified list; no
   port-security. Read back the interface config (a "Configuration Saved!" with an unchanged
   port is the known false-success on this firmware).
4. Re-apply key-only root SSH (`90-jol.conf`), prove positive (key → ok) **and** negative
   (`PubkeyAuthentication=no` → denied) before relying on it — no BMC to recover a lockout.
5. Re-add `pbs01` storage by **IP** (`pbs01.jol.lan` still does not resolve) + the TLS pin, then
   per-tenant namespaces + separate keys + custodian (**#178 Phases 2–5**).
6. Rebuild the template (**#175**: fetch `20261017`, publisher-verify, build VMID 9000); re-verify
   the `/dev/kvm` + `svm` + `bridge vlan` attestations (firmware/runtime state, not config).
7. Reinstall the node watchdog (`hv02-health-check.sh`) + register it in `fleet-health-pull.sh`
   and prove **outward** alert delivery (its completion marker was corrected to
   `HEALTH CHECK COMPLETE` so the pull accepts it).
8. Clean `apt update` (zero `Err:`/`Ign:`) to certify the repo state.

## 5. Close the change

- File the §0.3 change record (reinstall + hardware-layout change) BEFORE execution; CHANGELOG
  row only when the operator has run it and read back the postconditions.
- Update `docs/servers/pve-prod-hv02.md`: Filesystem row (ext4 → ZFS = deviation **closed**), the
  PVE 9.3.1-vs-9.2 baseline note, the new `bridge-vids`, and the storage table (mirror OS).
- Re-run repo gates on the touched records: `check-changelog-table.py`, `check-record-stamps.py`,
  `scripts/audit/doc-table-census-20261112.py <abs paths>`.

## Rollback

There is **no in-place rollback of a reinstall** — that is the point of §1. Recovery = re-apply the
preserved config archive from off-host, or defer and keep using the current ext4 install. If any
step is uncertain, **stop**: an empty-but-running node is safe; a half-rehydrated node on a board
with no out-of-band console is not.
