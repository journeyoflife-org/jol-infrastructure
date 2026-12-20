# CHG-hv02-adr004-tenant-vlan — DRAFT ADR-004 amendment + four-joint VLAN carve-out to host the JolArca AI trio on hv02

- **Status**: **PARTIALLY APPLIED 2026-12-20 (joints 1–3 only).** The VLAN-41 network carve-out is live and read-back-verified: hv02 `bridge-vids 30 40 41` (runtime `bridge vlan show dev nic1` = 30/40/41, mgmt `vmbr0` intact); N2048 `vlan 41 JOLARCA-AI-hv02` created and tagged on **Gi1/0/8 + Gi1/0/48** (`show vlan id 41` verified, startup saved); RB5009 `vlan41` on **bridge1** (SVI `10.41.41.1/24`, tagged `ether2`) + one G-10 WAN-deny at forward-rule top. Pre-change `/export` + `/system backup` taken; a duplicate firewall rule from a re-run was removed. **Joint 4 (the JolArca clone) is NOT done and stays BLOCKED** until §4 is satisfied (signed jol-compliance risk acceptance; `vmdata` encryption + `ns/jolarca-hv02` + escrowed key + vzdump job #178; `ja-prod-*` naming + census'd marketplace VMIDs; ADR-011 reconciliation). No guest was created and no VLAN-41 guest exists yet, so end-to-end L2 forwarding across the trunk is NOT yet functionally proven (only config-verified). **Correction to §2/§3 as drafted:** the real router pattern is `/interface vlan … interface=bridge1` tagged on `ether2` (not `ether2`-native/`ether1` as first written), and inter-VLAN is already default-dropped by the existing forward rule `in-interface=bridge1 out-interface=bridge1`, so only the WAN-deny was added.
- **Severity**: **HIGH** — places a **PCI (marketplace)** tenant and a **third data controller** onto the church hypervisor's L2, on a pool that is **unencrypted and unbacked** today.
- **Ref**: ADR-004 (body is stale AWS 3-tier — this amendment supplies the on-prem VLAN register it lacks); ADR-009 (AWS retired); ADR-011 (church-only control plane — needs reconciliation); org→prefix mapping memory; placement doc `docs/architecture/hv02-tenant-placement-layout.md`; issues #178 #185 #214 **#260 (this change, tracking issue)**; `changes/CHG-hv02-coresidency-214.md`.

## 1. Why this exists (measured prerequisite, not opinion)
`pve-prod-hv02` `vmbr1 bridge-vids = 30 40` — **both are church segments** (30 = GPU-LLM, 40 = church AI services). There is **no marketplace/tenant-private tag on this host.** So cloning the JolArca trio today would attach them to **VLAN 40, the church L2** — exactly ADR-004's rejected "alternative C," and a PCI-on-Art.9-segment merge. A segregated tenant VLAN is therefore a **hard prerequisite**, not a nicety. `vmdata` encryption = off (measured), and there is **no PBS target / vzdump job** (#178) — so any marketplace guest here is also born unprotected.

## 2. Proposed ADR-004 amendment — the on-prem VLAN register (replaces the dead AWS text)
Fleet L2 register (ratified): `10`=backup-infra · `30`=church GPU-LLM · `40`=church AI-services · `50`=MARKETPLACE · `60`=PROXMOX-mgmt · `70`=iSCSI. Reserved per-tenant AI pairs pending amendment: **JolArca 31/41**, ViaVitae 32/42, Custos-Arcae 33/43. Subnet convention: VLAN N → `10.<N>.<N>.0/24`, gw `10.<N>.<N>.1`.

Allocation for the JolArca trio on hv02 — **SELECTED: V41** (owner decision 2026-12-20):
- **V41 (SELECTED)** — dedicated JolArca AI service VLAN **41** (`10.41.41.0/24`, gw `10.41.41.1`); LLM VLAN 31 reserved for a later inference guest. Clean identity separation, zero overlap with church VLANs, matches placement §3.
- **V50 (not selected)** — reuse the marketplace VLAN 50 on hv02; rejected because it spans the same tenant across two hosts' L2.

## 3. Four-joint change (all in ONE record; joint 4 only after joints 1–3 verified)
> Adding a tenant VLAN to hv02 is a four-joint path — each joint independently filters tagged frames, so a guest is "up but unreachable" if any is missed.

- **Joint 1 — hv02 host bridge** (RUNS ON: pve-prod-hv02, root): back up then edit `/etc/network/interfaces`, `vmbr1` stanza `bridge-vids 30 40` → `30 40 41` (or `... 50`). Then `ifreload -a` and read back `bridge vlan show` to prove the vid is present.
- **Joint 2 — N2048 trunk** (RUNS ON: Dell N2048, **serial console** — TextWare, 115200; 10.10.10.2 mgmt is a known credential gap): port `Gi1/0/8` (hv02 `nic1` guest uplink): `interface gi1/0/8` → `switchport trunk allowed vlan 30,40,41` (bare list form; the `only` keyword is display-only and rejected as input). `end`; `show running-config interface gi1/0/8` + `copy running-config startup-config`. **Read back the port's own running-config before trusting it.**
- **Joint 3 — MikroTik RB5009** (RUNS ON: mikrotik, ether1/gw 10.60.60.1): create the VLAN + SVI `10.41.41.1/24`; add an **inter-VLAN deny** firewall filter so 41 cannot reach 30/40/50/60 laterally; add a **per-tenant WAN-deny** forward rule for 41 (closes finding **G-10** — without it, segregation is L2-only and egress stays open).
- **Joint 4 — guest definition** (RUNS ON: pve-prod-hv02 root, AFTER 1–3): `qm set <vmid> --net0 virtio,bridge=vmbr1,tag=41,ipconfig0=ip=10.41.41.<x>/24,gw=10.41.41.1`. Omitting `tag=` puts the guest on the bridge native VLAN 1 (no SVI) → silent black-hole, not an error.

## 4. Mandatory gates BEFORE joint 1 (owner-only; not waivable by this draft)
1. **Signed, dated, time-boxed risk acceptance in `jol-compliance`** accepting PCI CDE + Art. 9 + ViaVitae + Custos-Arcae co-resident on one consumer host, naming the revert trigger (R640/prox01) and an expiry date. The **sole-owner second-approver gap** (required_approving_review_count=1, no independent reviewer) means only you can produce it; I will not infer a date or signature.
2. **`vmdata` encryption + per-tenant ZFS dataset + PBS namespace `ns/jolarca-hv02` with its OWN escrowed key + a vzdump job** (#178) — otherwise guests are born unprotected on plaintext storage. Client-side-encrypted, independent custodian, escrow-before-first-backup.
3. **Naming + VMID correction** (blocking): names **`lt-vilnius-01-ja-prod-{rag,mcp,hermes}NN`** — NOT `ca-prod-ja-*` (that folds the marketplace tenant into the custos-arcae prefix and routes its backups into another controller's namespace). VMIDs from a **marketplace** block via a fresh per-node census — **NOT 312–314 inside the church block 300–313** (314 is outside it entirely).
4. **Repo ownership**: JolArca guest definitions/cloud-init belong in **`jolarca-control` / `jolarca-infrastructure`** (ADR-0005 §2); this repo records only the host carve-out (pools/VLANs/namespaces/keys).
5. **ADR-011 reconciliation**: the just-signed "church-only control plane" must be amended to the ratified multi-tenant carve-out, or the placement contradicts a control signed this week.

## 5. Owner decisions required to proceed
- **A. VLAN choice: V41 (recommended) or V50?**
- **B. Confirm the signed risk acceptance + expiry date exist in jol-compliance** (or authorise me to draft its instance text there for your signature).

## 6. Rollback (cheap now, expensive after a clone holds data)
- Host: restore `/etc/network/interfaces` from the timestamped `.bak`, `ifreload -a`.
- Switch: `switchport trunk allowed vlan 30,40` (prior list), `show run int gi1/0/8` verify, `copy run start`.
- Router: delete the added SVI + the two firewall rules; `ip firewall print`, `interface print` read-back.
- Guests: none exist yet — joints 1–3 are reversible config-only; the point of the gate is that joint 4 must not run first.

## 7. What this draft does NOT do
It creates no VLAN and no VM. Cloning the trio onto hv02 **before joints 1–3 land** produces the on-record rejected shared-segment condition; I will not run joint 4 until joints 1–3 are verified and the §4 gates (§5 owner decisions) are satisfied.
