# jol-infrastructure

Infrastructure and DevOps configuration for **Journey of Life** (JOL) — the Roman Catholic digital
mission platform. This repository is the fleet's OS hardening, monitoring, networking, VM
provisioning, policy-as-code and CI-gate layer.

> **What this platform actually is (corrected 2026-11-01, finding F-36).** Everything runs
> **on-prem**: Proxmox VE hypervisors, Proxmox Backup Server, and bare-metal Linux hosts on a
> zero-trust VLAN design. **There is no AWS account and no EKS cluster.** The previous version of this
> file described the repo as "built on AWS, EKS, and Helm" with a three-VPC diagram and a bootstrap
> sequence that never ran — that was a leftover from the original draft, and `AGENTS.md` §2.5 carried
> it as a `DRIFT ALERT` tracked item. The authoritative runtime facts are `docs/servers/*.md` and
> `inventory/prod/`; `AGENTS.md` is authoritative for the cross-repo fleet map.

**Priority rule**: this repo is SECONDARY — it never contains application logic. Application behaviour
lives in the PRIMARY repos (`jol-rag-server`, `jol-hub`, `jol-mcp-servers`, …). See `AGENTS.md` §1.

## Runtime topology (measured, not planned)

| Host | Form | Role | Authoritative doc |
|------|------|------|-------------------|
| `llm-prod-lt01` | bare metal, VLAN 30 | Ollama 0.32.6, `qwen3:30b` aliased `mistral-7b-instruct`, CPU-only | `docs/servers/llm-prod-lt01.md` |
| `rag-prod-lt01` | VMID 100, VLAN 40 | RAG stack (Qdrant/Redis/MinIO/FastAPI) under Docker Compose | `docs/servers/rag-prod-lt01.md` |
| `mcp-prod-lt01` | VMID 101, VLAN 40 | MCP tool servers, stdio only | `docs/servers/mcp-prod-lt01.md` |
| `her-prod-lt01` | VMID 102, VLAN 40 | Hermes agent runtime contracts | `docs/servers/her-prod-lt01.md` |
| `pve-prod-hv01` | hypervisor | runs VMIDs 100/101/102 + config-archive/watchdog | `docs/servers/pve-prod-hv01.md` |
| `pbs01` | backup server | off-host backups, client-side encrypted, namespace `jol-hv01` | `docs/servers/pbs01.md` |
| `prox01` | hypervisor | terraform state DB (VMID 205) + CI runner (VMID 206), pilot VMs | `docs/servers/prox01.md` |

Inventory groups that actually exist: `llm`, `hypervisors`, `backup`, `ai_services`, `tf_runner`,
`tf_state_db` (`inventory/prod/hosts.yml`).

## Repository layout

```
jol-infrastructure/
├── .github/          # CI workflows (pinned by SHA), CODEOWNERS, templates
├── ansible/          # playbooks + roles: hardening, provisioning, tf-runner/state-db
├── inventory/prod/   # hosts.yml + group_vars/ + host_vars/ (Ansible Vault; never secret VALUES)
├── llm/              # LLM host deployment assets (split rule: jol-llm owns docs/manifests/tests)
├── policies/         # opa/ (rego + tests), checkov/, tfsec/ (legacy config)
├── scripts/          # bootstrap/ maintenance/ audit/ network/ provisioning/ security/ utils/
├── terraform/        # LEGACY AWS-era modules — frozen, never applied (see below)
├── kubernetes/       # base/ overlays/ rbac/ network-policies/ policies/ (pilot VLAN manifests)
├── helm/             # charts/ environments/ library/
└── docs/             # adr/ architecture/ servers/ runbooks/ compliance/ audit/ security/ network/
```

## Validation gates

Run from the repo root. `make check-tools` now compares **floors** for real
(it previously printed a minimum and never checked it — finding F-37):

```bash
make check-tools        # mandatory tool floors; AWS-era tools are advisory
make lint               # lint-yaml (strict, two-pass) + lint-shell + lint-terraform
                        # + lint-terraform-fmt + lint-changelog + lint-stamps
make test-gates         # host-free fixtures for every watchdog gate (must be able to fail)
make opa-test opa-fmt   # policy-as-code
make validate           # everything above plus fmt/helm-lint/checkov/trivy
```

CI (`infra-validate.yml`) is the enforcement point and runs: `changelog-guard`
(CC8.1 row structure + record-stamp integrity + gate fixtures), TruffleHog, Checkov
(plus `terraform fmt -check`, added for F-34), Trivy, OPA, ShellCheck,
`yaml-lint` (added for F-35), Helm lint, and dependency review. Actions are pinned to commit SHAs.

