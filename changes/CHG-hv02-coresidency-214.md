# CHG-hv02-coresidency-214 — synthetic multi-controller trial on pve-prod-hv02

- **Title**: Record + gate the #214 synthetic co-residency of ViaVitae and Custos Arcae guests on the church hypervisor hv02, and align the repo register to measured reality
- **Severity**: MEDIUM (synthetic **and stopped**; escalates to **HIGH the instant any guest holds real / Art. 9 / payment data**)
- **Ref**: issue **#214**; `docs/architecture/hv02-tenant-placement-layout.md`; template `docs/compliance/risk-acceptance-hv02-staging-template.md`; ADR-011; #185; #178; #175
- **Host**: pve-prod-hv02 (10.60.60.21), standalone node, guests on `vmbr1` tag 40

## 1. Measured state (read-only `qm list` on hv02, 2026-12-19)
| VMID | Name | Tenant | State |
|---|---|---|---|
| 301 / 302 / 303 | lt-vilnius-01-jol-prod-{mcp,rag,hermes}01 | church | **running** |
| 304 / 305 / 306 | lt-vilnius-01-vv-prod-{rag,mcp,hermes}01 | ViaVitae | **stopped** |
| 307 / 308 / 309 | lt-vilnius-01-ca-prod-{rag,mcp,hermes}01 | Custos Arcae | **stopped** |
| 9000 / 9003 | tpl-ubuntu2404-… | church template | stopped |

All six tenant guests were cloned from **church template 9000**, sit on the **single `vmdata` NVMe (`zfs get encryption rpool/data` → `off`)**, and attach to `vmbr1` on **VLAN 40** (bridge-vlan-aware, currently vid 30/40 only).

## 2. What this record changes
`hv02-tenant-placement-layout.md` §1/§5 previously stated ViaVitae "**no — blocked**" and Custos Arcae "**only if signed**." That read as FALSE against the deployed hypervisor, where #214 provisioned 304–309. This record and the paired placement-doc edit bring the register back in line with reality and make every deviation **explicit and gated** — no silent doc↔reality drift (the recurring control-assertion failure this project is correcting).

## 3. Accepted deviations — SYNTHETIC ONLY, void on real data
- **D-1** No off-host backup on 304–309 (hv02 has no PBS target / vzdump job — **#178 open**). Survive only because rebuildable from template.
- **D-2** `vmdata` encryption **OFF** (measured) — plaintext pool holds two other controllers' (synthetic) data.
- **D-3** **Shared VLAN 40** — the placement doc's explicitly-rejected "alternative C"; no per-tenant L2 until an **ADR-004 amendment** adds the 31/41–33/43 pairs to both `vmbr1 bridge-vids` and N2048 `Gi1/0/8` trunk.
- **D-4** **Church-template identity baked into cross-controller clones** (`ciuser=jol-admin` + church workstation key inherited by vv-/ca- guests). **Must be removed before any guest starts carrying that tenant's data** (§5).
- **D-5** **VMIDs 304–309 inside the ratified church block 300–313** — tolerable only while these are throwaway synthetic boxes; any retained tenant must move to its own block.

## 4. Compensating-control status (template §3) — largely NOT met
| Control | Status on 304–309 |
|---|---|
| C-1 per-tenant VLAN pairs | ✗ absent (shared 40) — pending ADR-004 |
| C-2 per-tenant datasets + quotas | ✗ single `vmdata`, no per-tenant quota |
| C-3 per-tenant PBS ns + key + pruner | ✗ no backup at all (#178) |
| C-4 one `.sops.yaml` per tenant, no cross-tree recipient | ✗ church identity in clones (D-4) |
| C-5 KSM / ballooning disabled | ⚠ **UNVERIFIED** (not confirmable read-only this pass) |
| C-6 enforced egress deny (G-10) | ⚠ **UNVERIFIED** |
| C-7 independent custodian escrow | n/a until a backup exists |
| C-9 VMID fleet census | partial (church block reused) |

The template's own rule is that **acceptance is void if any §3 control is absent**. Accordingly this is **NOT** the full multi-tenant production acceptance — it is a **narrow, time-boxed synthetic-measurement allowance** with the gaps above named, and 304–309 **must not transition to real use** until at minimum **C-1 → C-4** exist.

## 5. Hard gates before any guest runs that tenant's workload (owner action)
1. **Strip the church identity** from each vv-/ca- guest — set the tenant's own `--ciuser` and its own `--sshkeys`, dropping `jol-admin` and the church workstation key — or destroy and re-clone from a **per-tenant template**. (Command pattern in §8; RUNS ON hv02, root.)
2. **No real / Art. 9 / payment data** on 304–309 until: tenant governance artifacts exist (ViaVitae DPIA + controller determination + classification; Custos-Arcae ADRs incl. resolving its HashiCorp-Vault vs church Vaultwarden conflict), ADR-004 VLAN segregation + egress deny are live, and per-tenant PBS namespace + escrowed key + namespace-scoped pruner **serve** (#178).
3. **JolArca (PCI) stays excluded** from hv02 (remains on hv03).

## 6. Revert / expiry trigger (earliest wins)
- **Dell R640 (prox01) production** — **owner enters the concrete date: ________**; migrate every non-church tenant off hv02.
- **OR** first real data; a failed restore/custody drill; any confirmed cross-tenant access; the host losing egress control; or the review cadence lapsing without re-acceptance.
- On trigger: migrate, and where a tenant cannot migrate, **shut it down** rather than let it ride past the trigger.

## 7. Signed instance (routing)
Per AGENTS repo routing, the **formally signed risk acceptance lives in `jol-compliance`** against template `RA-HV02-STAGING-01`, with an owner + second approver and a concrete expiry date. **This file is the infra-side record of the deployed state and the gates; it carries no signature and is not itself the approval.** Owner must raise the signed instance and cross-reference #214.

## 8. Identity-strip command pattern (RUNS ON: pve-prod-hv02 root; owner executes)
```
# Example for one ViaVitae guest; repeat per tenant with THAT tenant's key file.
# Do NOT paste a real tenant private/public key into chat; stage the pub key at a root 600 path first.
qm set 304 --ciuser viavitae --sshkeys /root/keys/viavitae-admin.pub
qm set 304 --ciprepend "# cloud-init: remove inherited jol-admin identity\nusers:\n  - name: jol-admin\n    sudo: NULL\n    ssh_authorized_keys: []\n"
# verify the church key is gone before ever starting it:
qm cloud-init dump 304 2>/dev/null | grep -i "jol-admin\|workstation" || echo "CHURCH_IDENTITY_ABSENT"
```
The cleaner remediation (and the one required before real data) is to rebuild each tenant's guests from a **tenant-owned template**, not church 9000.
