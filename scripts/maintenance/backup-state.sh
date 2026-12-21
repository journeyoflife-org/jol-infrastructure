#!/usr/bin/env bash
# =============================================================================
# Terraform State Backup — RETIRED / SUPERSEDED (ADR-010, #253)
#
# This script backed up state from the frozen AWS S3 backend
# (s3://jol-terraform-state-<env>) that ADR-001 defined and ADR-010 superseded.
# The fleet is 100% on-prem on a LOCAL backend (backend "local" in
# terraform/environments/*/backend.tf and pbs-secure-backup/terraform/backend.tf);
# that S3 bucket does not exist, so this script backs up NOTHING live and is a
# foot-gun if run (it either errors against a dead endpoint or silently no-ops).
#
# The LIVE off-host church state backup is:
#   scripts/maintenance/church-tfstate-backup.sh  (+ .service / .timer / .env.example)
# It PULLS terraform.tfstate* from the church control host terraform.jol.lan
# (10.60.60.33) into an ENCRYPTED restic repo on the workstation backup disk
# (/mnt/backup/church-tfstate) and restore-verifies every run.
# Serving-proven 2026-12-19 (repo be4564cd3e, snapshot db49a4cd,
# "RESTORE-VERIFY PASS" byte-match); timer church-tfstate-backup.timer daily 03:15.
# Evidence: docs/compliance/sops-age-key-custody-plan.md §3b.
#
# Retained as a tombstone for history (AGENTS.md §0.3 — no silent deletion).
# It refuses to run so the dead AWS path can never be re-triggered by accident.
# =============================================================================
set -euo pipefail

echo "RETIRED: backup-state.sh is superseded by church-tfstate-backup.sh (ADR-010, #253)." >&2
echo "The AWS S3 backend it targeted is frozen/absent — it backs up nothing live." >&2
echo "Run instead:  scripts/maintenance/church-tfstate-backup.sh  (on the workstation)" >&2
exit 64  # EX_USAGE — fail loudly; never silently no-op against a dead backend
