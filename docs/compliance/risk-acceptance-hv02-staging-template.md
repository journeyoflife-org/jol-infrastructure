# Risk Acceptance — multi-controller co-residency on pve-prod-hv02 (STAGING, time-boxed)

**Template status**: DRAFT — agent-authored, **unsigned, unaccepted**. Do not treat as approved.
The **signed instance of this record belongs in `jol-compliance`** (primary home for risk
acceptances, AGENTS.md / repo routing), not in `jol-infrastructure`; this file is the reusable
template and the infra-side reference to it.

---

## 1. Metadata

| Field | Value |
|---|---|
| Risk ID | `RA-HV02-STAGING-01` (owner assigns) |
| Title | Four unaffiliated data controllers co-resident on one consumer hypervisor |
| Owner (accountable) | Platform owner — **fill name** |
| Approver(s) | `@journeyoflife-org/security`, `@IterVitae` (four-eyes) — **fill** |
| Date raised | 2026-12-01 |
| **Date accepted** | _owner fills at signature_ |
| **Expiry date (hard)** | _owner fills_ — **MUST equal the R640 go-live date + buffer; see §5** |
| Review cadence | every 2 weeks while active |
| Related | issues #170 #173 #174 #175 #176 #177 #178 #179 #180; ADR-002/003/004/005 (all Proposed); `docs/architecture/hv02-tenant-placement-layout.md` |

## 2. Risk description

`pve-prod-hv02` is a **consumer-grade, non-ECC, single-NVMe, no-BMC, no-UPS** host. The plan places
**up to 14 VMs belonging to four unrelated data controllers** (Journey of Life, Custos Arcae,
ViaVitae, JolArca) on it while a Dell R640 is provisioned to take over the enterprise tenants.

Consequences being accepted:
- **Shared root of trust** — one `/etc/pve`, one PVE RBAC domain, one PBS custodian. A compromise of
  the hypervisor or one operator credential exposes all four tenants' data → breaches the
  audit-surface separation required by **AGENTS.md §0.2** and **ISO 27001 A.8.13**.
- **PCI CDE contamination** — JolArca processes payments; co-residency extends **PCI-DSS
  segmentation-validation scope (11.4.5)** onto the hypervisor and every neighbour guest.
- **GDPR Art. 9** — religious-affiliation (special-category) data across tenants on one failure domain.
- **Single points of failure** — one VM data vdev, one 1 GbE uplink (Gi1/0/48), no out-of-band
  console, no power-loss protection → an NVMe/uplink/power event degrades all tenants simultaneously.
- **Governance gaps** — ViaVitae has no DPIA / controller determination / data classification.

## 3. Compensating controls (mandatory — the acceptance is void if any is absent)

| # | Control | Verifies via |
|---|---|---|
| C-1 | **Per-tenant VLAN pairs** (30/40, 31/41, 32/42, 33/43) on `bridge-vids` **and** the N2048 trunk | `bridge vlan show`; switch running-config read-back |
| C-2 | **Per-tenant ZFS datasets + quotas + `refreservation`** (full dataset cannot starve another) | `zfs list`; a fill test per dataset |
| C-3 | **Per-tenant PBS namespace + separate encryption key + exactly one namespace-scoped pruner** | snapshot count after ≥ 8 nights, not a config read |
| C-4 | **One `.sops.yaml` per tenant repo**, recipient = that tenant only; no cross-tree keyring | `sops` config review (each tenant repo owns this) |
| C-5 | **KSM disabled, memory ballooning disabled** (no cross-tenant page-sharing side channel) | host config read-back |
| C-6 | **Enforced egress deny** for Hermes/RAG (no direct WAN) at MikroTik or in-guest | **negative** egress test per guest (a permissive net passes every positive test) |
| C-7 | **Independent key custodian** + escrow before first backup + retrieval proof; never key bytes to a chat/assistant | negative restore test (key aside → refused) |
| C-8 | **UPS installed** + node watchdog registered + outward alert delivery receipt (pool data/metadata + backup failure) | delivery proof file |
| C-9 | **VMID fleet census** (prox01 + hv01 `qm list`) recorded before any id above 300 is used | #174 attachment |

## 4. Residual risk (what remains after §3)

Shared root of trust and shared physical failure domain **cannot be fully engineered away on one
board**; §3 reduces blast radius, not the fact that one hypervisor compromise or one power event
touches all four tenants. **Accepted residual**: availability + cross-tenant-confidentiality risk on
a single consumer host for the acceptance window.

## 5. Expiry / revert trigger (non-negotiable)

This acceptance **expires automatically** on the **earlier** of:

1. **The Dell R640 reaching production** and JolArca (PCI) + any non-church tenant migrated off
   `hv02` — target within ~100 days of acceptance; **owner enters the concrete date here: ________**; or
2. Any **trigger event**: a confirmed cross-tenant access, a failed restore/custody drill, the host
   losing its egress control, JolArca processing live cardholder data on hv02, or expiry of the
   review cadence without re-acceptance.

**On expiry** (action required, not optional): migrate JolArca → R640; re-scope remaining tenants; if
a tenant cannot migrate, **shut it down** rather than let it ride past the trigger.

## 6. Explicitly NOT waived by this document

This acceptance covers **co-residency topology** only. It does **not** approve or substitute for:
- the **template build (#175)**, **PBS onboarding (#178)**, **key custody (H-4)**, the
  **isolated test network / egress (G-5/G-10)**, or the **restore drill (G-8)** — each keeps its own
  gate and §0.3 record;
- **ViaVitae** placement (still blocked pending its DPIA/controller/classification — this document
  does not grant it);
- recording `ca-*` / `vv-*` / `ja-*` guest definitions in `jol-infrastructure` (they belong in the
  owning repos);
- a **JoL pilot restore authorizing a Custos Arcae `ca-vault` (HashiCorp Vault)** deployment —
  different tenant, different backend, different drill;
- **3-2-1 / off-site** backup (still 2 copies / 1 site; this acceptance does not close it).

## 7. Signature

| Role | Name | Decision | Date |
|---|---|---|---|
| Platform owner (accountable) | ______ | Accept / Reject | ______ |
| Security reviewer | ______ | Accept / Reject | ______ |
| Independent reviewer (`@IterVitae`) | ______ | Accept / Reject | ______ |

> Record the signed instance in `jol-compliance` (risk register) and cite its ID from the hv02
> placement note and the CHANGELOG row for the reinstall/placement change.
