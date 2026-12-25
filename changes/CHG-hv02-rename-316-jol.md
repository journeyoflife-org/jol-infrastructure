# CHG-hv02-rename-316-jol — rename VM 316 owner token ca → jol

**Status: DRAFT — for owner review. NOT applied.**
**Date:** 2026-12-25  **Change class:** naming  **Risk:** LOW (PVE metadata; no downtime, no data move)
**Authority:** ADR-0013 (Accepted) classifies YouGile as a **Journey of Life**
spoke-owned application; the guest's ADR-0003 owner token must therefore be
`jol`, not `ca`. This is a **separate change class** from the backup work
(#319/#320/#321/#322) and from VMID-block ratification (ADR-0013 Q3).

## 0. Measured current state (2026-12-25)

- hv02 `qm config 316` → `name: lt-vilnius-01-ca-lab-yougile01`, **running**.
- Target name `lt-vilnius-01-jol-lab-yougile01` is **unused** (`qm list` count 0).
- Old-name references (all in `jol-infrastructure`; **none in the hub**):
  - `docs/servers/guest-register.md:33` — row also lists controller **"Custos-Arcae (lab)"**.
  - `docs/servers/pve-prod-hv02.md`
  - `CHANGELOG.md` (historical rows — append, do not rewrite)
  - `.staging/issue-316-lab-vm.md` (the original lab record — historical)

## 1. Executor role
`oncall-platform` (human). Agent drafts and verifies only; it does not apply.

## 2. Approver role
Platform owner (single-operator interim governance, ADR-012).

## 3. Target environment and device list
- `pve-prod-hv02` (10.60.60.21): VM 316 display name only.
- Docs above. No network, storage, PBS, or inventory change.

## 4. Maintenance window and expected duration
Seconds. `qm set --name` is config metadata; it does not stop or reboot the
guest and moves no data. No maintenance window required.

## 5. Pre-flight checks
1. `ssh hv02 'qm config 316 | grep ^name'` → current `…-ca-lab-yougile01`.
2. `ssh hv02 'qm list | grep -c jol-lab-yougile01'` → **0** (target free).
3. `ssh hv02 'qm status 316'` → running (rename is safe live).
4. Grep for any automation keyed on the old name:
   `grep -rn "ca-lab-yougile01" scripts/ inventories/ 2>/dev/null` → expect none
   (backup groups key on **vmid 316**, not the name — see §6 note).

## 6. Apply steps (ordered; idempotent)
- **S1** hv02: `qm set 316 --name lt-vilnius-01-jol-lab-yougile01`
- **S2** `docs/servers/guest-register.md`: update the 316 row name to
  `lt-vilnius-01-jol-lab-yougile01`, controller to **Journey of Life (lab)**, and
  backup column to `jol-lab-hv02-nightly` (per #322), replacing the stale
  "NONE — unbacked" once that job is applied.
- **S3** `docs/servers/pve-prod-hv02.md`: update the name reference.
- **S4** `CHANGELOG.md`: add a dated row recording the rename (append-only).
- **S5** `.staging/issue-316-lab-vm.md`: append a dated note that the guest was
  later reclassified to JoL and renamed; do not rewrite the original record.

**Coupling notes (why the rename is safe and bounded):**
- **Backups are unaffected.** vzdump groups are `ns/jol-hv02/vm/316` — keyed on
  **VMID**, not name. Renaming does not move or orphan snapshots.
- **Namespace stays `jol-hv02`** (per #322); the rename aligns the name with the
  ownership already chosen, it does not change the backup target.
- **In-guest hostname** is separate: `qm set --name` changes the PVE display name
  only, not the OS hostname inside the guest. If the hostname must match, that is
  a distinct guest-config step (out of this naming class).

## 7. Verification and success criteria
1. `ssh hv02 'qm config 316 | grep ^name'` → `lt-vilnius-01-jol-lab-yougile01`.
2. `ssh hv02 'qm list'` shows the new name, still `running`.
3. `grep -rn "ca-lab-yougile01" docs/` → only the historical `.staging`/CHANGELOG
   rows remain (S5 appends, does not rewrite history).

## 8. Stop conditions
- Target name already used → abort (VMID/name collision).
- Any live automation keyed on the old name (S5.4) → resolve before renaming.

## 9. Recovery path
`qm set 316 --name lt-vilnius-01-ca-lab-yougile01` and revert the doc edits. Fully
reversible; no data or network state involved.

## 10. Rollback owner and deadline
Owner (`oncall-platform`). Immediate; no deadline pressure (metadata-only).

## ADR-0003 §1 grammar check
`lt-vilnius-01` (site) · `jol` (owner) · `lab` (env ∈ {prod,stage,lab}) ·
`yougile01` (service+NN) → **valid**. The prior `ca` owner token was the defect;
`lab` env is retained (it is a lab-tier guest).

## Still owed (separate classes, not this change)
- **VMID-block ratification** — 316 sits outside the ratified hv02 300–313 range
  (ADR-0013 open question #3).
- **Template 9004 lineage** — now *consistent* with JoL ownership for 316 (it was a
  cross-tenant leak only for non-JoL clones).
