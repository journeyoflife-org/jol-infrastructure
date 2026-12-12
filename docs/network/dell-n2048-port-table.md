# Dell N2048 — Corrected Port Table & Hostname Registry

> **Source of truth alignment**: This document is reconciled against
> `inventory/prod/hosts.yml`, `docs/servers/*.md`, and `docs/architecture/network-topology.md`.
>
> **Compliance**: SOC 2 Type II / GDPR (EU 2016/679) / ISO 27001:2022
>
> **Last verified**: 2026-07-31 (post-configuration audit); Gi1/0/3–Gi1/0/6 rows
> re-verified 2026-12-05 via serial console (hv03 commissioning); the **host side** of
> Gi1/0/7–Gi1/0/8 re-verified 2026-12-06 via SSH to hv02 (NIC names, drivers, MACs, bridge
> membership, root filesystem) — ⚠ the **switch side** of Gi1/0/7/8 was NOT re-read that day and
> still rests on the 2026-11-30 serial-console read-back.
>
> **Updated 2026-11-30**: Gi1/0/7 + Gi1/0/8 commissioned for pve-prod-hv02 (issue #170); D4 resolved.
>
> **Updated 2026-12-05**: the former hv01 chassis was reinstalled as **pve-prod-hv03**
> (JolArca Marketplace dedicated, mgmt 10.60.60.22). Gi1/0/5 re-issued as its access-60
> mgmt port; Gi1/0/6 re-issued as **trunk allowed vlan 50 with port-security removed**.
> pve-prod-hv01 is decommissioned — 10.60.60.20 retired; its PBS namespace `jol-hv01`
> is RETAINED under the backup-retention gate (sole surviving copies of VMIDs 100–102).
> Gi1/0/3 + Gi1/0/4 **shut and saved** — they received hv03's cables during the
> 2026-12-04 mispatch incident (see Notes).
>
> **Updated 2026-12-06 (hv02, issue #181)**: pve-prod-hv02 was **wiped and reinstalled onto ZFS**
> at **2026-12-01T22:15:29Z** (`zfs get -Hp -o value creation rpool` → `1796163329`; the `vmdata`
> pool followed at `23:27:57Z`). Two consequences for this table, both re-measured over SSH on
> 2026-12-06: **(1)** the "runs on **ext4**" deviation recorded in the Notes on Gi1/0/7 / Gi1/0/8 and
> in §9 is **CLOSED** —
> root is now `rpool/ROOT/pve-1` on a ZFS RAID1 mirror (`root=ZFS=rpool/ROOT/pve-1 boot=zfs` on the
> kernel command line, `findmnt -no FSTYPE /` → `zfs`); **(2)** the **`nicN` labels for hv02 flipped**
> with the reinstall, so the Gi1/0/7 + Gi1/0/8 rows and their Notes are corrected below.
> ⚠ **The MAC↔port mapping never changed** — Intel `24:4b:fe:55:b1:c4` is still Gi1/0/7 (access 60)
> and Realtek `24:4b:fe:55:b1:c5` is still Gi1/0/8 (trunk 30,40); only the *name string* attached to
> each MAC moved. No switch configuration was touched on 2026-12-06.
>
> **Configuration applied**: 2026-07-31 — see `n2048-config-2026-07-31.txt`
>
> **⚠️ NO CREDENTIALS in this document. Use the secrets manager (see `docs/architecture/secret-flow.md`).**
>
> **Known limitation**: BPDU Guard not configurable via CLI on firmware 6.7.1.24.
> Enable via web UI (http://10.10.10.2) or upgrade firmware. Port-security
> (violation=shutdown) is the primary MAC-level control.

---

## 1. VLAN Scheme (Target Architecture)

| VLAN | Subnet | Purpose | Gateway |
|------|--------|---------|---------|
| 10 | 10.10.10.0/24 | Management (switch, iDRAC, storage mgmt, admin) | 10.10.10.1 |
| 20 | 10.20.20.0/24 | Workstations (dev/test) | 10.20.20.1 |
| 30 | 10.30.30.0/24 | GPU / LLM inference | 10.30.30.1 |
| 40 | 10.40.40.0/24 | AI Services (RAG, MCP, Hermes VMs) | 10.40.40.1 |
| 50 | 10.50.50.0/24 | Marketplace | 10.50.50.1 |
| 60 | 10.60.60.0/24 | Proxmox hypervisors (management NICs) | 10.60.60.1 |
| 70 | 10.70.70.0/24 | iSCSI storage fabric | 10.70.70.1 |
| 85 | 10.85.85.0/24 | PBS backup replication | 10.85.85.1 |
| 90 | 10.90.90.0/24 | Offsite / DR (Journey of Life PBS) | 10.90.90.1 |

**Routing**: MikroTik RB5009 (Gi1/0/48 trunk) performs inter-VLAN routing.

---

## 2. Port Table — Active / Confirmed

These ports are verified against the repository source of truth.
**Configuration applied and saved 2026-07-31.**

| Port | Hostname | Description | VLAN | Mode | IP | Status |
|------|----------|-------------|------|------|----|--------|
| Gi1/0/4 | — (was llm-prod-lt01) | Bare-metal LLM **RETIRED 2026-12-06** — 10.30.30.10 unreachable from the workstation ("No route to host") and 100 % packet loss with no ARP entry from pve-prod-hv02, the VLAN 30 neighbour; chassis and RAM repurposed as pve-prod-hv02. ⚠ **The former claim on this row that inference "moved to a VM on pve-prod-hv02" is NOT supported by measurement** — `docs/servers/pve-prod-hv02.md` records 0 VMs/templates and "no production workloads", so **no Ollama inference host exists in the fleet today**. Port received hv03's mgmt cable during the 2026-12-04 mispatch | 30 | access | — | **Free — SHUT + saved** (2026-12-05; former history in Notes on Gi1/0/4) |
| Gi1/0/5 | pve-prod-hv03 (nic1) | Proxmox VE 9.3.1 hypervisor — vmbr0 management (Intel `1C:1B:0D:9F:4E:A8`) | 60 | access | 10.60.60.22 | **Active** (2026-12-05: re-issued from hv01 after chassis reinstall — see Notes on Gi1/0/5 / Gi1/0/6 (pve-prod-hv03)) |
| Gi1/0/6 | pve-prod-hv03 (nic0) | JolArca guest trunk (`1C:1B:0D:9F:4E:A6`) → vmbr1 | 50 | trunk | — | **Active** (2026-12-05: trunk scoped to VLAN 50, port-security removed, SAVED + post-save re-read verified — issue #182; guest attach authorized pending host-side `bridge vlan show` nic0:50) |
| Gi1/0/7 | pve-prod-hv02 (**nic0**) | Proxmox VE 9.3.1 hypervisor — vmbr0 management (Intel I211-AT `igb`, `24:4b:fe:55:b1:c4`, bus `0000:05:00.0`) | 60 | access | 10.60.60.21 | **Active** (2026-11-30: converted off installer fallback 192.168.100.2. ⚠ **Label corrected 2026-12-06**: this row read `(nic1)` — true pre-reinstall, false after the 2026-12-01T22:15:29Z ZFS reinstall re-rolled the installer's MAC→name assignment. See Notes on Gi1/0/7 / Gi1/0/8) |
| Gi1/0/8 | pve-prod-hv02 (**nic1**) | Proxmox VM traffic (Realtek RTL8125A `r8169`, `24:4b:fe:55:b1:c5`, bus `0000:04:00.0`) → vmbr1 | 30,40 | trunk | — | **Active** (2026-11-30: scoped from UNUSED allow-all to trunk allowed vlan 30,40, port-security removed, saved. ⚠ **Label corrected 2026-12-06**: this row read `(nic0)`. See Notes) |
| Gi1/0/47 | admin01 | Ubuntu admin workstation | 10 | access | 10.10.10.50 | **Active** |
| Gi1/0/48 | — | MikroTik RB5009 ether2 — uplink/router (STP root) | 10,20,30,40,50,60,70,85,90 | trunk | — | **Active** |

### Notes on Gi1/0/4 (llm-prod-lt01)

- **Observed 2026-08-05**: 10.30.30.10 unreachable from admin01 while
  10.10.10.2 (switch) and 10.30.30.1 (MikroTik VLAN 30 gateway) were
  reachable — fault isolated to the host/port (link Down, not err-disabled).
- **2026-08-07 investigation**: after the board swap the NIC had carrier and
  the static config was correct, but the host could not reach its own gateway
  (10.30.30.1) — it sat on the wrong L2 segment. Decision: full rebuild on
  new bare-metal (new CPU, 1 TB M.2 NVMe, Ubuntu 24.04 LTS) instead of further
  debugging the old board. Server doc: `docs/servers/llm-prod-lt01.md`.
- **Port-security (action at commissioning)**: the new NIC has a new MAC and
  Gi1/0/4 runs `port-security maximum 1 / violation shutdown` with the stale
  sticky MAC. Clear or re-learn the sticky MAC before first link-up, or the
  port will violation-shutdown.
- **Canonical netplan**: single static file — 10.30.30.10/24, gateway
  10.30.30.1; remove the cloud-init network config (50-cloud-init.yaml) so no
  DHCP override can be merged in (present on the old host).
- **Commissioning verification**: llm → `ping 10.30.30.1`; rag →
  `ping 10.30.30.10`; `curl http://10.30.30.10:11434/api/tags`; RAG `/ready`
  shows ollama up. Diagnostics: `scripts/network/diagnose-gi104.sh`.
- Port changes on this active production port require a change request
  (`.github/ISSUE_TEMPLATE/infra-change-request.yml`).
- **2026-08-08**: port-security parent cleared and port bounced; port stayed
  **Down** — the new NIC MAC `244B.FE55.B1C4` was learned on Gi1/0/3
  (VLAN 20): the llm cable is physically plugged in the wrong port.
  Pending action: move cable Gi1/0/3 → Gi1/0/4, verify MAC on VLAN 30,
  then re-arm port-security (`maximum 1 / violation shutdown`).
- **Commissioned 2026-08-08**: cable moved Gi1/0/3 → Gi1/0/4; port Up,
  `244B.FE55.B1C4` learned on VLAN 30; port-security re-armed
  (`maximum 1 / violation shutdown`); config saved. Service gates green
  (Ollama :11434 from VLAN 40) — see `docs/servers/llm-prod-lt01.md`.
  Change request: issue #26.

### Notes on Gi1/0/5 (pve-prod-hv01 — HISTORICAL; port re-issued to pve-prod-hv03 2026-12-05)

- **Hardware**: GA-AX370-GAMING 5, AMD Ryzen 7 3700X, 64 GB DDR4 (non-ECC),
  **two onboard NICs** (nic0 + nic1), no IPMI/BMC.
- **NIC mapping** (verified 2026-07-31):
  - `nic1` (MAC 1C:1B:0D:9F:4E:A8) → Gi1/0/5, VLAN 60 — **vmbr0 management** (10.60.60.20/24)
  - `nic0` (MAC 1C:1B:0D:9F:4E:A6) → Gi1/0/6, VLAN 40 — **vmbr1 VM traffic** (RAG/MCP/Hermes)
- **IP**: 10.60.60.20/24 (VLAN 60, gateway 10.60.60.1). Migration completed 2026-07-31.
- **vmbr1**: bridge-ports nic0, no host IP. VMs use MikroTik 10.40.40.1 as gateway.
- **VMs hosted** (all on vmbr1, direct L2 to VLAN 40, 10.40.40.0/24):

| VMID | Hostname | IP | Role |
|------|----------|----|------|
| 100 | rag-prod-lt01 | 10.40.40.10 | RAG / vector DB / embeddings |
| 101 | mcp-prod-lt01 | 10.40.40.11 | MCP server / tool registry |
| 102 | her-prod-lt01 | 10.40.40.12 | Hermes agent orchestration |

- **Dual NIC**: vmbr0 uses nic1 (Gi1/0/5, VLAN 60) for management.
  vmbr1 uses nic0 (Gi1/0/6, VLAN 40) for VM traffic — direct L2, no NAT.
  VMs route via MikroTik 10.40.40.1 (inter-VLAN firewall enforced).

### Notes on Gi1/0/6 (pve-prod-hv01 nic0 — vmbr1 — HISTORICAL; port re-issued to pve-prod-hv03 2026-12-05)

- **2026-08-29**: found **UNCABLED** during the fleet VLAN audit (F1) — pve
  nic0 NO-CARRIER, all 3 VLAN 40 VMs unreachable. Fixed on-site: CAT6 patch
  Gi1/0/6 ↔ nic0 (Killer E2500 `1C:1B:0D:9F:4E:A6`); 1000 FD link, full
  verification ladder PASS — `docs/network/vlan-audit-2026-08-29.md`.
  Action: label + strain-relief this cable.
- **Drift found 2026-08-08**: running config still `switchport access vlan 50`
  with description "MARKET-market01", although D5 (2026-07-31) resolved the
  attached device as pve-prod-hv01 nic0 and the 2026-07-31 MAC audit shows
  `1C1B.0D9F.4EA6` learned on VLAN 50. The intended VLAN 40 assignment was
  never applied — VM traffic (rag/mcp/her) never reached the AI Services
  segment; rag-prod-lt01 was unreachable from admin01.
- **Fix (2026-08-08 window)**: `description PVE-PROD-HV01-vmbr1-VM-traffic`,
  `switchport access vlan 40`. Hypervisor management (Gi1/0/5, VLAN 60) is
  unaffected; expect a brief VM traffic blip. Change request: issue #26.
- **Verification**: `show mac address-table` shows `1C1B.0D9F.4EA6` on
  VLAN 40; admin01 → `ping 10.40.40.10` answers.
- **Root cause #2 found the same day**: even with Gi1/0/6 on VLAN 40, VMs
  stayed silent — vmbr1 on pve-prod-hv01 had drifted to an isolated NAT
  bridge (`bridge-ports none`, hypervisor squatting 10.40.40.1, iptables
  MASQUERADE). Restored to the documented L2 bridge (nic0 enslaved, NAT
  rule and host IP removed; backup at `/etc/network/interfaces.bak-20260808`).
- **Result (2026-08-08)**: 10.40.40.10/11/12 all answer from admin01
  (rtt 0.5–2.2 ms). Port-security armed (`maximum 1 / violation
  shutdown`, verified in running config 2026-08-08); running config
  saved 2026-08-08.

### Notes on Gi1/0/7 / Gi1/0/8 (pve-prod-hv02)

- **Hardware**: ASUS ROG Crosshair VIII Hero, AMD Ryzen 9 3950X, 64 GB DDR4
  (non-ECC), repurposed from the retired bare-metal `llm-prod-lt01`. No IPMI/BMC.
- **NIC mapping** (⚠ **re-measured over SSH 2026-12-06**; the 2026-11-30 mapping was correct *then*
  and was inverted *by the reinstall*, not by an error in this table):
  - `nic0` (Intel I211-AT, driver `igb`, MAC 24:4b:fe:55:b1:c4, bus `0000:05:00.0`, 1000 Mb/s FD) → **Gi1/0/7**, VLAN 60 — vmbr0 management (10.60.60.21/24)
  - `nic1` (Realtek RTL8125A 2.5 GbE, driver `r8169`, firmware `rtl8125a-3_0.0.1`, MAC 24:4b:fe:55:b1:c5, bus `0000:04:00.0`, negotiating **1000 Mb/s** against this 1 GbE switch) → **Gi1/0/8**, trunk 30,40 — vmbr1 VM traffic, no host IP
  - ⚠ **Until 2026-12-06 these two lines read the other way round** (`nic1` = Intel/Gi1/0/7,
    `nic0` = Realtek/Gi1/0/8), which was the pre-reinstall truth captured 2026-11-30 by bridge-MAC
    comparison. The MACs and their ports are unchanged; only the names moved.
- **Why the names moved, and the rule that follows.** The `nicN` names are assigned by two
  installer-written systemd `.link` files, **keyed on MAC**:
  `/usr/local/lib/systemd/network/50-pmx-nic0.link` matches `MACAddress=24:4b:fe:55:b1:c4` →
  `Name=nic0`, and `50-pmx-nic1.link` matches `…b1:c5` → `Name=nic1` (both dated **2026-12-02 00:15
  local = 2026-12-01T22:15Z**, the reinstall instant). They are **not package-owned**
  (`dpkg -S` → *no path found matching pattern*), so they survive `apt upgrade` but are **re-rolled
  from scratch by any reinstall** — the installer picks `nic0`/`nic1` in its own enumeration order and
  only then pins the choice by MAC. The kernel journal shows the rename chain
  `eth1 → enp5s0 → nic0` / `eth0 → enp4s0 → nic1`.
  ⇒ **`nicN` carries no fleet-wide meaning.** Compare hv03 in the Notes below, where `nic1` is
  management and `nic0` is the guest trunk — the exact reverse of hv02. **Always adjudicate a port by
  MAC**, and after any reinstall re-read `/usr/local/lib/systemd/network/50-pmx-nic*.link` before
  trusting a name token in this table, in a script or in a runbook.
  ⚠ A claim that the names are pinned by Proxmox's `60-bridge-network-interface.rules` is **false**
  and was corrected in `docs/servers/pve-prod-hv02.md` on 2026-12-06: that rule belongs to
  **`bridge-utils`** and runs a helper that exits immediately on its default `BRIDGE_HOTPLUG=no`;
  it performs no naming.
- **Gi1/0/7**: previously "Shutdown — parked pending D4" (§6) and (older draft) a
  phantom "rag01" bare-metal. D4 is now resolved — the device is pve-prod-hv02
  management (VLAN 60 access), `no shutdown`, up 1000 FD.
- **Gi1/0/8 scoped 2026-11-30** over the serial console (10.10.10.2 unreachable —
  see N2048 access notes): was `UNUSED` allow-all `(1),2-4093` with sticky
  port-security. Applied `switchport mode trunk`, `switchport trunk allowed vlan
  30,40` (**bare-list replace — this firmware has NO `only` keyword**; the
  running-config *display* misleadingly renders `...only 30,40`), `no
  port-security`, `description TRUNK-PVE-PROD-HV02-GUESTS`, `no shutdown`, `copy
  running-config startup-config`.
- **Verification gates** (authoritative): `show running-config interface
  gigabitethernet 1/0/8` → description + `switchport mode trunk` + `switchport
  trunk allowed vlan 30,40` + **no port-security lines**; `show interfaces status`
  VLAN column → `(1),30,40` (`(1)` = platform native/untagged, present on every
  fleet trunk, harmless as no guest attaches untagged and VLAN 1 has no SVI).
  Runtime: VID-40 gateway-originated frames captured inbound on the **Realtek `…b1:c5`** port prove
  router→host forwarding — **re-proven 2026-12-06** with `tcpdump -eni nic1 vlan 40 -c 10` →
  **10 captured / 10 received by filter / 0 dropped**, all VID-40 from the MikroTik
  `d0:ea:11:4b:67:a0` (`10.40.40.1.5678 → 255.255.255.255.5678`, UDP len 156, plus the IPv6
  `fe80::d2ea:11ff:fe4b:67a0 → ff02::1` equivalent), one pair every 30 s over 20:32:49–20:34:49 local.
  ⚠ This bullet said `nic0` until 2026-12-06: the *capture* was always on the Realtek trunk port,
  whose **name** was `nic0` pre-reinstall and is `nic1` now — another reason to cite the MAC.
  **guest→gateway datapath still pending first tagged workload** (no VM has ever been created on
  hv02; a host-side stacked VLAN sub-interface is **not** a valid substitute — see
  `docs/servers/pve-prod-hv02.md` §Runtime trunk verification).
- **Why port-security was removed**: a trunk carries a dynamic MAC set; sticky
  `maximum 1 / violation shutdown` would err-disable the whole port on the first
  guest MAC, dropping every VM. Compensating controls are VLAN segmentation,
  MikroTik inter-VLAN firewall, host pve-firewall and key-only SSH.
- **Deviation**: ~~this host runs PVE **9.3.1** on **ext4**~~ → **PARTLY CLOSED 2026-12-01T22:15:29Z.**
  The host was wiped and reinstalled onto **ZFS** (`rpool` RAID1 mirror over the two 119.2 G SSDs for
  the OS root, `vmdata` on the ADATA NVMe for guest disks), so the **ext4 half of the deviation is
  closed** and hv02 now matches the fleet baseline on root filesystem. Verified 2026-12-06:
  `findmnt -no SOURCE,FSTYPE /` → `rpool/ROOT/pve-1 zfs`, `/vmdata` → `vmdata zfs`,
  `/proc/cmdline` → `root=ZFS=rpool/ROOT/pve-1 boot=zfs`, `zpool status -x` → `all pools are healthy`,
  and **no LVM at all** (`pvs`/`vgs`/`lvs` all empty — the old `local-lvm` thin pool is gone).
  The **PVE-version half still stands**: this host runs **9.3.1** against a fleet baseline of 9.2.
  ⚠ **New deviation opened by the same reinstall**: `vmdata` has **`encryption=off`**, unlike hv03's
  encrypted `vmdata` — an open decision, cheapest to settle before the first guest disk is created.
  Recorded in `docs/servers/pve-prod-hv02.md` and issue #170. Kept
  standalone (not clustered) pending signed segregation risk acceptance + RAM upgrade.
- **CLI traps on this device**: `configure terminal` is rejected from the `>`
  user-EXEC prompt (must `enable` to `#` first); multi-line paste silently no-ops
  unless the prompt shows `(config-if-Gi1/0/8)`; `show mac-address-table` is not a
  recognised verb — use the router `/interface bridge host print where vid=<n>`.

### Notes on Gi1/0/5 / Gi1/0/6 (pve-prod-hv03, applied 2026-12-05)

- **Chassis**: the retired `pve-prod-hv01` board (GA-AX370-GAMING 5, Ryzen 7 3700X,
  NIC MACs `1C:1B:0D:9F:4E:A8` / `…4E:A6`) reinstalled as **pve-prod-hv03**
  (JolArca Marketplace dedicated). Server doc: `docs/servers/pve-prod-hv03.md`.
- **NIC mapping** (verified 2026-12-04/05 by bridge-MAC comparison + ping ladder):
  - `nic1` (Intel I211, `1C:1B:0D:9F:4E:A8`) → Gi1/0/5, access VLAN 60 — vmbr0 management (10.60.60.22/24)
  - `nic0` (Killer E2500/`alx`, `1C:1B:0D:9F:4E:A6`) → Gi1/0/6, **trunk allowed vlan 50** — vmbr1 guest bridge, no host IP
- **Why the guest port moved off VLAN 40**: VLAN 40 is the JOL **church** AI-services
  segment; hv03 hosts **JolArca marketplace** tenants (separate data controller).
  Placing marketplace guests on VLAN 40 would merge two controllers' L2 audit surfaces
  (AGENTS.md §0.2, ISO 27001 A.8.13, PCI-DSS segmentation). Guests attach as
  `bridge=vmbr1,tag=50`, gateway/resolver 10.50.50.1.
- **Mispatch incident (root cause of the 2026-12-04 gateway-ARP failure)**: after the
  reinstall, hv03's two patch cables were physically in **Gi1/0/3 and Gi1/0/4**, not in
  the assigned Gi1/0/5/6. Signature: host NICs `UP,LOWER_UP` + ARP `FAILED` for
  10.60.60.1, while Gi1/0/5+6 read **Link Down** and their stanzas were innocent.
  Re-seated 2026-12-05 → workstation ping 20/20, rtt 0.69–1.21 ms, mdev 0.101.
  Lesson: cabling claims are runtime state — re-measure after any physical work.
- **Gi1/0/6 commands applied (serial, prompt-gated)**: `description
  TRUNK-PVE-PROD-HV03-GUESTS`, `switchport mode trunk`, `switchport trunk allowed
  vlan 50` (bare-list replace — no `only` keyword on this build), port-security
  removal required **parent + per-sub-stanza negations**: `no switchport
  port-security` alone left `maximum 1` / `violation shutdown` residue in the
  config — then `no switchport port-security maximum` + `no switchport
  port-security violation`. The residual `switchport access vlan 40` line is inert
  in trunk mode (status column renders `(1),50`) and is deliberately left.
- **Verification gates**: `show running-config interface gigabitethernet 1/0/6` →
  trunk + `allowed vlan 50` + **zero port-security lines** ✅ pre-save read-back
  2026-12-05; `show interfaces status` VLAN column → `(1),50` ✅. **CLOSED
  2026-12-05T20:12Z: `copy running-config startup-config` executed AFTER the clean
  pre-save verification, and the post-save re-read shows the same clean stanza**
  (evidence comment on issue #182). Two earlier saves had persisted the unclean
  stanza before the residue was found — superseded by this save; startup-config now
  survives a power-cycle in the correct state. Remaining guest-attach half: host-side
  `bridge vlan show` lists `nic0: 50` (B1 on #182).
- **Gi1/0/5**: unchanged access VLAN 60; sticky port-security retained (single-MAC
  access port, MAC matches this chassis). Description rename `PVE-PROD-HV03-MGMT`
  ✅ applied, saved and post-save verified 2026-12-05.
- **Gi1/0/3 / Gi1/0/4**: `shutdown` applied, saved and verified in
  `show interfaces status` (Link State Disable) 2026-12-05 — a future mispatch
  now shows dark LEDs instead of a silent wrong-VLAN path.

### Notes on Gi1/0/10 / Gi1/0/11 (prox01 — Dell R640 Node 1)

- **Hardware**: Dell PowerEdge R640, Service Tag JBJ1BW2, iDRAC9 on
  Gi1/0/40 (10.10.10.11). Provisioning started 2026-08-06:
  `docs/runbooks/proxmox-r640-provisioning.md`, server doc
  `docs/servers/prox01.md`.
- **Gi1/0/11** = primary Proxmox NIC (vmbr0, 10.60.60.10/24).
- **Gi1/0/10** = second NIC, same subnet: keep **un-addressed** until a
  bond is configured (active-backup preferred; LACP requires a port-channel
  on the N2048). Assigning 10.60.60.10 to both ports simultaneously causes
  MAC-flapping and port-security violations.
- **iSCSI (Gi1/0/23, 10.70.70.20)** deferred until open decision D6 is
  closed.

---

## 3. Port Table — Ready (Cabled, Configuration Pending)

| Port | Hostname | Description | VLAN | Mode | IP | Status |
|------|----------|-------------|------|------|----|--------|
| Gi1/0/2 | — | Work PC #1 (ROG VIII Hero) | 20 | access | DHCP / 10.20.20.x | Ready |
| Gi1/0/3 | — | Work PC #2 (ROG VIII Hero) — received hv03's guest cable during the 2026-12-04 mispatch; now empty | 20 | access | DHCP / 10.20.20.x | Free — **SHUT + saved** (2026-12-05) |
| Gi1/0/10 | prox01-mgmt | R640 Node 1 — secondary NIC (spare/failover, bond candidate) | 60 | access | — | In provisioning (2026-08-06) |
| Gi1/0/11 | prox01 | R640 Node 1 — primary Proxmox NIC | 60 | access | 10.60.60.10 | In provisioning (2026-08-06) |
| Gi1/0/12 | prox02 | R640 Node 2 — Proxmox NIC | 60 | access | 10.60.60.11 | Ready |
| Gi1/0/13 | prox03 | R640 Node 3 — Proxmox NIC | 60 | access | 10.60.60.12 | Ready |
| Gi1/0/20 | stor01-mgmt | HP P4500 — management NIC | 10 | access | 10.10.10.30 | **Active** (2026-08-16 INC-2026-0814: pbs01 verified reachable here; 2026-08-29 reconciled: second cable is Gi1/0/22 — see Gi1/0/22 row) |
| Gi1/0/22 | stor01-iscsi2 | HP P4500 — VLAN 70 NIC (**physically holds 10.70.70.10**, CAT6 since 2026-08-29, 1000 FD, 0 errors) | 70 | access | 10.70.70.10 | **Active** (2026-08-29: CAT5→CAT6 swap verified; doc-vs-physical drift corrected here — the old CAT5 carried the same IP) |
| Gi1/0/40 | idrac-prox01 | R640 Node 1 — iDRAC | 10 | access | 10.10.10.11 | **Active** (iDRAC reachable, 2026-08-06) |
| Gi1/0/41 | idrac-prox02 | R640 Node 2 — iDRAC | 10 | access | 10.10.10.12 | Ready |
| Gi1/0/42 | idrac-prox03 | R640 Node 3 — iDRAC | 10 | access | 10.10.10.13 | Ready |

---

## 4. Port Table — Configure Now (Action Required)

| Port | Hostname | Description | VLAN | Mode | IP | Action |
|------|----------|-------------|------|------|----|--------|
| Gi1/0/21 | stor01-iscsi1 | HP P4500 — iSCSI NIC #1 (**not cabled** — verified 2026-08-29; the live VLAN 70 NIC is on Gi1/0/22) | 70 | access | — | Cabling deferred (D6) |
| Gi1/0/22 | stor01-iscsi2 | HP P4500 — iSCSI NIC #2 (cabled, CAT6 2026-08-29, live with 10.70.70.10) | 70 | access | 10.70.70.10 | **Done** (see §3 Gi1/0/22 row) |
| Gi1/0/23 | prox01-iscsi | R640 Node 1 — iSCSI NIC | 70 | access | 10.70.70.20 | Assign VLAN 70 |
| Gi1/0/24 | prox02-iscsi | R640 Node 2 — iSCSI NIC | 70 | access | 10.70.70.21 | Assign VLAN 70 |
| Gi1/0/25 | prox03-iscsi | R640 Node 3 — iSCSI NIC | 70 | access | 10.70.70.22 | Assign VLAN 70 |

---

## 5. Port Table — Future (Arriving 4–8 Weeks)

| Port | Hostname | Description | VLAN | Mode | IP |
|------|----------|-------------|------|------|----|
| Gi1/0/14 | prox04.lt | Dell R740 #1 — Proxmox NIC | 60 | access | 10.60.60.13 |
| Gi1/0/15 | prox05.lv | Dell R740 #2 — Proxmox NIC | 60 | access | 10.60.60.14 |
| Gi1/0/16 | prox06.ee | Dell R740 #3 — Proxmox NIC | 60 | access | 10.60.60.15 |
| Gi1/0/17 | pbs02 | Dell R740 PBS — backup NIC | 85 | access | 10.85.85.11 |
| Gi1/0/18 | pbs-jol01 | Dell R740 Journey of Life PBS | 90 | access | 10.90.90.10 |
| Gi1/0/26 | — | Dell R740 #1 — iSCSI NIC | 70 | access | 10.70.70.30 |
| Gi1/0/27 | — | Dell R740 #2 — iSCSI NIC | 70 | access | 10.70.70.31 |
| Gi1/0/28 | — | Dell R740 #3 — iSCSI NIC | 70 | access | 10.70.70.32 |
| Gi1/0/29 | — | Dell R740 PBS — replication NIC | 85 | access | 10.85.85.12 |
| Gi1/0/30 | — | Dell R740 JOL PBS — offsite NIC | 90 | access | 10.90.90.11 |
| Gi1/0/43 | idrac-r740-lt1 | Dell R740 #1 — iDRAC | 10 | access | 10.10.10.21 |
| Gi1/0/44 | idrac-r740-lv1 | Dell R740 #2 — iDRAC | 10 | access | 10.10.10.22 |
| Gi1/0/45 | idrac-r740-ee1 | Dell R740 #3 — iDRAC | 10 | access | 10.10.10.23 |
| Gi1/0/46 | idrac-pbs01 | Dell R740 PBS — iDRAC | 10 | access | 10.10.10.24 |

---

## 6. Port Table — Spare / Unused

| Ports | Status |
|-------|--------|
| Gi1/0/1 | Shutdown — reserved future LAG (was old MikroTik trunk, link down) |
| Gi1/0/3 | Shutdown APPLIED + saved 2026-12-05 (empty since re-patch; mispatch landing spot — see §2 Notes) |
| Gi1/0/4 | Shutdown APPLIED + saved 2026-12-05 (empty since re-patch; mispatch landing spot — see §2 Notes) |
| Gi1/0/9 | Shutdown — spare (Gi1/0/7 and Gi1/0/8 promoted to **Active** for pve-prod-hv02 on 2026-11-30 — see §2) |
| Gi1/0/14 – Gi1/0/18 | Shutdown — future R740 (arriving 4–8 wks) |
| Gi1/0/26 – Gi1/0/39 | Shutdown — future/unused |
| Gi1/0/43 – Gi1/0/46 | Shutdown — future iDRAC (R740) |
| Te1/0/1, Te1/0/2 | Spare 10G uplinks |

---

## 7. Ports — HP P4500 (Identified, Link Down)

During the 2026-07-31 audit, Gi1/0/19 and Gi1/0/20 were confirmed as HP P4500
PBS management NICs (not "unknown devices"). They are configured on VLAN 10
but have no link (device not yet cabled or powered).

| Port | Hostname | Description | VLAN | Status |
|------|----------|-------------|------|--------|
| Gi1/0/19 | stor01-mgmt | HP P4500 PBS mgmt NIC 0 | 10 | Configured, link down |
| Gi1/0/20 | stor01-mgmt | HP P4500 PBS mgmt NIC 1 | 10 | Configured, link down |

> **Note**: The original port table listed these as "unknown devices". Physical
> audit confirmed they are labelled HP P4500 connections. No incident action required.

---

## 8. Open Decisions (Blocking Configuration)

| # | Question | Impact | Decision Owner |
|---|----------|--------|----------------|
| D1 | ~~Is pve-prod-hv01 migrating from 192.168.80.0/24 to VLAN 60 (10.60.60.20)?~~ | **DONE** — vmbr0 migrated 2026-07-31 | jol-admin |
| D2 | ~~Will a second NIC be added?~~ | **RESOLVED** — second NIC (nic0) exists onboard, cabled to Gi1/0/6, available as spare | jol-admin |
| D3 | Is there a separate physical MCP server (GA-AX370) distinct from pve-prod-hv01? | Original table listed "mcp01" on Gi1/0/5 as bare-metal. Repo says MCP is a VM (VMID 101). | jol-admin |
| D4 | ~~Is "rag01" on Gi1/0/7 a NEW bare-metal machine, or confusion with rag-prod-lt01 (VM)?~~ | **RESOLVED 2026-11-30** — Gi1/0/7 is pve-prod-hv02 management (VLAN 60 access, 10.60.60.21); the "rag01 bare-metal on Gi1/0/7" was a phantom. rag-prod-lt01 remains a VM (VMID 100) on pve-prod-hv01. | jol-admin |
| D5 | ~~Where does marketplace (market01.lt) connect?~~ | **RESOLVED** — Gi1/0/6 device was pve-prod-hv01 nic0 (MAC 1C:1B:0D:9F:4E:A6), not market01. market01.lt location TBD. | jol-admin |
| D6 | HP P4500 PBS backup traffic: separate NIC on VLAN 85, or via mgmt NIC (VLAN 10)? | Affects port assignment and backup network isolation. | jol-admin |

---

## 9. Corrected Hostname Registry

### Production (Confirmed in Repository)

| Hostname | IP | VLAN | Role | Hardware | Site |
|----------|----|------|------|----------|------|
| llm-prod-lt01 | ~~10.30.30.10~~ **RETIRED** | 30 | **DELETED 2026-12-06** — bare-metal Ollama host; unreachable from the workstation ("No route to host") and 100 % packet loss with no ARP entry from pve-prod-hv02. Chassis and RAM repurposed as pve-prod-hv02; N2048 Gi1/0/4 SHUT + saved. PBS `ns/jol-llm/host/llm-prod-lt01` **RETAINED** on pbs01 (11 snapshots, newest 2026-11-10) but **UNRECOVERABLE** — the client-side encryption key is lost, see `docs/compliance/erasure-log.md` | bare-metal (2026-08 rebuild: Ryzen 9 3950X, 1 TB M.2 NVMe, headless) | — |
| pve-prod-hv01 | ~~10.60.60.20~~ **RETIRED** | 60 | **DELETED** — decommissioned 2026-12-03 (chassis reinstalled as pve-prod-hv03); host and VMIDs 100/101/102 deleted, confirmed gone 2026-12-06. PBS ns `jol-hv01` **RETAINED** on pbs01: `vm/100` + `vm/101` + `vm/102` + `host/pve-prod-hv01`, 9 snapshots each, newest 2026-11-10 (re-verified read-only 2026-12-06) | GA-AX370, Ryzen 7 3700X | On-site |
| pve-prod-hv02 | 10.60.60.21 | 60 | Proxmox VE 9.3.1 hypervisor (version deviation vs baseline 9.2 still open; **ext4 deviation CLOSED 2026-12-01T22:15:29Z — now ZFS `rpool` RAID1 + `vmdata`**, `vmdata` unencrypted) | ROG Crosshair VIII Hero, Ryzen 9 3950X | On-site |
| pve-prod-hv03 | 10.60.60.22 | 60 | Proxmox VE 9.3.1 hypervisor — **JolArca Marketplace dedicated** (single controller; guests VLAN 50; PVE 9.3.1 deviation) | GA-AX370, Ryzen 7 3700X (former hv01 chassis) | On-site |
| rag-prod-lt01 | ~~10.40.40.10~~ **RETIRED** | 40 | **DELETED 2026-12-06** — VM 100 on pve-prod-hv01; source destroyed. Backups **RETAINED** on pbs01 (`ns/jol-hv01/vm/100`, 9 snapshots, newest 2026-11-10) | Virtual (pve-prod-hv01) | — |
| mcp-prod-lt01 | ~~10.40.40.11~~ **RETIRED** | 40 | **DELETED 2026-12-06** — VM 101 on pve-prod-hv01; source destroyed. Backups **RETAINED** on pbs01 (`ns/jol-hv01/vm/101`, 9 snapshots, newest 2026-11-10) — ⚠ **sole surviving copy of the SOC 2 CC7.2 MCP `audit.jsonl`** | Virtual (pve-prod-hv01) | — |
| her-prod-lt01 | ~~10.40.40.12~~ **RETIRED** | 40 | **DELETED 2026-12-06** — VM 102 on pve-prod-hv01; source destroyed. Backups **RETAINED** on pbs01 (`ns/jol-hv01/vm/102`, 9 snapshots, newest 2026-11-10) — ⚠ **possible GDPR Art. 9 data; Art. 17 determination OWED** | Virtual (pve-prod-hv01) | — |

### Infrastructure

| Hostname | IP | VLAN | Role | Site |
|----------|----|------|------|------|
| sw01-mgmt | 10.10.10.2 | 10 | Dell N2048 switch management | On-site |
| admin01 | 10.10.10.50 | 10 | Ubuntu admin workstation | On-site |
| stor01-mgmt | 10.10.10.30 | 10 | HP P4500 management NIC | On-site |
| stor01-iscsi1 | 10.70.70.10 | 70 | HP P4500 iSCSI target #1 | On-site |
| stor01-iscsi2 | 10.70.70.11 | 70 | HP P4500 iSCSI target #2 | On-site |
| idrac-prox01 | 10.10.10.11 | 10 | R640 Node 1 iDRAC | On-site |
| idrac-prox02 | 10.10.10.12 | 10 | R640 Node 2 iDRAC | On-site |
| idrac-prox03 | 10.10.10.13 | 10 | R640 Node 3 iDRAC | On-site |
| idrac-r740-lt1 | 10.10.10.21 | 10 | R740 #1 iDRAC | Lithuania |
| idrac-r740-lv1 | 10.10.10.22 | 10 | R740 #2 iDRAC | Latvia |
| idrac-r740-ee1 | 10.10.10.23 | 10 | R740 #3 iDRAC | Estonia |
| idrac-pbs01 | 10.10.10.24 | 10 | R740 PBS iDRAC | On-site |

### Compute (Planned / Arriving)

| Hostname | IP | VLAN | Role | Site |
|----------|----|------|------|------|
| prox01 | 10.60.60.10 | 60 | R640 Node 1 Proxmox VE | On-site |
| prox02 | 10.60.60.11 | 60 | R640 Node 2 Proxmox VE | On-site |
| prox03 | 10.60.60.12 | 60 | R640 Node 3 Proxmox VE | On-site |
| prox04.lt | 10.60.60.13 | 60 | R740 #1 Proxmox VE | Lithuania |
| prox05.lv | 10.60.60.14 | 60 | R740 #2 Proxmox VE | Latvia |
| prox06.ee | 10.60.60.15 | 60 | R740 #3 Proxmox VE | Estonia |

### Backup / DR

| Hostname | IP | VLAN | Role | Site |
|----------|----|------|------|------|
| pbs01 | 10.10.10.30 | 10 | HP P4500 PBS Pilot (PBS 4.2) | On-site |
| pbs02 | 10.85.85.11 | 85 | R740 PBS (PBS 4.2) | On-site |
| pbs-jol01 | 10.90.90.10 | 90 | R740 Journey of Life PBS (offsite) | On-site |

### Marketplace (Planned)

| Hostname | IP | VLAN | Role | Site |
|----------|----|------|------|------|
| market01.lt | 10.50.50.10 | 50 | Marketplace (SABERTOOTH) | Lithuania |
| market01.lv | 10.50.50.11 | 50 | R740 #2 Marketplace VM | Latvia |
| market01.ee | 10.50.50.12 | 50 | R740 #3 Marketplace VM | Estonia |

---

## 10. Compliance & Security Notes

### Mandatory Before Any Port Configuration

| # | Action | Standard | Status |
|---|--------|----------|--------|
| 1 | Rotate HP P4500 management credentials (previously exposed in plaintext) | SOC 2 CC6.1, GDPR Art. 32, ISO 27001 A.10.1.2 | **PENDING** |
| 2 | Remove SNMP rw community "dellslaptazodis" from N2048 | SOC 2 CC6.1, ISO 27001 A.8.20 | **DONE** (2026-08-08, issue #26: rw community removed, replaced with read-only community; new value in secrets manager; admin password rotated same window) |
| 3 | Disable VLAN 1 as a data VLAN on all access ports | CIS Benchmark, NIST 800-53 AC-3 | **DONE** (all ports assigned to non-default VLANs) |
| 4 | Enable port-security (MAC sticky, max 1 MAC per access port) | ISO 27001 A.8.20 | **DONE** (globally enabled, per-port configured) |
| 5 | Enable 802.1X / NAC if supported by N2048 firmware | SOC 2 CC6.1 | Deferred (firmware limitation) |
| 6 | Configure spanning-tree BPDU guard on all access ports | Availability (SOC 2 A1.1) | **BLOCKED** (not available via CLI on 6.7.1.24) |
| 7 | Log all switch config changes to centralised logging | SOC 2 CC7.2, ISO 27001 A.8.15 | **PENDING** |

### Ongoing Controls

- **No credentials in documentation** — use secrets manager only.
- **All production changes** require: ticket → branch → review → CI → merge → deploy.
- **Port changes** to active production ports (Gi1/0/4, Gi1/0/5, Gi1/0/47, Gi1/0/48)
  require a formal change request (`.github/ISSUE_TEMPLATE/infra-change-request.yml`).
- **Unknown devices**: any unrecognised MAC on a production VLAN triggers incident
  response (`docs/runbooks/incident-response.md`).

---

## 11. Migration Notes (Current → Target)

### pve-prod-hv01 Network Migration — COMPLETED 2026-07-31 (HISTORICAL — host deleted 2026-12-06)

**Previous state** (decommissioned):
- vmbr0: 192.168.80.106/24 (flat management LAN, gateway 192.168.80.1)

**State at migration** (HISTORICAL — no longer current; the host no longer exists):
- vmbr0: 10.60.60.20/24 on VLAN 60 (gateway 10.60.60.1 via MikroTik) — bridge-ports nic1
- vmbr1: bridge-ports nic0 (VLAN 40 access, Gi1/0/6) — VM traffic, no host IP
- Admin access: SSH key-only via 10.60.60.20
- Gi1/0/5: UP, 1000 Full, VLAN 60, MAC 1C1B.0D9F.4EA8

**Completed steps**:
1. ✅ Gi1/0/5 configured as VLAN 60 access port on N2048.
2. ✅ MikroTik: VLAN 60 SVI, gateway 10.60.60.1 (verified reachable).
3. ✅ vmbr0 reconfigured to 10.60.60.20/24 (bridge-ports nic1).
4. ✅ Update Ansible inventory (`inventory/prod/hosts.yml`) — pbs01 added, ProxyJump removed.
5. ✅ Remove `ansible_ssh_common_args` ProxyJump for VMs (direct routing via MikroTik).
6. ⬜ Verify VM connectivity, backup jobs, monitoring.
7. ⬜ Update `/etc/hosts`, DNS records for migrated hosts.
8. ⬜ Decommission 192.168.80.0/24 once all devices migrated.

### HP P4500 Migration

**Current**: 192.168.80.x (management LAN).
**Target**: Management NIC → 10.10.10.30 (VLAN 10); iSCSI NICs → 10.70.70.10/11 (VLAN 70).

---

## 12. Corrections Applied (vs. Original Document, and vs. this document's own later rows)

| Issue | Original | Corrected | Reason |
|-------|----------|-----------|--------|
| Gi1/0/5 device | "MCP Server (GA-AX370) — mcp01, VLAN 40" | pve-prod-hv01, VLAN 60 | GA-AX370 IS the hypervisor; MCP is a VM on it |
| Gi1/0/5 IP | 10.40.40.10 (conflicts with rag-prod-lt01) | 10.60.60.20 | Hypervisor mgmt on Proxmox VLAN |
| Gi1/0/6 | Two conflicting assignments | **Unassigned pending D5** | Cannot verify physical device |
| Gi1/0/7 | "RAG Machine, Ubuntu 22, VLAN 30" | **Unassigned pending D4** | rag-prod-lt01 is a VM; Ubuntu 22 non-compliant |
| Gi1/0/10 | "Storage 10.70.70.10 VLAN 70" (recommended) | R640 Node 1 mgmt, VLAN 60 | Storage is on Gi1/0/21-22, not Gi1/0/10 |
| Gi1/0/47 | "Move to VLAN 20, 10.20.20.10" | Keep VLAN 10, 10.10.10.50 | Admin workstation manages VLAN 10 devices |
| Proxmox MGMT section | Two-NIC config (I211 + Killer E2500) | **Restored** — two NICs confirmed (nic0 + nic1) | Physical audit 2026-07-31 confirmed dual NIC |
| admin01 IP | 10.10.10.50 AND 10.20.20.10 (contradictory) | 10.10.10.50 | Consistent with hostname registry |
| Gi1/0/10 IP | Same IP as Gi1/0/11 (10.60.60.10 on both ports) | — (spare/failover, bond candidate) | Duplicate IP on two ports of one host causes MAC-flapping; address via bond only |
| mcp01 IP | 10.40.40.10 | 10.40.40.11 (mcp-prod-lt01) | 10.40.40.10 = rag-prod-lt01 |
| Credentials | "Administrator / lexx.lexx." in table | **REMOVED** | SOC 2 CC6.1, GDPR Art. 32 violation |
| 10.40.10.10 | Proxmox MGMT IP | **Removed** | Matches no VLAN scheme |
| hv02 `nicN` labels on Gi1/0/7 + Gi1/0/8 (**2026-12-06**, vs. this document's own 2026-11-30 rows) | Gi1/0/7 = `nic1` (Intel `…b1:c4`), Gi1/0/8 = `nic0` (Realtek `…b1:c5`) | Gi1/0/7 = **`nic0`** (Intel `igb` `…b1:c4`), Gi1/0/8 = **`nic1`** (Realtek `r8169` `…b1:c5`) | The 2026-12-01T22:15:29Z reinstall re-rolled the installer's MAC→name `.link` files. **MAC↔port mapping unchanged** — only the name strings moved. Verified by SSH 2026-12-06 (`ethtool -i`, `bridge-ports`, kernel rename chain) |
| hv02 "runs on **ext4**" deviation (**2026-12-06**) | ext4 root, deviation vs. fleet baseline 9.2 / ZFS | **CLOSED** — ZFS `rpool` RAID1 root + `vmdata`; PVE-version half (9.3.1 vs 9.2) still open; new `vmdata encryption=off` deviation opened | Same reinstall. `findmnt` / `/proc/cmdline` / `zpool status -x` / empty `pvs`+`vgs`+`lvs` all re-read 2026-12-06 |
| hv02 VID-40 runtime-capture interface (**2026-12-06**) | "frames captured inbound on `nic0`" | "captured on the **Realtek `…b1:c5`** port (now named `nic1`)" | The capture was always on the trunk port; only its name changed. Citing the MAC makes the sentence survive the next reinstall |

---

## Appendix: Dell N2048 Configuration Commands (Reference)

```
! === VLAN Creation ===
configure
vlan 10
name MGMT
vlan 20
name WORKSTATIONS
vlan 30
name GPU-LLM
vlan 40
name AI-SERVICES
vlan 50
name MARKETPLACE
vlan 60
name PROXMOX
vlan 70
name ISCSI
vlan 85
name PBS-BACKUP
vlan 90
name OFFSITE-DR
exit

! === Access Port Template ===
interface gigabitethernet 1/0/PORT
switchport mode access
switchport access vlan VLAN_ID
spanning-tree bpduguard enable
switchport port-security
switchport port-security maximum 1
switchport port-security violation shutdown
description "HOSTNAME - ROLE"
exit

! === Trunk Port (MikroTik) ===
interface gigabitethernet 1/0/48
switchport mode trunk
switchport trunk allowed vlan 10,20,30,40,50,60,70,85,90
description "MikroTik RB5009 - ALL VLANs"
exit

! === Shutdown Unknown Devices ===
interface gigabitethernet 1/0/19
shutdown
description "INCIDENT - unknown device VLAN 1"
exit
interface gigabitethernet 1/0/20
shutdown
description "INCIDENT - unknown MAC 246E.96CB.FFCD"
exit

! === Disable VLAN 1 on access ports ===
! (Applied per-port via 'switchport access vlan X' above)
! Ensure no port remains in VLAN 1 by default
```

> **Note**: Commands are reference only. Apply via change-control process.
> Test in maintenance window. Never configure production ports without an
> approved change request.
