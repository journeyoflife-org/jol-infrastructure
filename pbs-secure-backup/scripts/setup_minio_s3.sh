#!/usr/bin/env bash
#
# Phase 2 — MinIO offsite S3 target with WORM immutability (Object Lock).
#
# PURPOSE
#   Proxmox Backup Server can sync encrypted backup snapshots to any S3-compatible
#   store. MinIO provides the Ransomware-Resilience control: once a snapshot is
#   written under Object Lock in COMPLIANCE mode, it cannot be deleted or altered
#   by ANY principal — not even root — until the retention period expires.
#
# COMPLIANCE MAPPING
#   * Immutable offsite copy        -> ISO 22095 chain-of-custody, SOC 2 CC6.7 / CC7.4,
#                                      GDPR Art. 32(1)(c) "ability to restore availability"
#   * Compliance-mode retention     -> tamper-evident record; the ONLY control that
#                                      survives a full PBS host compromise
#   * Dedicated least-priv svc acct  -> ISO 27001 A.8.2, access scoped to one bucket
#
# =============================================================================
# RUNS ON: the Ubuntu 26.04 WORKSTATION (holds `mc` + network path to MinIO).
#          Target MinIO endpoint is named below via MINIO_ENDPOINT.
# =============================================================================
#
# HARD CONSTRAINT (learned the expensive way):
#   S3 Object Lock can ONLY be enabled on a bucket AT CREATION time, while the bucket
#   is empty. `mc mb --with-lock` is therefore mandatory; you cannot retrofit locking
#   onto an existing bucket. Re-run safety: this script aborts (does NOT silently skip)
#   if the bucket already exists WITHOUT locking, because that state is a compliance
#   failure that must be remediated deliberately, not papered over.
#
# Secrets come from the ENVIRONMENT, never from CLI arguments (shell-history exposure
# is forbidden by AGENTS.md §0.1).
#
set -Eeuo pipefail

# ---------------------------------------------------------------------------
# Configuration (override via environment)
# ---------------------------------------------------------------------------
MINIO_ENDPOINT="${MINIO_ENDPOINT:-http://10.10.10.30:9000}"   # named host, not a secret
MINIO_ALIAS="${MINIO_ALIAS:-pbs-offsite-s3}"
BUCKET="${PBS_OFFSITE_BUCKET:-pbs-offsite}"
SVC_ACCESS_KEY="${MINIO_SVC_ACCESS_KEY:-}"     # MUST be provided via env
SVC_SECRET_KEY="${MINIO_SVC_SECRET_KEY:-}"     # MUST be provided via env
RETENTION_DAYS="${PBS_WORM_RETENTION_DAYS:-35}" # >30d nightly cycle; keeps daily+weekly+monthly GFS alive
# Admin credentials used only to CREATE the service account; rotate after use.
MINIO_ADMIN_ACCESS_KEY="${MINIO_ADMIN_ACCESS_KEY:-}"
MINIO_ADMIN_SECRET_KEY="${MINIO_ADMIN_SECRET_KEY:-}"

log()  { printf '[%s] %s\n' "$(date -u +%H:%M:%SZ)" "$*"; }
die()  { printf 'ERROR: %s\n' "$*" >&2; exit 1; }

require() { command -v "$1" >/dev/null 2>&1 || die "'$1' is not installed (see README §Prerequisites)."; }

usage() {
  cat <<'USAGE'
Phase 2 — MinIO WORM offsite setup

  Required environment variables (never passed as arguments):
    MINIO_ADMIN_ACCESS_KEY   admin key used to provision the service account
    MINIO_ADMIN_SECRET_KEY   admin secret
    MINIO_SVC_ACCESS_KEY     access key for the NEW pbs-sync service account
    MINIO_SVC_SECRET_KEY     secret for the NEW pbs-sync service account

  Optional overrides:
    MINIO_ENDPOINT           default http://10.10.10.30:9000
    PBS_OFFSITE_BUCKET       default pbs-offsite
    PBS_WORM_RETENTION_DAYS  default 35 (compliance-mode retention)

  Usage:
    MINIO_ADMIN_ACCESS_KEY=... MINIO_ADMIN_SECRET_KEY=... \
    MINIO_SVC_ACCESS_KEY=...   MINIO_SVC_SECRET_KEY=... \
    bash scripts/setup_minio_s3.sh
USAGE
}

# ---------------------------------------------------------------------------
# Preflight
# ---------------------------------------------------------------------------
if [[ "${1:-}" == "-h" || "${1:-}" == "--help" ]]; then usage; exit 0; fi

