# CHG-hv02-vmid-block-ratify — extend the ratified hv02 VMID block to cover live usage

**Status: DRAFT — for owner review. NOT applied.**
**Date:** 2026-12-25  **Change class:** VMID allocation / naming  **Risk:** LOW (ratification only; no device change)
**Authority:** ADR-0013 open question #3; the current block is issue **#174**
(VMID block 300–313 + template 9000 + pilot 10.40.40.30, RATIFIED 2026-12-01).

## 0. Measured state (2026-12-25)

- **Ratified (issue #174):** hv02 tenant block **300–313**, template **9000**;
  "future tenant-split numbering stays inside 300–313 and requires an amendment
  to that issue."
- **Live `qm list` on hv02:** guests **301–314 and 316** running; templates
  **9000, 9003, 9004**.
- **The block is already breached — not only by 316:**
  - **314** (`lt-vilnius-01-ja-prod-hermes01`) is outside 300–313.
  - **316** (YouGile, being renamed `…-jol-lab-yougile01` per #323) is outside it.
  - templates **9003 / 9004** are outside the single ratified 9000.
- Tenant map in use: jol 301–303, vv 304–306, ca 307–311, ja 312–314, lab 316.

So the honest finding is a **stale ratified block**, not one rogue guest. Ratifying
only 316 would leave 314/9003/9004 undocumented.

## 1. Executor role
`oncall-platform` (human). Agent drafts and verifies only.

## 2. Approver role
Platform owner (single-operator interim governance, ADR-012).

## 3. Target environment and device list
Documentation / register only:
- `docs/servers/pve-prod-hv02.md` §VMID-block table,
- `docs/servers/guest-register.md` finding #2,
- issue **#174** ratification row.
**No `qm` change, no guest moves, no device change.**

## 4. Maintenance window and expected duration
None — this is a paper ratification of IDs already allocated.

## 5. Pre-flight checks (issue #174's own rule)
1. `ssh hv02 'qm list'` and `ssh prox01 'qm list'` — paste both; prove no id in the
   proposed block collides across nodes.
2. Confirm **315, 317–319** are free on hv02 (headroom, not yet used).
3. Confirm **no overlap** with prox01 `ca-*` block **400–419** or hv03 **210–217**.
4. Confirm template ids 9000/9003/9004 are hv02-local and unused elsewhere.

## 6. Apply steps (ratification, ordered)
- **S1** Issue **#174**: add a dated ratification row extending the hv02
  tenant/lab block to **300–319** and the template block to **9000–9019**, listing
  current assignments (301–314, 316; templates 9000/9003/9004) and reserving
  300 (pilot), 315, 317–319 as free.
- **S2** `pve-prod-hv02.md` §VMID-block table: change `300–313` → `300–319`,
  add rows for 314 and 316, and record the template block `9000–9019`.
- **S3** `guest-register.md` finding #2: mark the VMID-block amendment **CLOSED**
  (was "owed"), referencing this record and #174.
- **Note:** VM 316 keeps its VMID regardless of the #323 rename and the #322
  backup job (backup groups are VMID-keyed), so those changes are independent.

## 7. Verification and success criteria
1. `pve-prod-hv02.md` and `guest-register.md` show the block as **300–319** /
   templates **9000–9019**.
2. Every live hv02 VMID (301–314, 316, 9000/9003/9004) falls inside the ratified
   ranges — no remaining out-of-block id.
3. Cross-node check: no id in 300–319/9000–9019 exists on prox01 or hv03.

## 8. Stop conditions
- Any cross-node id collision inside the proposed ranges → abort and re-plan.
- A live VMID outside even the extended block → do not paper over it; enumerate it.

## 9. Recovery path
Revert the doc edits and the #174 row. No device state to undo — nothing was
renumbered or created.

## 10. Rollback owner and deadline
Owner (`oncall-platform`). Immediate; documentation-only.

## Why 300–319 / 9000–9019 (and rejected alternatives)
| Option | Verdict | Rationale |
| --- | --- | --- |
| Extend to a contiguous **300–319** + template **9000–9019** | **Chosen** | Covers all live ids (314, 316, 9003/9004) with headroom; keeps one block; ends the drift. |
| Ratify only 316 | Rejected | Leaves 314/9003/9004 out-of-block — repeats the same drift. |
| Renumber 316 into 300–313 | Rejected | Churn; breaks the VMID↔backup-group coupling established in #322. |
| Give 316 its own 320+ block | Rejected | Fragments the tenant numbering for one lab guest. |

## Boundary
This record ratifies IDs; it authorises **no** guest create/destroy/rename and no
network or storage change. The rename (#323) and backup (#322) are separate
change classes.
