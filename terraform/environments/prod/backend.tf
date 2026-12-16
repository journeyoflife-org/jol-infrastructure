# =============================================================================
# Environment: prod — Terraform Backend (S3 + DynamoDB)
# SOC 2 CC8.1 — State encrypted at rest, locked via DynamoDB
# =============================================================================

terraform {
  # ADR-010 (#253): state lives on the control host terraform.jol.lan (10.60.60.33)
  # with a LOCAL backend, encrypted at rest by LUKS; off-host backup is mandatory.
  # Supersedes ADR-001 (S3+DynamoDB) and JOL-TFRUNNER-20260925-01 (PostgreSQL pg).
  backend "local" {
    path = "terraform.tfstate"
  }
}
