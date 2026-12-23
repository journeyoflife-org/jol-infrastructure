# ADR-010: Terraform State — Local Backend on the Control Host

## Status

**Accepted (owner signed 2026-12-17).** This record supersedes, in substance, the state-backend
decision still recorded as **Accepted** in `docs/adr/ADR-001-terraform-state-backend.md`
(S3 + DynamoDB) and the ratified on-prem pivot recorded in
`docs/compliance/evidence/change-record-tf-runner-proxmox-20260925.md` (change record
**JOL-TFRUNNER-20260925-01**, PostgreSQL `pg` backend on `tfstate-prod-01` / VMID 205).
No VM has been destroyed and no `backend.tf` has been rewritten on the strength of this record;
the destructive and config-plane steps are gated subtasks of the change issue it accompanies.

## Scope (re-scoped 2026-12-17 per ADR-011)

**Applies to the church (JOL) control plane `terraform.jol.lan` only.** ADR-011
selected **Option A — four control planes, one per controller**, so this local-backend
decision is bounded to JOL. `terraform.jol.lan` must not hold, read, or apply any other
controller's state.

Ground-truth host record: `docs/servers/terraform-jol-lan.md` — identity, LUKS root + key custody, backup state, deviations and verification status for this control-plane host.

**Non-scope:** ADR-010 does **NOT** authorize a local state backend for **jolarca,
viavitae, or custos-arcae**. Each of those controllers is BLOCKED (per ADR-011) until its
governance artifacts exist (JolArca: PCI-DSS CDE placement/#185; ViaVitae: DPIA,
controller determination, Art. 28 DPA, ADR; Custos-Arcae: ADRs Accepted + Vault
conflict), and each requires **its own backend ADR in its own repo** before any state
decision. Nothing in this record may be read as extending church's local-state choice
across a controller boundary (AGENTS.md §0.2; ISO 27001 A.8.13).

## Context

The ratified state plane is entirely down and the operator has directed consolidation onto a
single control host. Measured facts:

| Fact | Evidence |
|---|---|
| State DB + runner both powered off | `ssh root@10.60.60.10 'qm status 205; qm status 207'` → `status: stopped` / `status: stopped` (2026-12-16) |
| State DB cannot boot cleanly | `qm start 205` → `generating cloud-init ISO / storage 'local' does not support content-type 'images'` — the guest aborts before the OS runs, so it likely never held applied state |
| No backup covers the state VMs | issue #208 residual: "no backup job covering 205/207" |
| New control host | `terraform.jol.lan` (10.60.60.33, ASUS K53SJ laptop, VLAN 60, user `jol`), reinstalled with **full-disk LUKS** (`sda3` = `crypto_LUKS` → LVM), root `/` = 100 GB |
| Control-plane vs data-plane boundary | Four unaffiliated controllers (JOL, JolArca PCI-DSS CDE, ViaVitae, Custos-Arcae) each keep their own state/inventory/secrets/backup surface (AGENTS.md §0.2, ISO 27001 A.8.13) |

The operator's direction: **all** Terraform/Ansible execution runs from the laptop control host;
the prox01 Terraform VMs (205, 207) are to be retired; and **no database is to be hosted on the
control host** — 100 GB of encrypted root is sufficient for the tooling and state files.

## Decision (proposed)

1. **Control host = `terraform.jol.lan` (10.60.60.33).** It runs the Terraform/OpenTofu CLI, the
   Ansible control node, and git. It is a **control plane only** — it hosts no data-plane service.
2. **State backend = `local`.** Each project keeps its `terraform.tfstate` on the control host's
   **LUKS-encrypted** root. No PostgreSQL, no object store, no cloud backend.
3. **No Postgres on the control host.** Standing up a state DB here would merge a data-plane
   service into the control plane and extend JolArca's PCI-DSS CDE scope onto the box that
   orchestrates every tenant — the exact audit-surface merge §0.2 forbids.
4. **Retire prox01 VMID 205 (`tfstate-prod-01`) and 207 (`tf-runner-prod-01`)** — but only after
   the pre-destroy state export/verify subtask below passes.
5. **Mandatory compensating controls** (the decision is void without them):
   - **Encrypted off-host state backup.** Local state on a single disposable laptop is a
     point-of-loss (the estate already lived the `pbs01.enc` loss once). A scheduled dump of every
     `*.tfstate` must ship **off the laptop** (restic → pbs01 / the offsite path) with its key
     escrowed into SOPS/age + Vaultwarden. A copy on the same chassis is not a backup.
   - **Single-operator locking discipline.** The `local` backend has no lock; only one `apply` may
     run against a given working copy at a time. No parallel automation against the same state.
   - **Never commit state.** `*.tfstate`, `*.tfstate.backup`, `tfplan*` stay git-ignored; only
     `.terraform.lock.hcl` is committed.
   - **LUKS header backup + passphrase escrow** captured before the box carries real state.

## Consequences

**Positive.** Removes a half-built, powered-off, unbacked state plane; keeps the control plane free
of data-plane services and PCI scope; state is encrypted at rest by LUKS; simplest model for a
sole-operator pre-launch estate; ends the three-way `backend.tf` drift (AWS / pg / MinIO) by naming
one authoritative model.

**Negative / accepted.** Abandons native advisory locking — mitigated by single-operator discipline,
not by a mechanism; a laptop is a single point of failure — mitigated only if the off-host backup is
actually stood up and proven; supersedes a ratified change record, so the register must be re-statused.

