# Dell N2048 — Corrected Port Table & Hostname Registry

> **Source of truth alignment**: This document is reconciled against
> `inventory/prod/hosts.yml`, `docs/servers/*.md`, and `docs/architecture/network-topology.md`.
>
> **Compliance**: SOC 2 Type II / GDPR (EU 2016/679) / ISO 27001:2022
>
> **Last verified**: 2026-07-31 (post-configuration audit); Gi1/0/9 stanza re-read 2026-12-24 after the description rename (issue #298)
>
> **Updated 2026-11-30**: Gi1/0/7 + Gi1/0/8 commissioned for pve-prod-hv02 (issue #170); D4 resolved.
>
> **Updated 2026-12-14**: Gi1/0/47 re-homed admin01/10.10.10.50 (retired) → operator workstation/10.10.10.51 (issue #246).
>
> **Updated 2026-12-16**: Gi1/0/9 promoted spare → Active — church Terraform control host `terraform.jol.lan` (10.60.60.33), access VLAN 60 (issue #253).
>
> **Updated 2026-12-23**: pve-prod-hv02 interface labels corrected **by MAC** (the `nic0`/`nic1` names here were inverted relative to the live host), and VLAN **41** recorded as in use on the Gi1/0/8 guest trunk. Evidence and follow-up: `custos-arcae-control/docs/change-plans/20261223-n2048-vlan40-broadcast-drop.md`; see the §12 rows dated 2026-12-23. Change request: `TODO(network-owners): <issue number>`.
>
> **Updated 2026-12-24**: serial-console read of `Gi1/0/8` and `Gi1/0/48` **confirms VLAN 41 on the guest trunk** (`switchport trunk allowed vlan 30,40-41`) and resolves the port identity by interface description. `show vlan id 40`/`41` and `show interfaces trunk` then confirm **both** `Gi1/0/8` and `Gi1/0/48` are Static members of VLAN 40 and 41 and both are STP-forwarding, and no storm-control profile exists — so the switch **configuration is correct and symmetric and does not explain the broadcast-ARP drop**. **Diagnosis confirmed, remediation NOT EFFECTIVE (2026-12-24):** the drop is stale per-VID broadcast-to-CPU membership in the **RB5009** (router) Marvell-88E6393X chip, not the N2048 — the switch config is correct and symmetric and **no switch change was made or is needed**. Removing/re-adding the `bridge1` VLAN rows for VID 40/41 restored replies only transiently; **the repair did not durably hold and was never independently confirmed.** The supporting router-side `DC` (DYNAMIC + COMPLETE) flag is **retracted as evidence** — it proves the *router-initiated* direction, which was never broken; only a *guest-initiated* test counts, and that still fails. The fix is a **router write** requiring its own change plan and a maintenance window. The hv02 guest static pins remain installed pending removal. `Gi1/0/1` was resolved as `shutdown` (lead closed), and the same read exposed a **host-identity error**: `Gi1/0/5`/`Gi1/0/6` are attributed to the decommissioned pve-prod-hv01 in §2 while the device and hv03's own MAC both say pve-prod-hv03, with the guest trunk in **VLAN 50**, not 40. See §12 rows dated 2026-12-24 and `custos-arcae-control/docs/change-plans/20261223-n2048-vlan40-broadcast-drop.md`.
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
| Gi1/0/5 | pve-prod-hv01 | Proxmox VE 9.2 hypervisor (GA-AX370, nic1) | 60 | access | 10.60.60.20 | **Active** (vmbr0 migrated 2026-07-31) |
| Gi1/0/6 | pve-prod-hv01 (nic0) | Proxmox VM traffic (Killer E2500) → vmbr1 | 40 | access | — | **Active** (2026-08-08: VLAN 50 drift corrected to 40; VMs reachable — see Notes on Gi1/0/6) |
| Gi1/0/7 | pve-prod-hv02 (live name **`nic0`**; recorded here as `nic1` until 2026-12-23) | Proxmox VE 9.3.1 hypervisor — vmbr0 management (Intel I211-AT, **MAC `24:4b:fe:55:b1:c4`**, driver `igb`) | 60 | access | 10.60.60.21 | **Active** (2026-11-30: converted off installer fallback 192.168.100.2. **2026-12-23**: interface label corrected by MAC — identify this port by `24:4b:fe:55:b1:c4`, never by a `nicN` name) |
| Gi1/0/8 | pve-prod-hv02 (live name **`nic1`**; recorded here as `nic0` until 2026-12-23) | Proxmox VM traffic (Realtek 2.5 GbE, **MAC `24:4b:fe:55:b1:c5`**, driver `r8169`) → vmbr1 | 30,40,**41** | trunk | — | **Active** (2026-11-30: scoped from UNUSED allow-all to trunk allowed vlan 30,40, port-security removed, saved. **2026-12-23**: VLAN 41 observed in use — host `bridge-vids 30 40 41`, guests 312-314 PVID 41 reaching `10.41.41.1`, RB5009 `vlan41 ;;; JolArca-AI-hv02`; the **switch-side list is now CONFIRMED on the serial console (2026-12-24)**: `switchport trunk allowed vlan 30,40-41` — VLAN 41 is present on the device, so this is fact, not inference. `Gi1/0/8` has no `switchport general allowed vlan add … tagged` line while `Gi1/0/48` does, **but this difference was disproven as the cause**: `show vlan id 40`/`41` list both ports as Static members of both VLANs and `show interfaces trunk` shows both participating **and STP-forwarding** 40-41. Interface label corrected by MAC; port identity confirmed by the device description `TRUNK-PVE-PROD-HV02-GUESTS`) |
| Gi1/0/9 | terraform.jol.lan (`enp3s0`) | Church Terraform/Ansible control host — VLAN 60 mgmt (Realtek RTL8111/8168 `f4:6d:04:57:51:71`) | 60 | access | 10.60.60.33 | **Active** (2026-12-16: promoted from spare — see Notes on Gi1/0/9; #253) |
| Gi1/0/47 | workstation (`ubuntu`) | Operator workstation — VLAN 10 mgmt NIC `enp9s0` (`04:d9:f5:c8:ba:35`), NM profile `vlan10-mgmt`; was admin01/10.10.10.50 (retired) | 10 | access | 10.10.10.51 | **Active** (2026-12-14: re-homed per Option A — see Notes on Gi1/0/47) |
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

### Notes on Gi1/0/5 (pve-prod-hv01)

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

### Notes on Gi1/0/6 (pve-prod-hv01 nic0 — vmbr1)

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
- **NIC mapping** (MAC→port verified 2026-11-30 by bridge-MAC comparison; **`nicN` labels corrected 2026-12-23** from live `ip -br link`, `/sys/class/net/*/address` and `ethtool -i`). The MAC→port binding below stands; the interface names in the original entry were **swapped** (predictable-name change after the reinstall). Resolve hv02 interfaces by MAC, never by name.
  - MAC `24:4b:fe:55:b1:c4` (Intel I211-AT, `igb`) = live **`nic0`** → Gi1/0/7, VLAN 60 — vmbr0 management (10.60.60.21/24)
  - MAC `24:4b:fe:55:b1:c5` (Realtek 2.5 GbE, `r8169`) = live **`nic1`** → Gi1/0/8, trunk 30,40,(41 unconfirmed) — vmbr1 VM traffic, no host IP
  - Live proof: `/sys/class/net/vmbr1/brif/` contains `nic1`; `/etc/network/interfaces` has `auto vmbr0 → bridge-ports nic0` and `auto vmbr1 → bridge-ports nic1`; `bridge vlan show` gives `nic1` tagged 30/40/41 and `nic0` PVID 1 only.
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
- **Verification gates** (authoritative, 2026-11-30): `show running-config interface
  gigabitethernet 1/0/8` → description + `switchport mode trunk` + `switchport
  trunk allowed vlan 30,40` + **no port-security lines**; `show interfaces status`
  VLAN column → `(1),30,40` (`(1)` = platform native/untagged, present on every
  fleet trunk, harmless as no guest attaches untagged and VLAN 1 has no SVI).
  Runtime: VID-40 gateway-originated frames captured inbound on the guest trunk
  NIC (live name **`nic1`**, Realtek `24:4b:fe:55:b1:c5` — the original entry said
  `nic0`, which is the management NIC) prove router→host forwarding.
- **2026-12-24 console re-read**: `show running-config interface gigabitethernet
  1/0/8` now returns `switchport trunk allowed vlan 30,40-41` (41 added since
  2026-11-30, undocumented until now), still `switchport mode trunk`, still no
  port-security, and **no `switchport general allowed vlan` line**.
  `Gi1/0/48` returns both `switchport general allowed vlan add
  10,20,30,40-41,50,60,70,85,90 tagged` **and** `switchport trunk allowed vlan
  10,20,30,40-41,50,60,70,85,90`.
- **⚠ Gate still OPEN, and now known to be a defect**: the "guest→gateway
  datapath pending first tagged workload" question is answered **negatively**.
  Guest 316 (VMID 316, `10.40.40.72`) is the first tagged workload; dual `tcpdump`
  shows its broadcast `who-has 10.40.40.1` egressing `nic1` correctly tagged
  `vlan 40` with **no ARP reply returning**. All 15 hv02 guests therefore run on a
  static `nud permanent` gateway entry (`gw-arp.service` on 301-314,
  `jol-gw-fix.service` on 316), none of which is declared in netplan, cloud-init or
  any repo. The N2048 switch config is correct and symmetric; the drop is in the **RB5009** Marvell-88E6393X chip (the router's config rows audit clean, but its per-VID broadcast-to-CPU membership is stale). Repair tracked in
  `custos-arcae-control` plan `20261223-n2048-vlan40-broadcast-drop`.
- **Why port-security was removed**: a trunk carries a dynamic MAC set; sticky
  `maximum 1 / violation shutdown` would err-disable the whole port on the first
  guest MAC, dropping every VM. Compensating controls are VLAN segmentation,
  MikroTik inter-VLAN firewall, host pve-firewall and key-only SSH.
- **Deviation**: this host runs PVE **9.3.1** on **ext4**, vs the fleet baseline
  9.2 / ZFS — recorded in `docs/servers/pve-prod-hv02.md` and issue #170. Kept
  standalone (not clustered) pending signed segregation risk acceptance + RAM upgrade.
- **CLI traps on this device**: `configure terminal` is rejected from the `>`
  user-EXEC prompt (must `enable` to `#` first); multi-line paste silently no-ops
  unless the prompt shows `(config-if-Gi1/0/8)`; `show mac-address-table` is not a
  recognised verb — use the router `/interface bridge host print where vid=<n>`.

### Notes on Gi1/0/9 (terraform.jol.lan — church control host)

- **Promoted 2026-12-16 (issue #253)** from §6 spare to an access VLAN 60 management
  port for the church Terraform/Ansible control host `terraform.jol.lan` (10.60.60.33).
  Wired: laptop `enp3s0` (Realtek RTL8111/8168, MAC `f4:6d:04:57:51:71`) → Gi1/0/9.
- **Applied over the serial console** (10.10.10.2 unreachable): `description
  "TERRAFORM-X509-mgmt-VLAN60"`, `switchport mode access`, `switchport access vlan 60`,
  `no switchport port-security`, `no shutdown`; saved via `end` → `copy running-config
  startup-config` at privileged EXEC (the copy is rejected at `(config)#`).
- **Verification**: `show running-config interface gigabitethernet 1/0/9` → access vlan 60
  + `no shutdown` + no port-security; workstation `ping 10.60.60.33` 7/7 replies; SSH
  key-only proven (`ssh -o BatchMode=yes jol@10.60.60.33`). Host key
  SHA256:OSoYpijrl1eAk8JQruCmX0thLIUqCKBc/pwo6LGb4jM.
- **Port-security removed** deliberately (single host; key-only SSH + MikroTik inter-VLAN
  firewall are the controls). Re-arm `maximum 1 / violation shutdown` after the laptop MAC
  is learned if a MAC-lock is desired.
- **2026-12-19 corrections (issue #253).** (1) *NIC name erratum*: the wired Realtek boots as
  **`enp3s0`**, not `enp4s0` as first recorded here — verified from live `ip -br link` and
  `/etc/netplan/50-cloud-init.yaml` (netplan is name-matched to `enp3s0`; live address
  `10.60.60.33/24` confirms). The switch binding is by MAC `f4:6d:04:57:51:71` + access VLAN 60,
  so the Gi1/0/9 port configuration is **unaffected**; only the host-side interface label was wrong.
  (2) *Wi-Fi removed at hardware level*: the Qualcomm Atheros wireless card was **physically
  removed** from the laptop. Measured: `ip -br link` shows only `lo`+`enp3s0`, `NO_WIRELESS_INTERFACE`,
  `rfkill` empty, single default route via `enp3s0`. This is the strongest form of the
  second-default-route segregation control and supersedes the rfkill/blacklist software-disable plan.
- **2026-12-23 model erratum (issue #296).** The chassis is an **ASUS K53SJ**, not the X509 first recorded here (and in ADR-010/ADR-011): the host's own DMI reports `product_name`/`board_name` = `K53SJ` (read-only read-back 2026-12-23, operator-confirmed; chassis serial `B6N0AS06949922A` recorded in `docs/servers/terraform-jol-lan.md`, issue #294). The port configuration is **unaffected** — the binding is by MAC + access VLAN 60. The applied switch description string `TERRAFORM-X509-mgmt-VLAN60` above is a literal N2048 config value and is quoted verbatim; renaming it is a switch-side operation.
- **2026-12-24 description rename (issue #298).** The Gi1/0/9 switch description was renamed at the console from `TERRAFORM-X509-mgmt-VLAN60` to `TERRAFORM-K53SJ-mgmt-VLAN60` for chassis-model parity (the host's DMI reports K53SJ — issues #294/#296). Description-only change: the binding is by MAC `f4:6d:04:57:51:71` + access VLAN 60, and the post-save read-back showed `description "TERRAFORM-K53SJ-mgmt-VLAN60"`, `switchport access vlan 60` unchanged, link Up / access / VLAN 60 (evidence `.staging/n2048-rename-readback-20261224.txt`). The 2026-12-16 applied-commands bullet above is kept verbatim as the historical provisioning record.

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

### Notes on Gi1/0/47 (operator workstation — was admin01)

- **Re-homed 2026-12-14 (issue #246)**: the port now carries the operator
  workstation's VLAN 10 management NIC `enp9s0` (MAC `04:d9:f5:c8:ba:35`,
  `UP`/`LOWER_UP`, 1000 Mb/s) at static `10.10.10.51/24` — NetworkManager
  profile `vlan10-mgmt`, no gateway, no auto-DNS, `never-default` (committed
  2026-12-13 as `e744ae5`). This is the "Option A" prescribed in
  `CHANGELOG.md` 2026-10-22T14:05Z and `docs/runbooks/pbs01-admin-ssh-access.md`:
  place an admin host *inside* VLAN 10 on admin01's already-`access vlan 10`
  port, so pbs01 is reachable on-link with no firewall change.
- **Verified on-link (2026-12-14)**: `ip route get 10.10.10.30` → `dev enp9s0
  src 10.10.10.51`; `ip neigh` → pbs01 `10.10.10.30` REACHABLE
  (`10:60:4b:b1:74:36`). Same-switch workstation↔pbs01 ARP is clean because no
  gateway is configured on this NIC (avoids the N2048 VLAN-10 ARP-flooding bug
  that affects trunk-crossing paths).
- **admin01 retired**: `10.10.10.50` is offline (100 % ICMP loss, ARP
  INCOMPLETE, 2026-12-14) — consistent with ADR-008 ("admin01 no longer answers
  ICMP or TCP"). Its former chrony-peer role on pbs01 was retired 2026-10-22
  (ADR-008 §Still-open item 4, CLOSED), so reassigning the port does not degrade
  pbs01 NTP; `.51` was chosen over `.50` deliberately for that reason.
- **Hostname**: the workstation's static hostname is `ubuntu`; it has **no
  ratified fleet hostname** — one is not invented here (tracked follow-up).
- **⚠ Switch-side UNVERIFIED**: Gi1/0/47 `port-security` sticky-MAC state was
  NOT read back — the N2048 CLI credential is a known gap
  (`vlan-audit-2026-08-29.md` F2). Traffic flows on-link, so the port is not
  err-disabled, but `show running-config interface gi1/0/47` (confirm the sticky
  MAC re-learned to `04d9.f5c8.ba35` and the description updated) is
  outstanding. Port changes to this active production port require a change
  request (§10).

---

## 3. Port Table — Ready (Cabled, Configuration Pending)

| Port | Hostname | Description | VLAN | Mode | IP | Status |
|------|----------|-------------|------|------|----|--------|
| Gi1/0/2 | — | Work PC #1 (ROG VIII Hero) | 20 | access | DHCP / 10.20.20.x | Ready |
| Gi1/0/3 | — | Work PC #2 (ROG VIII Hero) | 20 | access | DHCP / 10.20.20.x | Ready |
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
| Gi1/0/1 | Shutdown — reserved future LAG (was old MikroTik trunk, link down). **Confirmed 2026-12-24**: `shutdown`, Link State Disable. Listed in `show vlan id 40`/`41` only because it is an allow-all trunk `(1),2-4093` — see §12 |
| Gi1/0/9 | Promoted to **Active** 2026-12-16 — church Terraform control host `terraform.jol.lan` (see §2 / Notes on Gi1/0/9) |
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
| pve-prod-hv01 | 10.60.60.20 | 60 | Proxmox VE 9.2 hypervisor | GA-AX370, Ryzen 7 3700X | On-site |
| pve-prod-hv02 | 10.60.60.21 | 60 | Proxmox VE 9.3.1 hypervisor (deviation vs baseline 9.2; ext4 not ZFS) | ROG Crosshair VIII Hero, Ryzen 9 3950X | On-site |
| rag-prod-lt01 | 10.40.40.10 | 40 | RAG / vector DB (VM 100) | Virtual (pve-prod-hv01) | On-site |
| mcp-prod-lt01 | 10.40.40.11 | 40 | MCP server (VM 101) | Virtual (pve-prod-hv01) | On-site |
| her-prod-lt01 | 10.40.40.12 | 40 | Hermes agent (VM 102) | Virtual (pve-prod-hv01) | On-site |

### Infrastructure

| Hostname | IP | VLAN | Role | Site |
|----------|----|------|------|------|
| sw01-mgmt | 10.10.10.2 | 10 | Dell N2048 switch management | On-site |
| admin01 | ~~10.10.10.50~~ **RETIRED** | 10 | Ubuntu admin workstation — offline 2026-12-14 (100 % ICMP loss, ARP INCOMPLETE); its Gi1/0/47 port re-homed to the operator workstation at 10.10.10.51 | — |
| workstation (`ubuntu`) | 10.10.10.51 | 10 | Operator workstation — VLAN 10 mgmt NIC `enp9s0` (`04:d9:f5:c8:ba:35`), NM profile `vlan10-mgmt`; legitimate pbs01 admin-SSH source (ADR-008) | On-site |
| terraform.jol.lan | 10.60.60.33 | 60 | Church Terraform/Ansible control host (ASUS K53SJ laptop, `enp3s0`, LUKS, key-only SSH, Wi-Fi card physically removed); N2048 Gi1/0/9; ADR-010/ADR-011 | On-site |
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

## 12. Corrections Applied (vs. Original Document)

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
| Gi1/0/47 (2026-12-14) | admin01 / 10.10.10.50 | Operator workstation (`ubuntu`) / 10.10.10.51 | admin01 retired (offline); workstation `enp9s0` re-homed to this access-VLAN-10 port per Option A (CHANGELOG 2026-10-22T14:05Z, `pbs01-admin-ssh-access.md`); issue #246 |
| Gi1/0/10 IP | Same IP as Gi1/0/11 (10.60.60.10 on both ports) | — (spare/failover, bond candidate) | Duplicate IP on two ports of one host causes MAC-flapping; address via bond only |
| mcp01 IP | 10.40.40.10 | 10.40.40.11 (mcp-prod-lt01) | 10.40.40.10 = rag-prod-lt01 |
| Credentials | "Administrator / lexx.lexx." in table | **REMOVED** | SOC 2 CC6.1, GDPR Art. 32 violation |
| 10.40.10.10 | Proxmox MGMT IP | **Removed** | Matches no VLAN scheme |
| Gi1/0/7 / Gi1/0/8 interface names (2026-12-23) | Intel `…b1:c4` = `nic1`; Realtek `…b1:c5` = `nic0` | Intel `…b1:c4` = **`nic0`**; Realtek `…b1:c5` = **`nic1`** | Live `ip -br link` + `/sys/class/net/*/address` + `ethtool -i` on pve-prod-hv02. MAC→port binding unchanged, host labels inverted. Acting on the old labels targets the wrong physical NIC |
| Gi1/0/8 allowed VLANs (2026-12-23, confirmed 2026-12-24) | `30,40` | `30,40-41` **(confirmed on the device)** | Serial console `show running-config interface gigabitethernet 1/0/8`. Corroborated earlier from the host (`bridge-vids 30 40 41`, guests 312-314 PVID 41) and the router (`vlan41 ;;; JolArca-AI-hv02`). VLAN 41 was added to the port after the 2026-11-30 change without updating this table |
| Trunk registration asymmetry as cause (2026-12-24) | proposed candidate | **REFUTED — not the cause** | `show vlan id 40` and `show vlan id 41` each list `Gi1/0/1`, `Gi1/0/8`, `Gi1/0/48`, `Te1/0/2` as **Static** members; `show interfaces trunk` shows `Gi1/0/8` participating/forwarding `(1),30,40-41` and `Gi1/0/48` participating/forwarding `(1),10,20,30,40-41,50,60,70,85,90`; `show storm-control` reports only `802.3x Flow Control Mode: Enable`. Membership is symmetric and no suppression is configured, so the switch **config** cannot explain the drop |
| Gi1/0/1 VLAN membership (2026-12-24) | flagged as an unresolved discrepancy | **RESOLVED — lead closed, port is shut** | `show running-config interface gigabitethernet 1/0/1` returns `shutdown` + `description "RESERVED-future-LAG-uplink"` + `switchport mode trunk`; `show interfaces status` reports Link State **Disable**. So it is not a second path and cannot cause stale MAC learning. **Method note:** its appearance in `show vlan id 40`/`41` was weak evidence — `Gi1/0/1` and `Te1/0/2` are trunks with **no** `switchport trunk allowed vlan` statement, so they default to `(1),2-4093` and are listed under *every* VLAN regardless of link state. `show vlan id <n>` on this NOS conflates configured membership, link state and allow-all defaults and cannot by itself prove a forwarding path |
| Gi1/0/5 + Gi1/0/6 host identity (2026-12-24) | §2 attributes both ports to **pve-prod-hv01** (decommissioned), `Gi1/0/6` in **VLAN 40** | device says `PVE-PROD-HV03-Mgmt` (access 60, **Up**) and `TRUNK-PVE-PROD-HV03-GUESTS` (`(1),50`, **Up**) | `show interfaces status`. **Corroborated from the host side**: `10.60.60.22` (pve-prod-hv03) resolves to MAC `1c:1b:0d:9f:4e:a8` — the exact MAC §2 line 98 assigns to **pve-prod-hv01 nic1** on Gi1/0/5. So the table attributes the JolArca host's two uplinks to a retired machine and places its guest trunk in VLAN 40 when the device carries **VLAN 50**. ⚠ **§2 rows NOT rewritten here** — needs an owner ruling on whether hv01 and hv03 are one physical board re-purposed (both are GA-AX370-class) or two hosts with a re-patched cable (see the 2026-12-04 mispatch note on Gi1/0/4). Until resolved, do not use §2 to locate hv03 ports. **CONFIRMED DIRECTLY 2026-12-24 — the attribution error is proven, not inferred.** hv03 was reached and read at its own console: `hostname` returns **`pve-prod-hv03.jol.lan`**, `vmbr0` = `10.60.60.22/24`, and its link-local addresses are EUI-64 derived — `fe80::1e1b:dff:fe9f:4ea8` on `vmbr0` and `fe80::1e1b:dff:fe9f:4ea6` on `vmbr1` — so **both** NIC MACs the table assigns to pve-prod-hv01 (`…4e:a6` on Gi1/0/6, `…4e:a8` on Gi1/0/5) belong to **one** machine, hv03. Independently, hv02's neighbour table agrees (`10.60.60.22 lladdr 1c:1b:0d:9f:4e:a8`). **And the address §2 gives to hv01 is unassigned: `10.60.60.20` is `INCOMPLETE` from hv02 on the same VLAN 60 and 100 % ICMP loss from the workstation** — so these two rows do not describe a live second host. Remaining open question is narrower than before: whether `pve-prod-hv01` ever existed as a separate board or is the pre-rename identity of this same AX370. ⚠ **Also note the §2 label pattern repeats**: Gi1/0/6 is recorded as `nic0` but carries `…4e:a6` = hv03 **`vmbr1`**, so the nic0/nic1 inversion found on hv02 applies here too — identify these ports by MAC, never by `nicN` name |
| Gi1/0/20 link state (2026-12-24) | §3 records HP P4500 mgmt NIC 1 as "Configured, link down" | **Up**, access VLAN 10, 1000 FD | `show interfaces status`. Consistent with pbs01 (10.10.10.30) being reachable; §3 row is stale |
| hv03 guest population (2026-12-24) | not recorded in this table | **VMIDs 210-217 running on `bridge=vmbr1,tag=50`** (`market01`, `arka-edge01`, `arka-app01`, `arka-db01`, `arka-worker01`, `arka-ops01`, `arka-audit01`, `arka-admin01`, `10.50.50.10-.19`) plus templates **9001**, **9002** stopped | Read-only enumeration to test whether the hv02 gateway-ARP workaround extended to this host. **None of the eight carries a `PERMANENT` neighbour entry, a `gw-arp` / `jol-gw-fix` unit, or `jol-gw-fix.sh`** — so the workaround is confined to hv02. Backup coverage is also materially better here: `vzdump jolarca-hv03-nightly` is enabled for all eight VMIDs to `jolarca-pbs01`, whereas hv02 backs up only 301-303 and 312-314. Every hv03 guest declares `nameserver: 10.50.50.1` in its own `qm config` — the declarative DNS pattern that guest 316 lacks. Confirms Gi1/0/5-6 guest trunk is **VLAN 50**, matching the device and contradicting §2 |
| hv02 guest gateway reachability (2026-12-23) | assumed working | **broadcast ARP to the gateway fails from this trunk; all 15 guests (VMIDs 301-314, 316) carry a static `nud permanent` gateway entry** | Dual `tcpdump` on `tap316i0` + `nic1`: tagged VLAN 40 requests egress, no reply returns; reverse direction works. RB5009 audited clean (`arp=enabled` on vlan40/41, VID 40/41 tagged on `ether2`, `broadcast-flood=yes`, `/interface bridge filter` empty, `10.40.40.72 status=reachable`). ~~Defect localized to the N2048~~ **REFUTED 2026-12-24 — the N2048 was exonerated and never modified.** Root cause was inside the **RB5009**: stale per-VID broadcast-to-CPU membership in its Marvell-88E6393X switch chip. Proof chain: frames arrive at `ether2` correctly tagged 802.1Q VID 40 yet the router emits **zero ARP replies**; the `bridge1` VLAN rows for broken VID 40 and working VID 60 are **byte-identical**, so identical config with different behaviour excludes any configuration fault; and VLAN 50 (hv03) resolves ARP natively with no pin. Fixed by removing and re-adding the `bridge1` VLAN row for VID 40, then VID 41 — verified by observed `Reply 10.40.40.1 is-at d0:ea:11:4b:67:a0` and by router entries flipping to `DC` (DYNAMIC + COMPLETE) on vlan41. **Guest pins remain installed pending removal.** Plan:  `custos-arcae-control/docs/change-plans/20261223-n2048-vlan40-broadcast-drop.md` |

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
