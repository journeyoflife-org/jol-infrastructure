# Risk Acceptance — pbs01 hardware & environment (C-1, C-3, C-4)

> Template filled with **measured** values from the 2026-12-09 pbs01 read.
> Status: **DRAFT — awaiting approver signature.** Not effective until signed.

## 1. Asset identification (measured)

| Field | Value | Source |
|-------|-------|--------|
| System product name | `ProLiant SE1220` | `dmidecode -s system-product-name` |
| Platform | HP **LeftHand P4500 G2** SAN appliance (HP IPMI Product ID `0x2000`, Mfr `Hewlett-Packard`, `Product Name: Unknown (0x2000)`) | `ipmitool -I open mc info` |
| BIOS version | `R02` | `dmidecode -s bios-version` |
| BMC firmware | `2.33` (IPMI 2.0, Device Revision 1) | `ipmitool mc info` |
| Role | Sole Proxmox Backup Server custodian for BOTH church and marketplace trees | `docs/servers/pbs01.md`, FINDINGS.md |

## 2. Accepted risks

### C-3 — End-of-life hardware / legacy firmware
- **Risk**: P4500 G2-class platform is past vendor support; BIOS `R02` and BMC `2.33`
  receive no security patches; unpatched iLO/IPMI stack on a device that is the **only**
  copy of production backups. Failure probability rises with age; no firmware remediation path.
- **Impact if realised**: total loss of the backup plane for both trees (see NEW-2 composite SPOF).
- **Compensating controls (required to keep this acceptance valid)**:
  - BMC reachable ONLY on an isolated mgment path (currently no OOB network — C-4);
  - off-site second copy with object-lock immutability (**H-3 / #178**) — **NOT yet in place**,
    so this acceptance is **CONDITIONAL** and expires if H-3 is not delivered by the refresh date;
  - restore drills on schedule (2 evidenced 2026-12-08);
  - journald retention cap + alert transport (C-2 hygiene).

### C-4 — Physical / out-of-band control not evidenced
- **Risk**: rack / cage / key-card access and BMC network segmentation are undocumented;
  no evidence who can physically reach pbs01 or its console.
- **Compensating control**: none recorded → this row is **UNATTESTED** until the operator
  supplies a dated physical-security note (site, rack position, access list, BMC VLAN).

### C-1 — Backup rides the management VLAN (VLAN 10), not a dedicated VLAN 85
- **Risk**: no L2 isolation between PBS backup traffic and the infra/mgmt segment; the planned
  VLAN 85/90 segments were never routed (`docs/network/vlan-audit-2026-08-29.md` F4).
- **Judgement**: acceptable for a single-site, access-controlled mgmt VLAN; revisit when the
  off-site DR link (VLAN 90) is cabled or when marketplace data goes live.
- **Compensating control**: nftables host firewall restricts 8007 to `10.10.10.0/24`,
  `10.60.60.0/24`, `10.30.30.10` (per pbs01 post-patch audit). N-1 hardening (bind services
  off VLAN 70) strengthens this.

## 3. Expiry & refresh

- **This acceptance expires**: **2027-06-09** (6 months) OR on the first of:
  first real marketplace data in a protected VM, any hardware fault, or H-3 off-site NOT delivered by **2026-12-31** — whichever is first.
- **Hardware refresh target date (proposed, operator to ratify)**: **2027-06-01** — replace
  P4500 G2 chassis with supported, ECC, current-firmware node, or migrate PBS to the
  church/marketplace-split appliance defined by the DPIA stub.
- **Re-attestation probe (run at expiry)**: `dmidecode -s bios-version; dmidecode -s system-product-name; ipmitool mc info | grep -i firmware` — any change re-opens C-3.

## 4. Approval

| Role | Name | Date | Signature |
|------|------|------|-----------|
| Owner / Approver (sole custodian) | @JourneyOfLife | ______ | ______ |
| Recorded by (agent) | Qoder | 2026-12-09 | n/a |

> Per AGENTS.md §0.2 the church and marketplace trees must not share a single audit surface;
> C-3/C-4 acceptance on a **shared** custodian does not waive NEW-1 (see DPIA_STUB.md).