**Risk if the backup control is skipped.** Then this ADR trades a distributed custody risk for a
local one and must not be accepted. The off-host encrypted state backup is a precondition, not a
follow-up.

## Alternatives considered

1. **PostgreSQL `pg` backend on the laptop (localhost).** Rejected — hosts a data-plane DB on the
   control plane; PCI-scope contamination; more moving parts than a sole operator needs.
2. **Keep the `pg` backend on prox01 VMID 205.** Rejected — the VM is stopped, cannot boot cleanly,
   has no backup, and the operator is retiring the prox01 Terraform VMs.
3. **HCP Terraform / Terraform Cloud.** Rejected — sends the most secret-bearing artifact off the
   EU on-prem boundary; contradicts the frozen-AWS / minimal-egress posture.
4. **MinIO `use_lockfile` / S3.** Rejected — needs Terraform ≥ 1.10 while the toolchain is pinned
   lower, and MinIO OSS was archived 2026-04-25 (see ADR-009 and the 2026-09-25 record).

## Compliance mapping

- **SOC 2 CC6.1 / ISO 27001 A.8.24** — state confidentiality at rest via LUKS full-disk encryption.
- **SOC 2 CC8.1 / ISO A.8.32** — change is executed through this ADR + a change issue with rollback.
- **ISO 27001 A.8.13 / AGENTS.md §0.2** — information segregation: control plane hosts no data plane.
- **GDPR Art. 32 / Art. 9** — special-category-adjacent secrets encrypted at rest and backed up off-host.
- **ISO 27001 A.8.10** — access deletion: retiring 205/207 removes their `allowed_sources` grants.

## Supersedes / re-status (owner acts, gated)

- [x] `docs/adr/ADR-001-terraform-state-backend.md` → Status: **Superseded by ADR-010**. — DONE: ADR-001 body §Status now reads "Superseded by ADR-010 (2026-12-17, #253)".
- [x] `docs/compliance/evidence/change-record-tf-runner-proxmox-20260925.md` (JOL-TFRUNNER-20260925-01)
      → append an erratum pointing to ADR-010 (do not rewrite the original body). — **DONE 2026-12-21**:
      §9 Erratum appended (supersession, backend pivot to `local`, VMID 206→207 correction, retired
      artifacts); original body retained verbatim per AGENTS.md §0.3.
- [x] `docs/adr/README.md` register row for ADR-001 updated; ADR-010 added. — DONE: README lists ADR-010 (Accepted, 2026-12-16) and the ADR-001 row re-statused to **Superseded by ADR-010**.

## Acceptance criteria before any merge

- [ ] Owner accepts this ADR (Status → Accepted).
- [ ] `terraform/environments/*/backend.tf` and `pbs-secure-backup/terraform/backend.tf` reconciled
      to `backend "local"`; stale AWS/MinIO blocks deleted or marked frozen (aligns with ADR-009).
- [ ] `ansible/roles/terraform_state_db` retired or de-scoped; `terraform_runner` role re-pointed
      at the laptop control host; `inventory/prod/hosts.yml` updated (tfstate-prod-01 / tf-runner
      entries removed under the gated subtask).
- [ ] Pre-destroy export of any VMID 205 state completed and proven (or "confirmed empty" recorded).
- [x] Off-host encrypted state backup scheduled and a restore proven once. — **CLOSED 2026-12-19**: `church-tfstate-backup.timer` (daily 03:15, `Persistent=true`) pulls `terraform.tfstate*` off the laptop into an encrypted restic repo (`/mnt/backup/church-tfstate`, repo `be4564cd3e`); `restic check` clean + `RESTORE-VERIFY PASS` byte-match (snapshot `db49a4cd`). Evidence: `docs/compliance/sops-age-key-custody-plan.md` §3b. **Residual (accepted):** off-host but SAME-SITE — site-loss RPO/RTO still OPEN, no off-site tier pre-launch (upgrade trigger: first real data / SLA). The dead AWS-path `backup-state.sh` is retired as a superseded tombstone.
- [x] LUKS header backup captured + passphrase escrowed. — **CLOSED 2026-12-18/19**: single-slot header `luks-header-terraform-20261218-final.img` (sha256 `0b8ca6ce…`) in dual custody (church DR-JOL stick + workstation `~/custody/`), byte-identical; Slot 0 `cryptsetup open --test-passphrase` rc=0 after reducing 3 keyslots to one; passphrase + restic repo key escrowed to the single sealed on-site-safe envelope (**owner-attested** — agent cannot verify physical paper). Evidence: `docs/compliance/sops-age-key-custody-plan.md` §3b rows for `terraform.jol.lan` and the church tfstate restic repo.

## Rollback

- **Before destroy:** rollback is trivial — do not destroy; leave 205/207 stopped.
- **After destroy, before cutover:** re-create the state VM from its snapshot (`qm restore` / the
  pre-destroy snapshot taken per §0.3) and restore state from the export dump.
- **After cutover to local state:** restore the last off-host encrypted `*.tfstate` backup into the
  project working copy and re-`terraform init`; revert the `backend.tf` / inventory / role diffs via
  `git revert` of the change PR. The signed pre-change snapshot + state export are the recovery point.

## Approver

[[@JourneyOfLife]]  Date: 2026-12-17  (Accepted)
