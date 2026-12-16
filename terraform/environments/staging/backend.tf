# =============================================================================
# Environment: staging — Terraform Backend (S3 + DynamoDB)
# SOC 2 CC8.1 — State encrypted at rest, locked via DynamoDB
# =============================================================================

terraform {
  # ADR-010 (#253): local backend on the control host (LUKS-encrypted at rest).
  # Supersedes ADR-001 (S3+DynamoDB) and JOL-TFRUNNER-20260925-01 (PostgreSQL pg).
  backend "local" {
    path = "terraform.tfstate"
  }
}
