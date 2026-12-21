# CHG-hv02-tenant-wave-5vm — draft: 2 Custos + 3 JolArca guests to reach the 14-VM target

- **Status**: **JOINT 4 EXECUTED 2026-12-22 as empty, STOPPED, SYNTHETIC clones (VMIDs 310–314) — but NOT ratified.** Created on operator instruction as full clones off template 9003, nothing started, no real data. **The §4 gates below remain OWED and must close before any of these guests boots with real data or is called protected.** This record still carries **no CHANGELOG row** (the ledger row lands when the change is ratified, not for a synthetic clone).
- **Severity**: **HIGH** — adds a fourth-controller identity mix to the church hypervisor and a Vault control VM beside its consumers, on a pool that is still `encryption=off`.
- **Host**: pve-prod-hv02 (10.60.60.21), standalone node, `vmbr1` VLAN-aware, measured `bridge-vids 30 40 41`.
- **Supersedes / refines**: the operator's initial ask (VMIDs 310–314, JolArca names `lt-vilnius-01-ca-prod-ja-*`). Those IDs/names are **defective** — see §3.
- **Refs**: `changes/CHG-hv02-adr004-tenant-vlan.md` (VLAN-41 carve-out, joints 1–3 APPLIED, **joint 4 BLOCKED** — this is that joint-4 for the marketplace trio); `changes/CHG-hv02-coresidency-214.md` (304–309 synthetic allowance, D-1…D-5); issues **#174** (VMID block), **#175** (template), **#178** (PBS/key/job), **#185**/#214 (co-residency acceptance), **#260** (VLAN carve-out).

## 1. Corrected 14-VM target map (measured `qm list` 2026-12-21T21:38Z)

| VMID | Name | Controller (`github org`) | VLAN | State today | Action |
|---|---|---|---|---|---|
| 301 | `lt-vilnius-01-jol-prod-mcp01` | JOL (journeyoflife-org) | 40 | running | none |
| 302 | `lt-vilnius-01-jol-prod-rag01` | JOL | 40 | running | none |
| 303 | `lt-vilnius-01-jol-prod-hermes01` | JOL | 40 | running | none |
| 304 | `lt-vilnius-01-vv-prod-rag01` | ViaVitae (Via-Vitae) | 40 | stopped/synthetic | none (name correct) |
| 305 | `lt-vilnius-01-vv-prod-mcp01` | ViaVitae | 40 | stopped/synthetic | none |
| 306 | `lt-vilnius-01-vv-prod-hermes01` | ViaVitae | 40 | stopped/synthetic | none |
| 307 | `lt-vilnius-01-ca-prod-rag01` | **Custos-Arcae** (custos-arcae) | 40 | stopped/synthetic | **records only** — name already `ca-prod`, ownership was mis-labelled as JolArca; no `qm` action |
| 308 | `lt-vilnius-01-ca-prod-mcp01` | Custos-Arcae | 40 | stopped/synthetic | records only |
| 309 | `lt-vilnius-01-ca-prod-hermes01` | Custos-Arcae | 40 | stopped/synthetic | records only |
| 310 | `lt-vilnius-01-ca-prod-vault01` | Custos-Arcae | 40 (43 pending) | **created stopped/synthetic 2026-12-22** | §4.2 owed |
| 311 | `lt-vilnius-01-ca-prod-t01` | Custos-Arcae | 40 (43 pending) | **created stopped/synthetic 2026-12-22** | §4.2 owed; `t01` role undefined |
| 312 | `lt-vilnius-01-ja-prod-mcp01` | **JolArca** (jolarca-dev) | 41 | **created stopped/synthetic 2026-12-22** | §4.1 owed |
| 313 | `lt-vilnius-01-ja-prod-rag01` | JolArca | 41 | **created stopped/synthetic 2026-12-22** | §4.1 owed |
| 314 | `lt-vilnius-01-ja-prod-hermes01` | JolArca | 41 | **created stopped/synthetic 2026-12-22** | §4.1 owed |

JolArca guests were created at **312–314** on operator instruction (override of the hv03-only marketplace placement). ⚠ This still **violates the §4.1/§3c gate**: 312–313 sit inside the ratified church block 300–313 and 314 is outside it — a **#174 amendment** creating a distinct hv02-marketplace block is OWED, and the names are `ja-prod-*` (not `ca-prod-ja-*`).

## 2. What is already satisfied (measured, do not re-litigate)

- **VLAN 41 exists on the trunk**: `bridge-vids 30 40 41`; runtime `bridge vlan show dev nic1` = 30/40/41; `ns/jolarca-hv02` present in storage.cfg; `jolarca-pbs01.enc` present in `/etc/pve/priv/storage`. So the *marketplace network* prerequisite (CHG-hv02-adr004 joints 1–3) is done.
- **Church trio protected-ish**: `jol-hv02-nightly` armed (301–303); `ns/jol-hv02` snapshots exist.

## 3. Corrections to the operator's original ask

