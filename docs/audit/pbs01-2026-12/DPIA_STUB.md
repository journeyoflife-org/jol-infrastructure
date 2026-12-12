# DPIA — DRAFT STUB: church / marketplace backup commingling (NEW-1)

> **Trigger**: GDPR Art. 35 — processing is likely high-risk where special-category data
> (Art. 9) is involved. The church tree backs up **religious-affiliation** personal data;
> a **commercial/marketplace** identity currently holds propagated visibility over it on a
> shared backup custodian. This is a DPIA trigger, not a checklist item.
> **Status**: STUB — to be completed and signed by the controller + DPO before marketplace
> data goes live. This document records the *finding*, not a determination.

## 1. Controller / parties
- **Controller**: Journey Of Life (church tree, `/opt/jol`) — **DPO/contact = [TBD, MISSING]**
  (fleet memory notes the church tree has no recorded DPIA controller).
- **Second controller**: JolArca marketplace (`jolarca-dev` org, `/opt/jolarca`) — separate legal
  scope per AGENTS.md §0.2 and the 2026-09-02 org transfer (ISO A.8.13).

## 2. Processing in scope
- **What**: Proxmox Backup Server `pbs01` datastore `pbs-store` holds namespaces from BOTH trees:
  `jol-hv01`, `jol-llm` (church; special-category), and `jolarca-hv03` (marketplace).
- **The defect** (`evidence/h2h4n3-h5-acl-verify-tfa-inventory-20261209T141500Z-pbs01.txt`, acl.cfg L1):
  `DatastoreAudit` on `/datastore/pbs-store` is granted **with propagate** to
  `backup-jolarca@pbs`, `backup-jolarca@pbs!hv03-push`, and `pve-backup@pbs`. The marketplace
  push token can enumerate church backup groups/notes/sizes; the church client can enumerate
  the marketplace namespace. Metadata is exposed even though archive **contents** remain
  encrypted at rest (`crypt-mode: encrypt`).

## 3. Necessity & proportionality
- **Is commingling necessary?** No. The trees are legally separate controllers; ISO A.8.13 and
  AGENTS.md §0.2 require segregated audit surfaces. Commingling is a **cost artifact** (one
  appliance), not a technical requirement.
- **Proportionality**: exposing special-category *metadata* (that a parish backed up VM N at
  time T, size, owner) to a commercial identity is disproportionate risk for zero benefit.

## 4. Root technical constraint (must be in the DPIA)
A PBS datastore-level `Datastore.Audit` grant is **required** for any token to push into that
datastore; it cannot be scoped to a single namespace. Therefore **shared-datastore ACL tuning
cannot achieve A.8.13 isolation** — the token that writes `jolarca-hv03` inherently lists the
whole datastore. This forces a **structural** remedy, not a privilege edit.

## 5. Mitigations (candidate, to be assessed)
1. **Datastore split** (preferred, cheaper): create a second datastore on pbs01 for the
   marketplace tree; move/backup-forward `jolarca-hv03` into it; grant marketplace principals
   audit only on their datastore. Isolates enumeration; shares physical appliance (residual
   NEW-2 SPOF remains).
2. **Appliance split** (strongest): dedicated PBS instance for marketplace in `jolarca-dev`,
   separate key custody. Removes commingling + reduces shared SPOF.
3. **Interim compensating controls** until 1/2: revoke whole-store audit from the *parent user*
   and the church client where safe; MFA on admin (H-4); monitoring for enumeration; the
   marketplace token kept but datastore audit unavoidable while shared.

## 6. Residual risk & sign-off
| Item | Owner | Date | Sign |
|------|-------|------|------|
| DPIA determination | DPO **[TBD]** | ______ | ______ |
| Chosen mitigation (1/2/3) | @JourneyOfLife | ______ | ______ |
| Art. 30 RoPA entry added (H-6) | DPO | ______ | ______ |

> Cross-refs: FINDINGS.md N-3/NEW-1; REMEDIATION_PLAN.md;
> `incident-20261022-pbs-token-secret-exposure.md` (prior A.8.13 backup-token finding).
