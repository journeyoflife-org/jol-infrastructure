# pve-prod-hv02

| Field              | Value                                      |
|--------------------|--------------------------------------------|
| **Hostname**       | pve-prod-hv02                              |
| **FQDN**           | pve-prod-hv02.jol.lan                      |
| **Role**           | hypervisor                                 |
| **Environment**    | prod                                       |
| **VLAN**           | 60 (Proxmox management)                    |
| **Static IP**      | 10.60.60.21                                |
| **OS**             | Proxmox VE 9.3.1 (Debian 13 Trixie) — ⚠ deviation from fleet baseline 9.2, see Risk Acceptance |
| **Kernel (running)** | 7.0.14-31-pve (`uname -r`, re-verified post-reboot 2026-11-30) |
| **Owner**          | jol-admin                                  |
| **Purpose**        | Hypervisor reserved for the **church-tier** pilot trio only (planned); multi-controller placement is GATED (see Risk Acceptance) |
| **Cluster**        | **Standalone — deliberately NOT joined to a cluster** (gated behind RAM upgrade + signed segregation risk acceptance) |
| **SSH Policy**     | **key-only — VERIFIED 2026-11-30**: key login succeeds, password refused (`/etc/ssh/sshd_config.d/90-jol.conf`). Operator source is `192.168.88.249` (NAT'd via MikroTik) |
| **Backup Enabled** | ⚠ **NO** — no PBS datastore or vzdump job configured; no VMs exist yet, so nothing to back up. Owed before first workload |
| **Monitoring**     | ⚠ **NO** — no node_exporter/netdata registered; to be wired once VMs exist |
| **Filesystem**     | ⚠ **ext4** on the NVMe root — deviation from fleet ZFS(ashift=12,lz4,ARC-8GB) convention; **cannot be converted in place** |

## Role Description

Proxmox VE hypervisor brought up 2026-11-30 on repurposed hardware formerly
running bare-metal `llm-prod-lt01`. Single standalone node, no HA, no cluster.
Consumer-grade platform (no ECC, no IPMI/BMC, single NIC uplink path) with the
same documented-risk-acceptance posture as pve-prod-hv01.

As of this record the node has **no production workloads**. It is reachable,
patched, and network-hardened to the point where the only remaining gate before
a guest attaches is the (already-satisfied) switch scoping of Gi1/0/8; the
multi-controller tenant placement remains gated behind compliance sign-off.

## Hardware

| Component    | Specification                                            |
|--------------|----------------------------------------------------------|
| Motherboard  | ASUS ROG Crosshair VIII Hero (AMD X570)                  |
| CPU          | AMD Ryzen 9 3950X (16C/32T)                              |
| RAM          | 64 GB DDR4-3600 (2×32 GB Patriot, slots A2/B2, non-ECC)  |
| Storage      | NVMe 1 TB ADATA LEGEND 860 (`nvme`, ext4 root) + HDD 1 TB |
| NIC (mgmt)   | Intel I211-AT 1 GbE (`igb`, MAC 24:4b:fe:55:b1:c4) = `nic1` |
| NIC (guest)  | Realtek 2.5 GbE (`r8169`/`r8125`, MAC 24:4b:fe:55:b1:c5) = `nic0` |
| IPMI/BMC     | None — physical console / PVE web Console only          |
| GPU          | None (CPU-only platform; the former `llm-prod-lt01` inference role was retired) |

> ⚠ NIC names: the Proxmox installer on this host applied **simple** naming
> (`nic0`/`nic1`) rather than predictable firmware names. The same Intel port
> would appear as `enp5s0` under systemd predictable naming — do **not** mix the
> two schemes in `/etc/network/interfaces` (an undeclared `bridge-ports` member
> is the failure class caught during bring-up). Membership is proven by MAC: a
> Linux bridge adopts its primary member's address, so `vmbr0` carrying
> `...b1:c4` proves it bridges `nic1`.

## Network

- **vmbr0**: 10.60.60.21/24 — VLAN 60 management, gateway 10.60.60.1, `dns-nameservers 10.60.60.1`, `dns-search jol.lan`, `bridge-ports nic1`, `bridge-stp off`, `bridge-fd 0`. VERIFIED: reachable at 10.60.60.21:8006, PVE UI loads, `getent`/apt resolve through the MikroTik.
- **vmbr1**: **no host IP** (`inet manual`) — VLAN-aware guest bridge, `bridge-ports nic0`, `bridge-vlan-aware yes`, `bridge-vids 30 40`, `bridge-stp off`, `bridge-fd 0`. VERIFIED: `ip -br link show vmbr1` → `UP,24:4b:fe:55:b1:c5,<UP,LOWER_UP>`; `bridge vlan show` lists vids 30,40 on nic0.
- **nic1** (Intel, `...b1:c4`) → Dell N2048 **Gi1/0/7**, access VLAN 60 — management.
- **nic0** (Realtek, `...b1:c5`) → Dell N2048 **Gi1/0/8**, trunk tagged VLANs 30,40 — guest traffic.
- Guests select the segment with an explicit tag, e.g. `net0: ...,bridge=vmbr1,tag=40`; the hypervisor holds **no address inside VLAN 30/40** (anti-squat rule, the fix for the earlier "hypervisor squatting 10.40.40.1" incident class).
- VLAN 40 gateway = MikroTik 10.40.40.1; routed by the RB5009 (no NAT on the hypervisor).

### Switch scoping — Gi1/0/8 (Dell N2048, applied over serial console 2026-11-30)

Verified authoritative read-back (`show running-config interface gigabitethernet 1/0/8`):
```
description "TRUNK-PVE-PROD-HV02-GUESTS"
switchport mode trunk
switchport trunk allowed vlan 30,40
```
- **No `port-security` lines** → the sticky `maximum 1 / violation shutdown` that would have err-disabled the trunk on the first guest MAC is **gone**. ✅
- `show interfaces status` VLAN column renders `(1),30,40` — `(1)` is the platform **native/untagged** VLAN (present on every fleet trunk, incl. Gi1/0/48), harmless because no guest attaches untagged and VLAN 1 has no SVI/route. Native left at 1 for fleet consistency.
- Config persisted with `copy running-config startup-config`.
- **CLI notes for this firmware build:** `configure terminal` is rejected from the `>` user-EXEC prompt (must `enable` to `#` first); the trunk has **no `only` keyword** — the bare list `switchport trunk allowed vlan 30,40` *replaces* the permitted set (the running-config *display* misleadingly renders it as `...only 30,40`). `show mac-address-table` is not a recognised verb on this build.

### Runtime trunk verification (VLAN 40)

- **PROVEN (gateway→host direction):** `tcpdump -eni nic0 vlan 40` captured MikroTik-originated (`d0:ea:11:4b:67:a0`) VID-40-tagged broadcasts from `10.40.40.1` **arriving inbound** on hv02's physical `nic0` — a tagged frame crossed router → `ether2` → Gi1/0/48 → Gi1/0/8 → nic0. This exonerates the switch scoping and cabling.
- **⚠ NOT PROVEN (guest/host→gateway datapath):** no real guest has yet attached and pinged `10.40.40.1`. A host-side stacked VLAN sub-interface (`ip link add link vmbr1 name vtest40 type vlan id 40`) was attempted as a probe and is an **INVALID test** — on a VLAN-aware bridge the host CPU path is asymmetric and holds no legitimate address in 30/40; its `Destination Host Unreachable` output reflected Linux neighbour suppression, not a network fault. That scratch interface was deleted and the node confirmed to hold **no address in VLAN 30/40**.
- **Verdict:** config gate met + L2 forwarding in one direction proven. **Full "trunk working" cannot be declared until the first tagged guest (or throwaway LXC) completes the round trip** (§0.4). The scratch-LXC test was blocked because no container template is present on the node.

## Storage

- NVMe root on **ext4** (deviation from the ZFS fleet convention; recorded in Risk Acceptance — the choice is irreversible in place and had to be made before any VM existed).
- ⚠ Not re-inspected this session for exact partition layout / free space (`lsblk`, `pvesm status`) — **UNVERIFIED — capture before declaring storage baseline.**
- No second disk assigned to an ISO/evidence role yet (hv01 uses a dedicated HDD split); this host's 1 TB HDD role is **undefined** as of this record.

## Secrets / SSH policy

- Fleet convention: **key-only** root SSH, no credentials in argv/history.
- ✅ **Status: VERIFIED 2026-11-30.** Workstation ed25519 key (`SHA256:Km0lvT4n…`, comment `jol-workstation-hv02-20261118`) installed in `/root/.ssh/authorized_keys` (600, `/root` 755); drop-in `/etc/ssh/sshd_config.d/90-jol.conf` sets `PermitRootLogin prohibit-password` + `PasswordAuthentication no`. Proven both ways from the workstation: key login → `KEY_LOGIN_OK` (rc=0); `ssh -o PubkeyAuthentication=no` → `Permission denied` (rc=255). Operator source observed as `192.168.88.249` (MikroTik NAT).
- ⚠ Disabling SSH password auth does **not** affect Web-UI (port 8006) login — the UI authenticates via PAM + the PVE ticket, independent of sshd; the node Shell/Console are also non-SSH. The web Console remains the break-glass throughout.
- Any new production key (e.g. the workstation `jol-workstation-hv02-<date>` ed25519 credential) must be **recorded in the change issue**.

## Firewall

- ⚠ **pve-firewall NOT enabled — deferred by decision (2026-11-30).** The operator's browser+SSH sessions arrive NAT'd from `192.168.88.249` (verified via `echo "$SSH_CLIENT"` / `ss -tnp`), **not** from `10.60.60.0/24`, because the MikroTik does not preserve the mgmt source across the defconf path. An allow-list of `192.168.88.0/24` therefore opens 8006/22 to a whole LAN subnet the operator does not tightly control — near-zero hardening gain over the existing controls, at the cost of a lockout risk.
- **Compensating controls in force:** VLAN 60 segmentation (only what the MikroTik routes into VLAN 60 can reach 10.60.60.21), the MikroTik inter-VLAN firewall, and key-only root SSH. Same posture as pve-prod-hv01 (UFW inactive).
- ⚠ **No IPMI/OOB on this board** — a bad firewall rule is only recoverable at the physical/serial console. When it is eventually enabled, the safe order is: **rules first** (IN ACCEPT 22,8006 from `192.168.88.0/24` **and** `10.60.60.0/24`), then arm `systemd-run --on-active=6min pvesh set /cluster/options --firewall 0`-equivalent rollback, then enable via the GUI (Datacenter→Firewall), keeping the web Console open. Note the enable flag is **not** a `/cluster/options` field (`pvesh set /cluster/options --fw/--firewall` both return `Unknown option`) — it lives in `/etc/pve/firewall/<node>.conf` `[OPTIONS] enable 1`.
- Preferred long-term access model: **SSH tunnel** `ssh -L 8443:localhost:8006 root@10.60.60.21` → browse `https://localhost:8443`, so 8006 need not be exposed to any subnet.

## Time / DNS

- Timezone `Europe/Vilnius`; `timedatectl` → System clock synchronized: yes, NTP (chrony) active. VERIFIED 2026-11-30.
- Resolver = MikroTik RB5009 at 10.60.60.1 (`allow-remote-requests: yes`, upstreams 1.1.1.1/8.8.8.8). `/ip dns static` record `pve-prod-hv02.jol.lan → 10.60.60.21` added during a prior session.
- ⚠ **Standing fleet gap:** no `.jol.lan` static records for the rest of the fleet on the MikroTik — most `getent` lookups for other hosts NXDOMAIN. Independent of this host.

## APT / Repositories

- Switched to **pve-no-subscription** (`deb http://download.proxmox.com/debian/pve trixie pve-no-subscription`).
- Enterprise sources **disabled** via deb822 `Enabled: no` on both `pve-enterprise.sources` and `ceph.sources` (the `sed 's/^deb /#deb/'` and `sed 's/^Enabled: yes/…'` tricks match nothing on deb822 — see pitfall record).
- `apt -y dist-upgrade` completed (10 packages, incl. `proxmox-kernel-7.0.14-31-pve-signed`); rebooted onto `-31`.
- ⚠ Final zero-`Err:`/`Ign:` `apt update` confirmation was **owed** at time of writing (401s should now be gone after the `Enabled: no` fix — re-run to certify).

## Virtual Machines

**None.** No workloads placed on this node as of 2026-11-30. Planned use and per-tenant placement are gated behind the compliance decisions below.

## Risk Acceptance

| Risk | Status / Mitigation |
|------|---------------------|
| **PVE 9.3.1 vs fleet baseline 9.2** | ⚠ Deliberate drift. Mixed point releases must NOT later share cluster controllers. Reconcile before any clustering. |
| **ext4 root vs fleet ZFS convention** | ⚠ Deliberate/accepted; cannot be converted in place. Chosen before any VM existed. Document rationale in the change issue. |
| **No ECC RAM** | Consumer platform; nightly backups + PBS checksums (backup path itself still owed on this node). |
| **No IPMI/OOB** | Physical + web/serial console only; makes a bad firewall/SSH change expensive — hence break-glass discipline. |
| **64 GB RAM vs planned ~14-VM multi-controller plan** | ⚠ RAM arithmetic does not fit (staging trio + qwen3:30b inference VM + host + ARC vs 64 GB). Cluster/multi-tenant placement GATED behind a matched 4×32 GB kit upgrade. |
| **Multi-controller tenant segregation (ISO 27001 A.8.13 / AGENTS §0.2)** | ⚠ Four data controllers must NOT share one `/etc/pve` without a **signed, dated, time-bounded risk acceptance** and a named revert trigger. Currently enforced by keeping the node standalone with zero tenants placed. Per-tenant VLAN pairs (31/41, 32/42) additionally need an ADR-004 amendment before those tags go on the trunk. |
| **Single 1 GbE guest trunk + single Gi1/0/48 uplink** | All guests share one 1 GbE path and one physical uplink — shared bandwidth/failure domain. The "2.5 GbE" NIC capability is unsatisfiable on the N2048 (all Gi ports are 1 GbE; 10G only on spare SFP+ Te1/0/1-2). |

## Outstanding / Next Steps (change-control queue)

1. ~~**Complete key-only root SSH**~~ — ✅ **DONE 2026-11-30** (key login proven, password refused).
2. **pve-firewall — DEFERRED by decision** (see Firewall section): operator reaches hv02 only as NAT'd `192.168.88.0/24`, so a host allow-list to that subnet adds little over the existing VLAN-60 segmentation + MikroTik inter-VLAN firewall, while a bad rule on this no-IPMI board means a physical visit. Re-enable only with rules-first + timed auto-rollback + Console open.
3. **Final clean `apt update`** (zero Err:/Ign:) to certify the enterprise-repo disable.
4. **Confirm the VLAN 40 (and 30) guest datapath** with the first tagged workload (or a throwaway LXC once a template is on the node) — this is the only thing standing between "L2 proven" and "trunk working."
5. **§0.3 deviation record** — opened as **issue #170** (change record: PVE 9.3.1-vs-9.2, ext4-vs-ZFS, the Gi1/0/8 trunk change, and the new SSH credential); `CHANGELOG.md` row 2026-11-30 references it.
6. **Storage baseline capture** (`lsblk`, `pvesm status`) — currently UNVERIFIED.
7. **PBS backup job + node monitoring** — only once VMs exist.
8. Fleet-wide `.jol.lan` DNS records + RouterOS disabled INPUT default-drop rule (standing gaps, not hv02-blocking).

## Audit Checklist — verify before declaring this host operational

```text
□ Running kernel:       uname -r                        # 7.0.14-31-pve  ✅ 2026-11-30
□ PVE version:          pveversion                       # pve-manager/9.3.1  ✅ (baseline deviation noted)
□ Mgmt bridge:          ip -br link show vmbr0           # UP, 24:4b:fe:55:b1:c4 (bridges nic1)  ✅
□ Guest bridge:         ip -br link show vmbr1           # UP, 24:4b:fe:55:b1:c5 (bridges nic0)  ✅
□ VLAN filter:          bridge vlan show                 # nic0: 30,40  ✅
□ Switch trunk scoped:  show running-config int gi1/0/8  # allowed vlan 30,40, no port-security  ✅
□ VLAN 40 runtime:      first tagged guest → ping 10.40.40.1  # ⚠ UNVERIFIED — no guest yet
□ No host IP in 30/40:  ip -br addr | grep -vE 'lo|vmbr0' | grep -i inet  # must be empty  ✅
□ DNS:                  getent hosts pve-prod-hv02.jol.lan  # 10.60.60.21  ✅
□ Time:                 timedatectl                      # synchronized, Europe/Vilnius  ✅
□ apt clean:            apt update                       # ⚠ OWED zero Err:/Ign: confirmation
□ SSH key-only:         ssh -o PubkeyAuthentication=no root@10.60.60.21  # ✅ Permission denied (password off); key login proven
□ pve-firewall:         pvesh get /cluster/firewall/status  # ⚠ NOT ENABLED
□ PBS backup:           pvesh get /cluster/backup        # ⚠ NONE configured
□ ext4/ZFS decision:    recorded in Risk Acceptance + issue #170  # ✅ deviation logged
```

## Change History

| Date | Change | Evidence |
|------|--------|----------|
| 2026-11-30 | Fresh PVE 9.3.1 install on repurposed ex-`llm-prod-lt01` hardware (ext4 root). Initial bring-up used the installer fallback 192.168.100.2 because the installer rejected 10.60.60.21 (missing `.jol.lan` DNS record on the MikroTik resolver) | installer session |
| 2026-11-30 | Converted off the fallback IP: vmbr0 → 10.60.60.21/24, gw/dns 10.60.60.1, dns-search jol.lan, hostnamectl + /etc/hosts FQDN fix; caught two fatal interfaces-file defects before reload (`umbr0` typo, `bridge-ports enp5s0` undeclared member). Verified vmbr0↔nic1 by MAC | `/etc/network/interfaces.bak.<ts>`, `ip -br link` |
| 2026-11-30 | APT switched to pve-no-subscription; enterprise + ceph `.sources` disabled via deb822 `Enabled: no`; `apt dist-upgrade` (10 pkgs) → installed kernel `-31` | apt logs |
| 2026-11-30 | Set timezone Europe/Vilnius + chrony makestep → synchronized: yes | `timedatectl` |
| 2026-11-30 | Rebooted onto kernel 7.0.14-31-pve; vmbr0 survived intact on nic1 | `uname -r`, `pveversion`, `ip -br link` |
| 2026-11-30 | Built vmbr1 (VLAN-aware guest bridge on nic0, bridge-vids 30 40, no host IP); verified via `bridge vlan show` | `ip -br link show vmbr1`, `bridge vlan show` |
| 2026-11-30 | Scoped Dell Gi1/0/8 → trunk `allowed vlan 30,40`, port-security removed, description `TRUNK-PVE-PROD-HV02-GUESTS`, saved (after diagnosing two silent no-op paste failures + the missing `only` keyword on this firmware) | `show running-config interface gigabitethernet 1/0/8`, `show interfaces status` = `(1),30,40` |
| 2026-11-30 | Runtime trunk evidence: VID-40 gateway-originated frames captured inbound on nic0 (router→host L2 proven). Invalid host-sub-if probe discarded; node holds no address in 30/40 | `tcpdump -eni nic0 vlan 40` |
| 2026-11-30 | This server record created (filling the missing ground-truth doc), plus `CHANGELOG.md` row and Dell port-table rows; §0.3 change record opened as **issue #170**. Outstanding: key-only SSH, pve-firewall, final clean apt update, guest-path trunk confirmation, PBS/monitoring, storage layout capture | issue #170; this file |
| 2026-11-30 | **Key-only root SSH applied and verified; pve-firewall deferred by decision.** Workstation ed25519 pubkey installed in `/root/.ssh/authorized_keys` (600, `/root` 755); `/etc/ssh/sshd_config.d/90-jol.conf` = `PermitRootLogin prohibit-password` + `PasswordAuthentication no`; `sshd -t` clean, ssh restarted (existing sessions preserved). **Positive:** `ssh -o BatchMode=yes …root@10.60.60.21` → `KEY_LOGIN_OK pve-prod-hv02` rc=0. **Negative:** `ssh -o PubkeyAuthentication=no …` → `Permission denied` rc=255. Web UI (8006/PAM) unaffected — browser + tunnel `ssh -L 8443:localhost:8006` still work. pve-firewall NOT enabled (operator source is NAT'd `192.168.88.249`; enforce at MikroTik). Rollback: `rm /etc/ssh/sshd_config.d/90-jol.conf && systemctl restart ssh` from web Shell/Console | this file; `check` via workstation ssh -vv; issue #170 |