- **3a — JolArca names must be `lt-vilnius-01-ja-prod-*`, NOT `lt-vilnius-01-ca-prod-ja-*`.** The hostname is the sole input that derives the PBS namespace, backup group (`vm/<id>` under `ns/...`) and pool naming; folding `ca-prod` (Custos) and `ja` (JolArca) into one name routes a marketplace/PCI guest's backups into the Custos controller's namespace — a cross-controller audit-surface merge (AGENTS §0.2 / ISO 27001 A.8.13). This is the exact collision CHG-hv02-adr004 §4.3 already forbids.
- **3b — `rad01` → `rag01`** (typo for the RAG role).
- **3c — VMIDs 310–314 sit inside the ratified church block 300–313 (#174); 314 is outside it entirely.** Reusing 310–313 for Custos/JolArca deepens the D-5 synthetic deviation. A *retained* tenant (real data) must allocate from its **own** block via a fresh per-node census + a #174 amendment, not from the church range.
- **3d — 307–309 need no rename**; they are already `ca-prod-*`. The only change is the ownership record (they are Custos-Arcae, not JolArca).

## 4. Gates that block creating the 5 new guests

### 4.1 JolArca trio (VLAN 41) — this is joint 4 of CHG-hv02-adr004-tenant-vlan
All must be satisfied before any `qm clone` with `tag=41`:
1. **Signed, dated, time-boxed risk acceptance in `jol-compliance`** accepting a PCI CDE tenant co-resident with the church tree on one consumer host, naming the revert trigger (prox01/R640) + expiry. Sole-owner second-approver gap ⇒ only the operator produces it.
2. **ADR-011 reconciliation** — the "church-only control plane" signed this week must be amended to the ratified multi-tenant carve-out, or the placement contradicts a live control.
3. **A `jolarca-hv02` vzdump job** — **DONE 2026-12-22**: `jolarca-hv02-nightly` (`04:10`, `vmid 312,313,314`, `storage jolarca-pbs01`, prune `keep-daily=7,keep-weekly=4,keep-monthly=6`) created via `pvesh create /cluster/backup` and PROVEN with a first encrypted backup into `ns/jolarca-hv02` (2026-12-21T23:41Z, rc=0) — 312–314 are **proven-protected** — restore-drilled to VMID 399 (positive decrypt of all three) + negative-encryption gate PASSED 2026-12-21T23:51Z. Any new marketplace guest must be appended to this job in the same change.
4. **VMID census + #174 amendment** allocating a marketplace block on hv02 (fleet-unique; prox01 `qm list` + hv01 both need capturing — currently UNVERIFIED).
5. **Guest definitions live in `jolarca-control` / `jolarca-infrastructure`** (ADR-0005 §2); this repo records only the host carve-out.
6. **Strip inherited church identity** — clone off template 9000 carries `ciuser: jol-admin` + the church workstation key (D-4). Re-sysprep to a tenant-owned user/key before any boot with real data.

### 4.2 Custos `vault01` (310) and `t01` (311) — VLAN 43 NOT carved
1. **Custos VLAN pair 33/43 is reserved but absent on hv02** (measured `bridge-vids 30 40 41`, no 43). Tagging these guests today forces them onto VLAN 40 (church L2) = D-3. A Custos carve-out (joints 1–3 for VLAN 43: host `bridge-vids`, N2048 `Gi1/0/8`, RB5009 SVI + inter-VLAN/WAN deny) is a hard prerequisite.
2. **`vault01` is the Custos Vault control plane.** Placing the custody anchor on the **same node / same `/etc/pve` / same failure domain** as the tenants whose keys it guards defeats independent custody (the host doc already notes HA Vault is impossible on a standalone node, and the Vault recovery drill is UNVERIFIED). Recommend hosting `vault01` off-hv02, or an explicit signed acceptance of the self-reference.
3. **VMID + block**: 310–311 are inside church block 300–313 → needs the same #174 census/amendment as §4.1.4.
4. **Backup + encryption**: no Custos vzdump job; `vmdata` still `encryption=off`.

## 5. Compensating-control status (unchanged from CHG-hv02-coresidency-214)

`vmdata` `encryption=off` (D-2) — one plaintext pool now spans four controllers. VLAN segregation partial (41 done, 43 not). Identity inheritance (D-4) applies to every future clone. Backup coverage: 301–303 only; 304–309 and all 5 new guests unprotected.

## 6. Rollback

- No guest exists yet → joints are config-only and reversible (see CHG-hv02-adr004 §6).
- If a guest IS later created and fails review: `qm stop <id> && qm destroy <id> --purge` (removes vmdata volume + cloudinit), remove its vmid from any backup job, delete the `10.<N>.<N>.<x>` router ARP/lease if one was reserved. Because these are empty clones, destroy is safe **only while they hold no real data** — after that the co-residency is not cleanly reversible.

## 7. Owner decisions required to proceed

- **A. Ratify the corrected names** (`ja-prod-*`; Custos stays `ca-prod-*`) and confirm 307–309 = Custos in the placement doc.
- **B. Ratify new VMID blocks** for hv02-marketplace and hv02-Custos via a #174 amendment (do not reuse 310–314), and confirm the prox01/hv01 census is captured.
- **C. Authorise the Custos VLAN-43 carve-out** (or relocate Custos off hv02), and decide where `vault01` lives.
- **D. Confirm the `jol-compliance` signed risk acceptance + expiry exist** (or authorise drafting its text there).
