# Architecture Decision Records (ADR)

| ADR | Title | Status | Date |
|-----|-------|--------|------|
| [ADR-001](ADR-001-terraform-state-backend.md) | Terraform State Backend (S3 + DynamoDB) | Superseded by ADR-010 | 2025-01-15 |
| [ADR-002](ADR-002-kubernetes-distribution.md) | Kubernetes Distribution (EKS) | Accepted | 2025-01-20 |
| [ADR-003](ADR-003-secrets-management.md) | Secrets Management (Vaultwarden + ESO) | Accepted | 2025-02-01 |
| [ADR-004](ADR-004-network-segmentation.md) | Network Segmentation (3-tier VPC) | Accepted | 2025-02-10 |
| [ADR-005](ADR-005-gitops-workflow.md) | GitOps Workflow | Accepted | 2025-02-15 |
| [ADR-006](ADR-006-monitoring-stack.md) | Monitoring Stack (Prometheus + Grafana + CloudWatch) | Accepted | 2025-03-01 |
| [ADR-007](ADR-007-descope-jol-core.md) | De-scope `jol-core` from Tier 0 | Accepted | 2026-09-19 |
| [ADR-008](ADR-008-pbs01-admin-ssh.md) | Admin SSH Reachability to the Backup Server (pbs01) | Proposed | 2026-10-22 |
| [ADR-009](ADR-009-descope-frozen-aws-tree.md) | De-scope the Frozen AWS Terraform Tree | Proposed (owner decision) | 2026-11-04 |
| [ADR-010](ADR-010-terraform-state-local-control-host.md) | Terraform State — Local Backend on the Control Host | Accepted | 2026-12-16 |
| [ADR-011](ADR-011-per-controller-control-planes.md) | Per-Controller Control Planes (Four Control Planes) | Accepted | 2026-12-17 |
| [ADR-012](ADR-012-single-operator-change-control.md) | Single-Operator Change Control (Supersedes the Enforced-Four-Eyes Claim) | Accepted (2026-12-30) | 2026-12-24 |
