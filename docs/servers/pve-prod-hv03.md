# pve-prod-hv03

> **Status: HARDENING QUEUE CLOSED (2026-12-05).** Reachable, identity-correct,
> switch gate CLOSED, key-only SSH proven, patched to kernel `7.0.14-32-pve`,
> AMD-V ENABLED (FAIL→PASS flip at boot 2026-12-05T21:02Z — re-read after every
> reboot). Next gates: C storage (escrow-first) and D backup.
> Nothing on this page marked ✅ may be inherited across a reboot —
> runtime attestations expire (§0.4). Items marked ⚠ OWED have commands and gates listed in
> `## Outstanding / Next Steps`.

| Field              | Value                                      |
|--------------------|--------------------------------------------|
| **Hostname**       | pve-prod-hv03                              |
| **FQDN**           | pve-prod-hv03.jol.lan                      |
| **Role**           | hypervisor                                 |
| **Environment**    | prod                                       |
| **VLAN (mgmt)**    | 60 (Proxmox management)                    |
| **Static IP**      | 10.60.60.22                                |
| **OS**             | Proxmox VE 9.3.1 (Debian 13 Trixie) — ⚠ deviation from fleet baseline 9.2 (same drift as hv02; mixed point releases must never later share a cluster) |
| **Kernel (running)** | 7.0.14-32-pve (`pveversion` running-kernel, verified post-reboot 2026-12-05T21:02Z) |
| **Owner**          | jol-admin                                  |
| **Purpose**        | **JolArca Marketplace dedicated hypervisor** (single data controller — `github.com/jolarca-dev`, tree `/opt/jolarca`). Guests on VLAN 50 (10.50.50.0/24). Part of the Start-up Lithuania initiative |
| **Cluster**        | **Standalone — MUST NEVER join a cluster with pve-prod-hv02** (different data controllers; AGENTS.md §0.2 / ISO 27001 A.8.13) |
| **SSH Policy**     | ✅ **key-only — VERIFIED 2026-12-05T20:50Z** (`sshd -T`: prohibit-password/without-password + `passwordauthentication no`; BatchMode login proven; workstation key `SHA256:Km0lvT4n…` extended from hv02, recorded on #182). Web UI (PAM/8006) unaffected — break-glass. See §Secrets / SSH policy |
| **Backup Enabled** | ⚠ **NO** — no PBS datastore, no vzdump job, no VMs yet. Plan in §Backup |
| **Monitoring**     | ⚠ **NO** — node_exporter/chrony/smartd/rasdaemon queue not run; mail-based alerting is void fleet-wide (dead transport), detection must be pull-based |
| **Filesystem**     | ZFS RAID1 `rpool` on two 124 GB SSDs (`/dev/sdb`+`/dev/sdc`, installer summary ✅). M.2 VM pool and HDD cold tier NOT yet created |

## Role Description

Proxmox VE hypervisor commissioned 2026-12-03..05 on the **repurposed former
`pve-prod-hv01` chassis** (GIGABYTE GA-AX370-GAMING 5 — same board, CPU, RAM and
NIC MACs; all hv01 disks were removed first, see
`docs/servers/pve-prod-hv01.md` decommission banner). The node hosts **one data
controller only**: JolArca Marketplace. Placing marketplace tenants on a
single-controller host keeps the church tree (hv02) and the commercial tree
(hv03) out of any shared `/etc/pve`, PBS custodian or SOPS/age keyring.

> ⚠ **Placement deviation**: the ratified three-tenant placement put JolArca on
> the Dell R640 `prox01` (iDRAC, ECC, PLP storage). hv03 is consumer hardware.
> This deviation requires a **signed, dated, time-bounded risk acceptance** with
> enterprise-hardware arrival as the named revert trigger — see §Risk Acceptance.
> Marketplace work artifacts route to `jolarca-*` repos (org `jolarca-dev`); PCI
> memo traffic belongs to `jolarca-compliance`, not this repo.

## Hardware

| Component    | Specification                                            |
|--------------|----------------------------------------------------------|
| Motherboard  | GIGABYTE GA-AX370-GAMING 5                              |
| CPU          | AMD Ryzen 7 3700X (8C/16T, 4.4 GHz)                     |
| RAM          | Corsair Vengeance LPX 64 GB DDR4-2400 non-ECC — ⚠ **UNVERIFIED**: inherited from the hv01 record; `dmidecode -t memory` is owed (hv02 lesson: DIMM inventories rot) |
| Storage (OS) | 2 × 124 GB SSD, ZFS RAID1 (mirror) `rpool` = `/dev/sdb`+`/dev/sdc`, boot on both members (installer summary ✅ 2026-12-04) |
| Storage (VM) | 1 TB M.2 NVMe — ⚠ pool NOT yet created; encrypted `vmdata` pool OWED, **escrow-before-dataset** (§Storage) |
| Storage (cold) | 600 GB HDD — ⚠ NOT yet prepared; outside ZFS, `nofail` mount, never `backup` content (§Storage) |
| NIC (mgmt)   | `nic1` Intel I211 (`igb`), MAC **1C:1B:0D:9F:4E:A8** — installer-selected Management Interface; `vmbr0` adopts this MAC (✅ proven) |
| NIC (guest)  | `nic0` Killer E2500 (`alx`), MAC **1C:1B:0D:9F:4E:A6** — `alx 0000:06:00.0 nic0: NIC Up: 1 Gbps Full` (ifreload log ✅ 2026-12-04) |
| IPMI/BMC     | None — physical console / web Console only; a bad firewall or sshd change costs a site visit |
| GPU          | None (CPU-only)                                         |

> NIC naming: this host uses the installer's **simple** names (`nic0`/`nic1`).
> Never mix with predictable firmware names in `/etc/network/interfaces`;
> membership is proven by MAC comparison (`ip -br link`), not by documentation.

## Network

- **vmbr0**: `10.60.60.22/24`, gateway `10.60.60.1`, `bridge-ports nic1`,
  `bridge-stp off`, `bridge-fd 0`, `dns-nameservers 10.60.60.1`, `dns-search jol.lan`.
  ✅ VERIFIED 2026-12-05: reachable, `hostname -f` → `pve-prod-hv03.jol.lan`,
  Web UI login succeeded, SSH login succeeded.
  ✅ VERIFIED 2026-12-05: `resolv.conf` = `nameserver 10.60.60.1` + `search jol.lan`,
  regenerated from the corrected `dns-nameservers` line by `ifreload -a`.
- **vmbr1**: `inet manual`, `bridge-ports nic0`, `bridge-vlan-aware yes`,
  `bridge-vids 50`, **no host IP** (anti-squat rule). ✅ VERIFIED 2026-12-04:
  UP, no IPv4. Guests attach as `net0 …,bridge=vmbr1,tag=50`, gateway/resolver
  `10.50.50.1` (MikroTik VLAN 50 SVI), routed, no NAT.
- **/etc/hosts**: `10.60.60.22 pve-prod-hv03.jol.lan pve-prod-hv03` ✅ (installer
  fallback row replaced 2026-12-04).
- **Identity history (why this page exists twice over):** the 2026-12-03 first
  install left a pmxcfs node-dir mismatch (`pve` vs hostname) that broke
  Web UI + banner; the 2026-12-04 **reinstall** fixed node identity at source
  (`/etc/pve/nodes/pve-prod-hv03` ✅), after which only `hostnamectl` + the
  hosts row were needed. No cluster-directory surgery was required.
- **Gateway-ARP incident, CLOSED 2026-12-05 (root cause: physical mispatch).**
  After the reinstall, `10.60.60.1` ARP was unanswered (locally-generated
  `Destination Host Unreachable`, neighbour `FAILED`) while host config, carrier
  and the shared fleet path were all proven healthy (workstation → 10.60.60.1
  ttl=64 ✅, → hv02 10.60.60.21 ttl=63 ✅). N2048 read-backs showed Gi1/0/5+6
  **Down** while both NICs showed LOWER_UP → cables physically landed in
  **Gi1/0/3 / Gi1/0/4**. Operator re-seated to the assigned ports; evidence:
  `ping 10.60.60.22` from workstation **20/20, rtt 0.690–1.209 ms, mdev 0.101**
  (2026-12-05). Lesson recorded: cabling claims are runtime state — re-measure
  after any physical work, never inherit.
- MikroTik static record `pve-prod-hv03.jol.lan → 10.60.60.22` — ⚠ **UNVERIFIED**
  this session; gate: `dig +short pve-prod-hv03.jol.lan @10.60.60.1`.

## Switch scoping — Gi1/0/5 / Gi1/0/6 (Dell N2048, serial console 2026-12-05)

- **Gi1/0/5** — `nic1` management: access VLAN 60 (unchanged from hv01 era; the
  sticky port-security MAC still matches this chassis). Description rename to
  `PVE-PROD-HV03-MGMT` — ⚠ not yet confirmed by read-back.
- **Gi1/0/6** — `nic0` guest trunk. Applied and verified in running-config
  (read-back 2026-12-05, prompt-gated session):
  ```
  description "TRUNK-PVE-PROD-HV03-GUESTS"
  spanning-tree portfast
  switchport mode trunk
  switchport access vlan 40
  switchport trunk allowed vlan 50
  ```
  `show interfaces status` VLAN column: `(1),50` ✅ (`(1)` = platform native,
  harmless; no guest attaches untagged). The residual `switchport access vlan 40`
  line is **inert in trunk mode** and deliberately left (hv02 precedent).
- **Port-security removal** required TWO steps on this firmware:
  `no switchport port-security` strips the feature but **leaves the
  `maximum 1` / `violation shutdown` sub-stanzas** in the config; they must be
  negated individually (`no switchport port-security maximum`,
  `no switchport port-security violation`). Verified gone in the final
  running-config read-back. This matters: a saved `violation shutdown` policy on
  a trunk err-disables the port on the first guest MAC.
- ✅ **SAVE STATE: CLOSED 2026-12-05T20:12Z.** After the two tainted saves above,
  the residue was removed per-sub-stanza, the clean stanza was verified PRE-save,
  `copy running-config startup-config` ran, and the **post-save re-read shows
  trunk + `allowed vlan 50` + zero port-security lines** (evidence comment on
  issue #182). Startup-config now survives a power-cycle in the correct state.
  Remaining guest-attach half: host-side `bridge vlan show` lists `nic0: 50` (B1).
- **Gi1/0/3 / Gi1/0/4** (the mispatch landing spots): `shutdown` applied, saved,
  and verified `Disable` in `show interfaces status` 2026-12-05 — a future mispatch
  now shows dark LEDs instead of a silent wrong-VLAN path.

## Storage

| Device | Role | State |
|--------|------|-------|
| 2 × 124 GB SSD (`sdb`=KINGSTON SA400S37120G + `sdc`=Patriot Burst — ⚠ mixed-vendor mirror, models measured 2026-12-05) | `rpool` ZFS RAID1 mirror, OS + pmxcfs | ✅ created by installer; ashift=12 + ARC 8 GiB gates CLOSED 2026-12-05T21:02Z (§Outstanding 5) |
| 1 TB M.2 NVMe (`ADATA LEGEND 860`, s/n `2P3129AECNL9`, by-id `nvme-ADATA_LEGEND_860_2P3129AECNL9`) | `vmdata` — all JolArca guest disks | ⚠ pool NOT created. **Provenance gate CLOSED 2026-12-05T21:33Z** (#184): stale GPT + one NTFS "New Volume" 931.5 GiB, ro-mount proof = 24K used, empty `$RECYCLE.BIN`, no `zfs_member` signature → NOT an hv01 key-material disk, no personal data → guarded wipe before create is proportionate (NIST 800-88 Clear). **Escrow-first rule stands:** passphrase escrow receipt first, only THEN `zpool create vmdata … ashift=12 encryption=on keyformat=passphrase`. ✅ **Gates DECIDED 2026-12-05T22:0xZ (operator "run it all" on recommendation, recorded on #184):** `keylocation=prompt` (passphrase typed at EVERY boot — no BMC on this board; revert trigger: BMC acquisition) and receipt lands on the **offline LUKS USB** named in the JolArca register until the live Vaultwarden location is re-proven (vault entry + `key-custody.md` row then owed). Execution script staged: `.staging/hv03-vmdata-escrow-create.sh`. Dataset `vmdata/vm` content `images,rootdir` |
| 600 GB HDD (`sda`=TOSHIBA MK6475GSX, s/n `32C5SLKLS`, carries stale NTFS partition — same provenance discipline as the NVMe before any use) | cold tier (`/mnt/hv03-cold`, xfs, fstab `nofail` + timeouts) | ⚠ NOT prepared. Never `backup` content; never the retention surface; mount-gated (`is_mountpoint yes` + `chattr +i` pattern from issue #173) if ever used for vzdump secondary |

## Secrets / SSH policy

- ✅ **CURRENT STATE: key-only, VERIFIED 2026-12-05T20:50Z.** Enforcement
  (`sshd -T`: `permitrootlogin without-password`, `passwordauthentication no`),
  install (`authorized_keys` 600, `/root` 700, exactly 1 key line) and proof
  (`ssh -o BatchMode=yes … 'hostname -f'` → FQDN, rc=0) are all on #182.
  Process note: the append-prove-enforce order was violated (enforce ran first,
  `ssh-copy-id` then could not authenticate; first manual install pasted the
  runbook placeholder literally) — recovered via the Web-UI Shell, which is
  unaffected by sshd policy because 8006 authenticates via PAM.
- Required order (append → prove → only then enforce):
  `ssh-copy-id` workstation key → prove `ssh -o BatchMode=yes root@10.60.60.22 'hostname -f'`
  → `PermitRootLogin prohibit-password` (drop-in `/etc/ssh/sshd_config.d/90-jol.conf`,
  hv02 pattern) → re-prove from a NEW terminal with console as break-glass.
  New/first production credential on this host → **record in the change issue**.
- Never generate the keypair on hv03 (private half on the target can never
  authenticate to it — known pitfall).
- No credentials in argv or chat; ZFS pool passphrase and PBS tokens via `read -rs`
  or the PVE form only.

## Firewall

- **pve-firewall: NOT enabled — deferred by fleet decision (2026-11-30, same as
  hv02/hv01).** Operator sessions arrive NAT'd as `192.168.88.x`; a host
  allow-list to that subnet adds near-zero over existing controls, and a bad
  rule on a board with no BMC means a physical visit. Compensating controls:
  VLAN 60 segmentation, MikroTik inter-VLAN firewall, and (once done) key-only SSH.
- ⚠ Until key-only SSH lands, the compensating-control chain has a hole at the
  endpoint (password auth). Same reason the dist-upgrade + reboot should not lag.
- Preferred long-term admin path: SSH tunnel to localhost:8006.

## Backup (pbs01) — plan, nothing executed

- Namespace **`jolarca-hv03`** on pbs01, tenant user scoped to that namespace,
  with its **own client-side encryption key** (never the church-fleet key),
  escrowed to the JolArca custodian; fingerprint pinned.
- Register PBS storage on hv03 referencing pbs01 **by IP `10.10.10.30`** — no
  `.jol.lan` record for pbs01 exists on the MikroTik (fleet-wide DNS gap).
- Nightly vzdump job, `prune-backups keep-daily=7,keep-weekly=4,keep-monthly=6`,
  `repeat-missed 1`. Beware: `pbs-store-prune` has **no namespace scope** —
  namespace growth is a manual-capacity watch item.
- Restore drill protocol before declaring any guest protected: scratch VMID,
  **delete `net0` before boot**, negative-encryption gate (move the `.enc` file
  aside, prove the restore is refused).
- ⚠ 3-2-1: pbs01-only means one appliance/site is a shared recovery-failure
  domain across BOTH controllers; off-site leg remains a fleet-level open item.

## Virtual Machines

**None.** Proposed allocation, **pending fleet ratification** (VMIDs must be
unique fleet-wide; `pvesh get /cluster/nextid` on a standalone node sees only
its own table — it returns 100 here, colliding with the retired hv01 guests whose
PBS groups `vm/100–102` persist):

| Range | Purpose | Notes |
|-------|---------|-------|
| 100–102 | retired hv01 guests | **do not reuse** — PBS group paths `ns/jol-hv01/vm/<id>` carry them |
| 199 | fleet-wide restore-drill scratch | convention; destroyed after every drill |
| 200–205 | prox01 pilot block | 205 in use — not usable here |
| 300–313, 399, 9000 | hv02 block (issue #174) | not usable here |
| **210–219 (proposed)** | hv03 JolArca workloads | fresh ratification required, with `qm list` census from prox01 + hv02 + hv03 pasted into the ratifying issue before first use |
| **9001 (proposed)** | hv03 template | deliberately outside the workload range |
| **499 (proposed)** | hv03 restore-drill scratch | keeps drill artefacts separable per node (399 precedent) |

Template rule (hv02 lesson, issue #179 HOLD-2): the stock Ubuntu 24.04 cloud
image **ships no qemu-guest-agent**; on this host the agent must be baked into
the template, or boot proofs go offline/read-only (`losetup -fP` + `debugfs`,
never `qm guest exec` as a gate). Publisher-verified image provenance
(SHA256 vs `cloud-images.ubuntu.com/releases/…/SHA256SUMS`, serial pinned) is a
precondition of the build, not of the download.

## Time / DNS

- Timezone `Europe/Vilnius`, keymap `en-us`, country Lithuania (installer ✅).
- ✅ Time re-verified **post-reboot 2026-12-05T21:1xZ**: `System clock
  synchronized: yes`, NTP service active, Europe/Vilnius.
- Resolver = MikroTik `10.60.60.1`; live `resolv.conf` verified 2026-12-05.

## APT / Repositories — ⚠ NOT YET DONE

Nothing survives the reinstall: enterprise deb822 sources still enabled (401s),
pve-no-subscription not added, dist-upgrade not run. deb822 trap (pitfall
record): the `sed 's/^deb /#deb /'` and `s/^Enabled: yes/…/` tricks match
nothing — delete any `Enabled:` line and append `Enabled: no`; locate every
enterprise file by grepping the mirror hostname (the Ceph source hides). Gate:
`apt update` with **zero Err:/Ign: lines** before any upgrade is trusted.

## Risk Acceptance

| Risk | Status / Mitigation |
|------|---------------------|
| **JolArca (PCI-scope marketplace) on consumer hardware instead of R640 prox01** | ⚠ **Deviation from ratified placement — signed, dated, time-bounded risk acceptance OWED** (named revert trigger: enterprise-hardware host arrival). Until signed, place no PCI-scope workload. |
| **PVE 9.3.1 vs fleet baseline 9.2** | ⚠ Deliberate drift (as hv02). Never cluster across the point-release gap. |
| **Non-ECC RAM, no BMC/IPMI, no UPS attestation** | Consumer platform; backups + PBS checksums are the data-integrity compensating control; recovery = physical visit. |
| **Single 1 GbE guest NIC + shared Gi1/0/48 uplink** | All guests share one 1 GbE path and the fleet's single router uplink — shared failure domain. |
| **Root password SSH live until key-only lands** | ✅ CLOSED 2026-12-05T20:50Z — key-only enforced and proven (#182 comment) |
| **`vmdata` key custody: created `keylocation=prompt`, converted to root-only 0400 keyfile `/etc/vboxbackup/.vmdata_key`** | AMENDED 2026-12-06: unattended boot by design; at-rest threat model = whole-chassis/disk removal (keyfile lives on the rpool mirror, not on the vmdata disk); script gate = `zfs unload-key && zfs load-key` round-trip proves unlock before any guest lands. Escrowed LUKS-USB passphrase is the offline/import recovery path. Revert trigger: BMC acquisition → decide prompt-vs-keyfile again on evidence |
| ~~**Encrypted `vmdata` with `keylocation=prompt`: passphrase at EVERY boot, no BMC = physical visit**~~ | ADOPTED 2026-12-05T22:0xZ by operator decision (strongest at-rest for PCI-scope disk; pool is empty-of-guests until PBS drills pass, so an unrebootable host loses nothing pending a visit). Revert trigger: BMC/IPMI acquisition → convert via `zpool change-key` plan on a new issue |
| **hv01 removed disks (same chassis) hold key material** | Tracked on `docs/servers/pve-prod-hv01.md` decommission gates — F-3 rotation became MANDATORY when that media left the chassis. |
| **Mail alerting void fleet-wide** | Detection is pull-based only; no control may rely on `mailnotification`. |

## Outstanding / Next Steps (change-control queue)

1. ~~**Switch**: save the clean Gi1/0/6 stanza + post-save re-read; Gi1/0/5 description
   rename read-back; `shutdown` Gi1/0/3+4~~ — ✅ **DONE 2026-12-05T20:12Z** (post-save
   read-backs verified, evidence comment on #182). Remaining: host `bridge vlan show`
   → `nic0: 50`.
2. ~~**Resolver**: fix `dns-nameservers`, `ifreload -a`, read back `resolv.conf`~~ —
   ✅ **DONE 2026-12-05** (`nameserver 10.60.60.1` + `search jol.lan` live).
3. ~~**Key-only SSH** (§Secrets order) + credential recorded~~ — ✅ **DONE
   2026-12-05T20:50Z**, credential + process note on #182.
4. ~~**APT**: deb822 enterprise disable ×2 files, pve-no-subscription, zero-Err
   `apt update`, `apt dist-upgrade -y`~~ — ✅ **DONE 2026-12-05** (zero-Err update
   verified by absence of enterprise hosts from the fetch list; `Upgrading: 0`
   re-run confirms full patch; kernel `-32` booted).
5. ~~**ZFS**: `zpool get ashift rpool`; ARC cap 8 GiB; reboot; re-attest~~ —
   ✅ **DONE 2026-12-05T21:02Z**: `ashift=12`, `zfs_arc_max=8589934592` live,
   AMD-V **FAIL→PASS** (`/dev/kvm` present, no `SVM disabled` dmesg line —
   firmware state, MUST be re-read after every reboot), services 4× active.
6. **Storage**: escrow-first `vmdata` encrypted pool — provenance probe ✅ 2026-12-05 (#184); gates DECIDED 2026-12-05/06 (`keylocation=prompt`; receipt = offline LUKS USB pending vault re-proof); execution script staged, **awaits operator console run** (passphrase must never transit agent/SSH non-tty). HDD cold tier (`sda`=TOSHIBA MK6475GSX 596.2G, carries stale NTFS — same probe discipline applies).
7. **PBS**: namespace `jolarca-hv03`, scoped token, own key, pinned fingerprint,
   nightly job. ⚠ Ordering corrected 2026-12-05: the restore drill incl.
   negative-encryption gate CANNOT precede the first real guest — it is sequenced
   after items 8–9 (VMID ratification + template + first vzdump-able VM), scratch
   VMID 499.
8. **VMID ratification** issue (210–219 / 9001 / 499) with `qm list` census.
9. **Template build**: publisher-verified Ubuntu 24.04, agent baked, first tagged
   VLAN-50 guest completes the trunk datapath proof (the one direction still
   unproven on this platform class).
10. **MikroTik**: ~~verify/add the `pve-prod-hv03.jol.lan` A record~~ ✅ **DONE
    2026-12-05T21:40Z** — `/ip dns static` holds `pve-prod-hv03.jol.lan`→10.60.60.22
    (and the hv02 record re-proven present); `dig +short … @10.60.60.1` from hv03 →
    10.60.60.22 rc=0. Note: `/ip dns static print where name~"jol.lan"` returned
    EMPTY while the records exist — the filtered print is an invalid absence probe
    on RouterOS, use the unfiltered table. Remaining: VLAN 50 firewall
    posture for the marketplace segment (no route into VLAN 40 church services
    without an ADR).
11. **hv01 decommission**: disk disposition + F-3 rotation; `jol-hv01` namespace
    retention decision; retire 10.60.60.20 from inventory/allow-lists.

## Audit Checklist — verify before declaring this host operational

```text
□ FQDN:                hostname -f                          # pve-prod-hv03.jol.lan  ✅ 2026-12-04
□ Node dir:            ls /etc/pve/nodes                    # pve-prod-hv03  ✅ (reinstall fixed identity at source)
□ Mgmt bridge:         ip -br addr                          # vmbr0 10.60.60.22/24  ✅
□ Anti-squat:          ip -br addr | grep -vE 'lo|vmbr0' | grep -i inet   # must be EMPTY  ✅ 2026-12-04
□ Gateway:             ip neigh flush dev vmbr0 ; ping -c3 10.60.60.1     # ✅ 2026-12-05 (20/20 from workstation too)
□ Resolver:            cat /etc/resolv.conf                 # nameserver 10.60.60.1  ✅ 2026-12-05 (+ search jol.lan)
□ DNS record:          dig +short pve-prod-hv03.jol.lan @10.60.60.1       # 10.60.60.22  ✅ 2026-12-05T21:40Z (from hv03, rc=0)
□ Services:            systemctl is-active pve-cluster pvedaemon pveproxy ssh   # ✅ 4× active (typed, 2026-12-05)
□ Trunk gate:          show running-config int gi1/0/6     # mode trunk + allowed vlan 50 + ZERO port-security lines  ✅ saved + post-save verified 2026-12-05T20:12Z (#182)
□ Host VLAN table:     bridge vlan show                     # nic0: 50  ✅ 2026-12-05 (1 PVID row = cosmetic kernel default)
□ AMD-V:               ls -l /dev/kvm; dmesg | grep -i svm   # ✅ FAIL→PASS flipped 2026-12-05T21:02Z boot: /dev/kvm crw-rw---- root kvm 10,232, no SVM-disabled dmesg line (BIOS: Tweaker→Advanced CPU Settings→SVM Mode). ⚠ MUST be re-read after EVERY reboot — firmware state, not config
□ apt clean:           apt update                           # zero Err:/Ign:  ✅ 2026-12-05 (enterprise hosts absent from fetch list)
□ Kernel:              uname -r                             # 7.0.14-32-pve  ✅ post-reboot 2026-12-05T21:02Z
□ ARC cap:             cat /sys/module/zfs/parameters/zfs_arc_max   # ✅ 8589934592 live post-reboot
□ SSH key-only:        ssh -o BatchMode=yes root@10.60.60.22 'hostname -f'  # ✅ 2026-12-05T20:50Z — password refused, key proven (#182)
□ PBS storage:         pvesm status                         # jolarca-hv03 datastore active  ⚠ OWED
□ Backup job:          pvesh get /cluster/backup            # ⚠ OWED — none
□ Restore drill:       scratch VMID + delete-net0 + negative-encryption gate  ⚠ OWED
□ pve-firewall:        find /etc/pve/firewall -maxdepth 1 -type f | wc -l   # 0 = not enabled — DEFERRED by decision (see §Firewall)
□ Time:                timedatectl                          # ✅ post-reboot: synchronized, NTP active, Europe/Vilnius
□ AIDE:                aide --config=/etc/aide/aide.conf --check          # ✅ FINAL 2026-12-06T16:11EET — wrapper unit "AIDE returned with a zero exit code. No changes detected!" against the aged repaired baseline. Final 90_local_exclude design: prune negatives WITHOUT leading caret (`-/run$ d`, `-/tmp$ d`, `-/var/lib/lxcfs$ d`) + broad `/etc/pve PveRun` FIRST, then specific `/etc/pve PveFS`-style content rules (aide is FIRST-match-wins here — order carries meaning) + PveRun lines for lrm_status/wal/shm/pve-manager/rrdcached/smartmontools + GrowLog for append-only logs + `/dev/shm$ PveRun`. Traps (all hit live): `^` directly after `!`/`-` → rc=17 parse fail; bare `!<regex>` without a type token → rc=17; `lrm_status$` without leading slash → "unknown config option"; gzip_dbout=yes → counts need zcat not strings; wrapper exits "successfully" around failures — only /var/log/aide/aide.log is truth
```

## Change History

| Date | Change | Evidence |
|------|--------|----------|
| 2026-12-03 | First install of PVE 9.3.1 on the repurposed hv01 chassis: ZFS RAID1 on two 124 GB SSDs (sdb+sdc), Management Interface nic1. Installer left three residuals: fallback addressing 192.168.100.2 (screen rejected — DNS/FQDN validation), hostname entered without domain, node name `pve` mismatching the intended FQDN → pmxcfs node-dir breakage, Web UI login dead, stale console banner | operator console photos 2026-12-03/04 |
| 2026-12-04 | **Reinstall** (zero data at risk) with correct installer values: hostname `pve-prod-hv03`, FQDN `pve-prod-hv03.jol.lan`, nic1 management. Node identity fixed at source — no directory surgery needed. Post-install conversion: interfaces rewritten to vmbr0 10.60.60.22/24 + vmbr1 vlan-aware bridge-vids 50 (one caught typo: `dns-serch` → `dns-search`), hosts row replaced, `hostnamectl set-hostname pve-prod-hv03.jol.lan`, `ifreload -a`. Read-backs: FQDN ✅, node dir ✅, vmbr1 no-IPv4 ✅; gateway ARP FAILED ⚠ | operator console photos; `/root/interfaces.bak.<ts>` on host |
| 2026-12-04 | Gateway-ARP fault isolated to layer 1 by elimination: host config/carrier proven good, shared fleet path proven healthy (workstation→gw ttl=64, →hv02 ttl=63), N2048 read-backs showed Gi1/0/5+6 Down while both NICs LOWER_UP | `show interfaces status` + `ip -br link` pair, 2026-12-04/05 |
| 2026-12-05 | **Root cause closed — operator mispatch**: hv03 cables had been landed in Gi1/0/3/Gi1/0/4; re-seated to Gi1/0/5 (nic1) / Gi1/0/6 (nic0). Reachability evidence: workstation `ping -c20 10.60.60.22` → 20/20, rtt 0.690–1.209 ms, mdev 0.101. First Web UI login + first SSH login performed. Operator statement recorded verbatim in the change issue | ping transcript 2026-12-05; change issue (pending creation) |
| 2026-12-05 | Gi1/0/6 trunk gate applied over serial: description, mode trunk, `switchport trunk allowed vlan 50` (bare-list form — no `only` keyword on this firmware), port-security stripped via parent + per-sub-stanza negations (the parent alone leaves `maximum`/`violation` residue — saved twice in that state before the gate caught it; saves of an unverified config are recorded as process defects, not successes). Final clean running-config read-back ✅ | serial session transcript 2026-12-05 |
| 2026-12-05T21:02Z | **B5–B8 CLOSED — reboot onto kernel `7.0.14-32-pve` with AMD-V FAIL→PASS** (BIOS SVM Mode enabled at the physical console; `/dev/kvm` present `crw-rw---- root kvm 10,232`; `dmesg | grep -i svm` empty; `zfs_arc_max = 8589934592` live; services 4× active; zero-Err `apt update` + `Upgrading: 0` re-run certify the repo switch). Attestation comment on #182. Firmware-virt gate marked re-read-after-every-reboot | attestation block 2026-12-05T21:0xZ; #182 comment |
| 2026-12-05T20:50Z | **B3 key-only root SSH CLOSED** — enforcement was applied BEFORE the key install (order violation); `ssh-copy-id` then could not authenticate and the first manual install pasted the runbook placeholder literally, briefly locking root SSH — recovered through the Web-UI Shell (PAM/8006 independent of sshd). Final state: `sshd -T` = `permitrootlogin without-password` + `passwordauthentication no`; `authorized_keys` 600, `/root` 700, exactly 1 key line (workstation key `SHA256:Km0lvT4n…` extended from hv02, no new keypair); BatchMode login prints FQDN rc=0. Credential + process defects recorded on #182 | Web Shell + workstation transcript 2026-12-05T20:4x–20:50Z; #182 comment |
| 2026-12-05T20:12Z | **Switch gate CLOSED**: clean stanza saved AFTER pre-save verification; post-save re-read of Gi1/0/6 shows trunk + `allowed vlan 50` + zero port-security lines; Gi1/0/5 `description PVE-PROD-HV03-MGMT` verified; Gi1/0/3+4 `shutdown` verified (status Link State `Disable`). Evidence comment on issue #182. Incidental fleet observation from the same status table: **Gi1/0/8 (hv02 guest trunk) reads Down** while Gi1/0/7 Up — hv02 nic0 link to be checked on that node's record, not hv03 scope | serial transcript 2026-12-05T20:12Z; issue #182 comment |
| 2026-12-05T21:33Z | **vmdata provenance gate CLOSED + custody path resolved**: read-only probe pinned the 1 TB M.2 as ADATA LEGEND 860 s/n `2P3129AECNL9` carrying one effectively-empty NTFS volume (no zfs_member → not an hv01 key-material disk); change issue #184 opened with escrow-first plan (keylocation decision + escrow receipt still OWED). Custody path evidence: JolArca register (`jolarca-infrastructure/security/key-custody.md` + `.sops.yaml` header) = Vaultwarden + offline LUKS USB — ⚠ live vault location itself unverified since 2026-11-19. AIDE installed, DB baselined, daily timer on — first check rc=5 with all 2847 diffs explained (pmxcfs `/etc/pve`, `/run`, `/var/lib/lxcfs`, `/tmp`); the first drop-in revision (`-^/run$ d` form) was INVALID on this build and the 00:02:59EET scheduled run exposed it (rc=17, "unexpected character '-'") — a reminder that only running the actual unit proves config validity. MikroTik `pve-prod-hv03.jol.lan`→10.60.60.22 dig-verified (filtered `print where` empty-read = false negative, unfiltered table used). prox01 census leg BLOCKED: ping UP, `ssh` → `Permission denied (publickey,password)` — console key install required before VMID ratification | probe transcripts 2026-12-05T21:30–21:49Z; #182/#184 comments |
| 2026-12-05T22:05Z | **vmdata gates DECIDED + AIDE final-verified (after one false-green)**: operator instruction adopted the recommendations — `keylocation=prompt` (cost row added to §Risk Acceptance; revert trigger BMC) and escrow receipt = offline LUKS USB per the JolArca register until the live Vaultwarden is re-proven; escrow-first execution script staged at `.staging/hv03-vmdata-escrow-create.sh` (tty-only passphrase, by-id serial guard, measured-outcome wipe predicate per CR-20261201-02, DRY_RUN honored by a single guarded executor). AIDE: the 00:02EET timed run FAILED with rc=17 on a first-revision drop-in (`-^path$ d` — leading caret after the sign does not parse on aide 0.19.1); corrected drop-in (`-/run$ d` pruning + PveFS/PveRun groups) then verified: pruned entry counts 0/0/0, daily wrapper unit "no differences were found" at 00:23EET against a DB built 00:18 — AIDE gate genuinely time-proven on the SECOND revision. prox01 re-probe unchanged (rc=255, operator-only key install) | aide.log 00:02/00:19/00:23 blocks + ac9/ac10 captures 2026-12-06T00:2xEET; #184 decision comment |
| 2026-12-06T14:18Z | **AIDE SECOND false-green retracted; final repaired state proven.** The 00:23EET "no differences" claim was valid for the file as written then, but subsequent appends during further tuning regressed it: `lrm_status$ PveRun` (missing leading slash → "unknown config option", caught 00:32) and `^/var/log/journal$ d PveRun` (leading caret → rc=17, caught by the 22:58Z scheduled run). Repaired by dropping the caret line, re-baselining, and re-running the REAL wrapper unit: **2026-12-06 16:11:25EET aide.log = "AIDE returned with a zero exit code. No changes detected!"** Lesson recorded in tool memory: prove with the scheduled unit + log read, never with spot greps; ordering carries meaning (first-match-wins); never append to an aide drop-in blind | aide.log 16:11:25 block; /tmp/aide-log14.txt workstation capture |
