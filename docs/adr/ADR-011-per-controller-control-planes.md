# ADR-011: Per-Controller Control Planes (Four Control Planes)

## Status

**Accepted — owner signed 2026-12-17. Option A (four per-controller control planes) is the estate architecture.**
This ADR records the estate-wide IaC control-plane architecture. It is authored in
the church reference-implementation repo (`jol-infrastructure`) as the **origin**;
because the four controllers are separate GitHub orgs, the same principle must be
**mirrored into each controller's own repo** (`jolarca-*`, `Via-Vitae`, `custos-arcae`)
rather than those repos depending on this one — a governance document may reference
another estate's policy, but no controller's runtime authority may live in a peer's
repo.

## Context

A prior session surfaced a P0 defect: the host `terraform.jol.lan` (10.60.60.33, an
ASUS K53SJ laptop) was being stood up as the **single** Terraform/Ansible control plane
for **four unaffiliated data controllers** — Journey Of Life (GDPR Art. 9), JolArca
(PCI-DSS CDE), Via Vitae (unclassified, governance-blocked), Custos-Arcae
(governance-blocked). One control host holding all four tenants' state, inventory,
secrets recipients, SSH identity and PBS access is a **cross-controller audit-surface
merge** — the condition AGENTS.md §0.2 and ISO 27001 A.8.13 forbid, and it would drag
JolArca's PCI-DSS CDE scope onto the box that orchestrates every other estate.

## Decision

**Option A — four control planes, one per controller.**

1. `terraform.jol.lan` is the **church (JOL) control plane only.** It must not hold,
   read, or apply any other controller's state, inventory, secrets, SSH keys, or PBS
   namespace.
2. Each of the other three controllers gets its **own** control plane, provisioned
   **only after** its governance artifacts exist (see Blocking gates):
   - JolArca → `terraform.jolarca.*` (proposed; to be provisioned)
   - Via Vitae → `terraform.viavitae.*` (proposed; to be provisioned)
   - Custos-Arcae → `terraform.custosarcae.*` (proposed; to be provisioned)
   - Do **not** assert these hosts exist; they are design targets.
3. **Per-control-plane isolation obligations** (each is mandatory):
   - own Terraform/OpenTofu state backend (encrypted at rest, locked, off-host backed up)
   - own Ansible inventory + vault/age recipient set (no cross-tree recipients — ADR-003 amendment rule 1)
   - own SSH identity to its controller's guests (no shared root key across controllers)
   - own secrets custody (Vault/sops recipients, escrowed)
   - own PBS namespace + per-namespace client-side encryption key, escrowed off-host
   - own Proxmox provider identity: a scoped API token limited to that controller's
     VMs/pools — **no shared `root@pam` / Datacenter.All token**
4. **Cross-controller prohibition:** no control plane may read another controller's
   state, inventory, secrets, SSH keys, or PBS namespace. Reusable roles/modules are
   shared only as **version-pinned artifacts** (private Galaxy collection / pinned
   module tag), never as cross-org submodules or symlinks that silently re-merge the
   audit surface.

## Rejected alternative (Option B)

One shared control plane for all four. Rejected: it is a segregation incident by
design and would require a signed, dated, time-boxed risk acceptance naming a revert
trigger (same bar as the #185 marketplace acceptance). An auditor records that as an
*accepted finding*, not a *built control*. Not chosen.

## Blocking gates (Option A sequencing)

- **JolArca** control plane: gated on its PCI-DSS CDE segmentation scope and host
  placement being settled (#185).
- **Via Vitae** control plane: BLOCKED until a DPIA, controller/processor
  determination, data classification, Art. 28 DPA and its own ADR exist.
- **Custos-Arcae** control plane: BLOCKED until its ADRs are Accepted and its
  Vault-vs-Vaultwarden product conflict is resolved in its own control repo.
- A control plane may be provisioned **empty** only after its artifacts exist; no real
  workload before then.

## Compliance mapping

- **ISO 27001 A.8.13 / A.8.22** — information segregation; segregation of networks.
- **SOC 2 CC6.1** — logical access separation per controller.
- **GDPR Art. 32** — state/secrets confidentiality via per-controller encryption + custody.
- **PCI-DSS Req. 1 & 2** — keeps the JolArca CDE boundary off non-CDE orchestration.

## Consequences

**Positive.** Restores segregation-by-design; the laptop's blast radius is bounded to
one controller; each unblocked controller later gets a clean, independently-auditable
plane. **Negative / accepted.** More control planes to run; near-term only church is
built (the other three are deferred behind governance), so the estate runs one active
control plane while the rest are design targets.

## Supersedes / relates

- Scopes **ADR-010** (church-only re-scope — completed 2026-12-17; ADR-010 Accepted 2026-12-17).
- Relates **ADR-001** (state backend), **ADR-003** (secrets), **ADR-009** (frozen AWS tree).
- Relates issues #185 (JolArca placement), ViaVitae governance artifacts, Custos-Arcae ADRs.
- Ground-truth host record for the church control plane: `docs/servers/terraform-jol-lan.md`.

## Approver

[[@JourneyOfLife]]  Date: 2026-12-17  (Accepted)