require mc
[[ -n "$MINIO_ADMIN_ACCESS_KEY" && -n "$MINIO_ADMIN_SECRET_KEY" ]] \
  || { usage; die "admin credentials missing in environment"; }
[[ -n "$SVC_ACCESS_KEY" && -n "$SVC_SECRET_KEY" ]] \
  || { usage; die "service-account credentials missing in environment"; }

log "Registering MinIO admin alias '$MINIO_ALIAS' -> $MINIO_ENDPOINT"
mc alias set "$MINIO_ALIAS" "$MINIO_ENDPOINT" "$MINIO_ADMIN_ACCESS_KEY" "$MINIO_ADMIN_SECRET_KEY" >/dev/null

# ---------------------------------------------------------------------------
# 1 + 2. Create bucket WITH Object Lock + Versioning (both are set at creation)
# ---------------------------------------------------------------------------
# `--with-lock` implicitly enables Versioning (S3 requires versioning for Object Lock),
# so steps 1 and 2 of the spec are satisfied atomically at creation.
if mc stat "$MINIO_ALIAS/$BUCKET" >/dev/null 2>&1; then
  log "Bucket '$BUCKET' already exists — verifying Object Lock is actually ON"
  # `mc retention info` fails when locking is absent -> a hard stop, not a warning.
  if ! mc retention info "$MINIO_ALIAS/$BUCKET" >/dev/null 2>&1; then
    die "Bucket '$BUCKET' exists WITHOUT Object Lock. S3 cannot retrofit locking. \
         Create a new bucket and repoint the PBS remote, or destroy+recreate (loses offsite history)."
  fi
  log "  ✓ Object Lock confirmed on existing bucket"
else
  log "Creating bucket '$BUCKET' with Versioning + Object Lock (--with-lock)"
  mc mb --with-lock "$MINIO_ALIAS/$BUCKET"
fi

# Default WORM retention in COMPLIANCE mode (Governance mode is admin-overridable and
# therefore NOT acceptable for ransomware-resilience — compliance is the whole point).
log "Setting default COMPLIANCE-mode retention to ${RETENTION_DAYS} days"
mc retention set --default --mode compliance "${RETENTION_DAYS}d" "$MINIO_ALIAS/$BUCKET"
mc retention info "$MINIO_ALIAS/$BUCKET" || true

# ---------------------------------------------------------------------------
# 3. Dedicated least-privilege service account (read/write to THIS bucket ONLY)
# ---------------------------------------------------------------------------
POLICY_FILE="$(mktemp)"
trap 'rm -f "$POLICY_FILE"' EXIT
# Restriction: actions are the backup push/pull verbs; Resource is namespaced to the
# single bucket + its objects. No ListAllMyBuckets, no admin, no cross-bucket access.
cat > "$POLICY_FILE" <<JSON
{
  "Version": "2012-10-17",
  "Statement": [
    {
      "Sid": "PbsSyncThisBucketOnly",
      "Effect": "Allow",
      "Action": [
        "s3:GetObject", "s3:PutObject", "s3:DeleteObject",
        "s3:ListBucket", "s3:GetBucketLocation",
        "s3:GetObjectRetention", "s3:PutObjectRetention",
        "s3:GetObjectLegalHold", "s3:PutObjectLegalHold"
      ],
      "Resource": [
        "arn:aws:s3:::${BUCKET}",
        "arn:aws:s3:::${BUCKET}/*"
      ]
    }
  ]
}
JSON

log "Attaching scoped policy 'pbs-sync-policy'"
mc admin policy create "$MINIO_ALIAS" pbs-sync-policy "$POLICY_FILE" 2>/dev/null \
  || log "  (policy already exists -> reusing)"

log "Creating service account under root for PBS sync"
mc admin user svcacct add "$MINIO_ALIAS" root \
  --access-key "$SVC_ACCESS_KEY" \
  --secret-key "$SVC_SECRET_KEY" \
  --policy pbs-sync-policy

log "Done. Service account ready."
cat <<EOF

Give these to the PBS S3 remote (Web UI: Configuration -> Remotes -> New S3):
  endpoint    : $MINIO_ENDPOINT
  region      : us-east-1
  access key  : $SVC_ACCESS_KEY
  secret key  : (the MINIO_SVC_SECRET_KEY you supplied)
  bucket      : $BUCKET

Retention default: ${RETENTION_DAYS} days, COMPLIANCE mode (immutable, tamper-proof).
EOF