Two repo-local structural controls exist because compliance records were once silently unreadable:

- `scripts/maintenance/check-changelog-table.py` — a `CHANGELOG.md` row must have exactly 6 delimiters
  (an unescaped `|` inside a cell splits the row, and GFM then **drops the excess cells**, so the tail
  of the record — normally the evidence citation — is rendered nowhere at all: issue #134. Until
  2026-11-12 this was described as rows splitting "into phantom columns", which is wrong: the table
  keeps the header's width and loses content), and a production-scope row
  must name a real issue (F-19, shrink-only grandfathering baseline).
- `scripts/maintenance/check-record-stamps.py` — every stamp labelled `Z` must be a real UTC instant
  that had already happened when the record was written (37 tz-hybrid stamps were corrected: issue #137,
  finding F-12). Quoted-not-asserted values are marked with the `stamp-quoted` token.

## Secrets

Ansible Vault (`group_vars/`, `host_vars/`), SOPS + age for committed encrypted files (ADR-003
amendment), Proxmox cloud-init for VM bootstrap, Vaultwarden for runtime retrieval. GitHub Secrets are
only for CI tokens. Credentials are never CLI arguments (shell history) and never committed.
See `docs/architecture/secret-flow.md` and AGENTS.md §0.1.

## Change control (SOC 2 CC8.1)

Every production change: GitHub issue with a rollback plan → Proxmox snapshot
(`qm snapshot <vmid> pre-<change>-<timestamp>`) → `.bak.<timestamp>` of every file touched → a
`CHANGELOG.md` row with evidence references → `docs/servers/<host>.md` Change History row. Installed
scripts are compared against the repo by digest (§3d of
`docs/runbooks/hv01-storage-backup-reconfiguration.md`), because three separate findings in this
thread were "a fix that was never installed". Evidence artifacts: `docs/compliance/evidence/`.

## Compliance

| Framework | Claimed here | Where the proof lives |
|-----------|--------------|-----------------------|
| SOC 2 Type II | CC6.1, CC6.6, CC7.1/CC7.2, CC8.1 | `docs/compliance/change-control-cc81.md`, `CHANGELOG.md`, `docs/compliance/evidence/` |
| GDPR | Art. 5(1)(e)/(f), Art. 9 (special-category), Art. 17, Art. 32/33 | `docs/compliance/`, erasure log, auditd watches, ADR-004 network segmentation |
| ISO 27001:2022 | A.5.17, A.8.4, A.8.8, A.8.13, A.12.1.2 | control mapping in `docs/audit/`, org-segregation records |

Per AGENTS.md §0.4, nothing here is declared operational until the corresponding checkbox in
`AGENTS.md` §2.5 is verified with a command output; unverifiable items are marked
`⚠ UNVERIFIED — manual check required` rather than assumed.

## Legacy: `terraform/` (AWS) — frozen, never applied

`terraform/bootstrap|modules|environments/{dev,staging,prod}` and `scripts/bootstrap/02-04` create S3
state buckets, EKS clusters and AWS monitoring. **None of it has ever been applied** — the provider
pins are commented `frozen — Proxmox-only, never deployed to AWS`, and dependabot ignores
`hashicorp/aws` 6.x for that reason. They are retained for reference while a deprecation decision is
open; treat `checkov`/`trivy` results on that subtree as scanning dead weight, not production config.

### Known documentation drift, recorded not silently fixed

`docs/adr/ADR-001-terraform-state-backend.md` (S3 + DynamoDB) and
`docs/adr/ADR-002-kubernetes-distribution.md` (Amazon EKS) still read **Status: Accepted** while the
platform uses a PostgreSQL state backend on `prox01` (VMID 205) and has no managed cluster. Superseding
an ADR is an architecture decision, not a mechanical edit, so it is raised as a finding here instead of
being rewritten in place. See also ADR-007 (`jol-core` de-scoped) and ADR-008 (PBS admin SSH path) for
the current, live decisions.

## Documentation

- [AGENTS.md](AGENTS.md) — fleet map, per-repo constraints, audit checklists
- [ADRs](docs/adr/) · [architecture](docs/architecture/) · [server docs](docs/servers/) ·
  [runbooks](docs/runbooks/) · [network port table](docs/network/dell-n2048-port-table.md)
- [CONTRIBUTING.md](CONTRIBUTING.md) · [SECURITY.md](SECURITY.md) (P1 response 4 h; GDPR notification
  72 h) · [tool versions](docs/dev-setup/tool-versions.md) · [CHANGELOG.md](CHANGELOG.md)

## License

See [LICENSE](LICENSE).
