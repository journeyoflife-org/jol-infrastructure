# -----------------------------------------------------------------------------
# backend.tf — Terraform state backend
#
# CURRENT: local backend. STATE IS WRITTEN TO ./terraform.tfstate ON THIS WORKSTATION.
#   That file WILL contain the PVE connection material and (if you uncomment the storage
#   resources) the per-tenant PBS tokens. It is git-ignored (see ../.gitignore) and MUST
#   NEVER be committed. Treat the local .tfstate as a secret-bearing artifact.
# -----------------------------------------------------------------------------

terraform {
  backend "local" {
    path = "terraform.tfstate"
  }

  # ---------------------------------------------------------------------------
  # MIGRATION PATH — MinIO S3 remote backend with real state LOCKING.
  #
  # Why move: a local backend gives you no locking and no offsite copy of state. Two
  # operators (or a CI runner + a human) applying concurrently corrupt state. For a
  # compliance-relevant control plane, state must be (a) shared, (b) locked, (c) backed
  # up immutably — the same WORM guarantee you bought for the backups in Phase 2.
  #
  # MinIO speaks the S3 protocol AND supports Terraform's native lockless-table locking
  # via `use_lockfile` — this is the MinIO-specific mechanism that replaces AWS DynamoDB.
  # Do NOT copy the generic AWS example that assumes a DynamoDB `lock_table`; MinIO has
  # no Dynamo, so `use_lockfile = true` is what actually gives you a lock (an object-based
  # lock written back into the same bucket).
  #
  # Steps:
  #   1. Create a DEDICATED bucket `tf-state` (separate from `pbs-offsite`) WITH Object
  #      Lock (reuse scripts/setup_minio_s3.sh pattern, bucket=tf-state). Server-side
  #      encryption (SSE-S3/SSE-KMS) must be on so state-at-rest is protected.
  #   2. Provision a MinIO service account scoped to `tf-state` only.
  #   3. Replace the backend block above with the one below and run `terraform init -migrate-state`.
  #
  # terraform {
  #   backend "s3" {
  #     # RUNS ON: workstation. Endpoint is MinIO, region is a required placeholder.
  #     skip_credentials_validation = true
  #     skip_metadata_api_check     = true
  #     skip_region                 = true
  #     skip_requesting_account_id  = true
  #     s3_use_path_style           = true          # MinIO requires path-style addressing
  #     shared_credentials_files    = []            # supply via AWS_ACCESS_KEY_ID/SECRET env
  #     region                      = "us-east-1"
  #     endpoint                    = "10.10.10.30:9000"
  #     bucket                      = "tf-state"
  #     key                         = "pbs-secure-backup/terraform.tfstate"
  #     encrypt                     = true          # state-at-rest (GDPR Art. 32)
  #     use_lockfile                = true          # <-- MinIO object-based LOCKING
  #   }
  # }
  #
  # Compliance note: `terraform init -migrate-state` copies the (secret-bearing) local
  # state into the encrypted bucket, then the plaintext local file should be shredded.
  # Never print `terraform output -json` or `terraform show -json` to a shared transcript
  # once tokens live in state.
  # ---------------------------------------------------------------------------
}
