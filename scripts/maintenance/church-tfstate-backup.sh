#!/usr/bin/env bash
# =============================================================================
# church-tfstate-backup.sh — off-host backup of church control-plane state
#
# RUNS ON: the operator WORKSTATION (jol@ubuntu). It PULLS terraform.tfstate*
#          FROM the church laptop (terraform.jol.lan, which runs sshd) over the
#          existing workstation->laptop SSH, and stores an ENCRYPTED restic repo
#          on the workstation's dedicated backup disk (/mnt/backup).
#
# WHY PULL (not push): the workstation does not run an inbound SSH server, and it
#          is the host that already holds the custody stick and the main restic
#          repo — opening inbound sshd there would add attack surface for no gain.
#          Pulling reuses a path that is proven to work; the backup still leaves
#          the laptop, which is the whole point (ADR-010 compensating control).
#
# FAILURE DOMAIN: off-HOST (different chassis from the laptop) = the mandatory
#          ADR-010 control. It is SAME-SITE, so site-loss RPO/RTO is NOT met by
#          this alone — record it as off-host only until an off-site tier exists.
#
# GATED / INERT BY DESIGN: unless TFSTATE_BACKUP_ENABLED=1 is set in
#          /etc/church-tfstate-backup/env, the script logs a NOT-CONFIGURED line
#          and exits 0. It never points at a fake host.
# =============================================================================
set -euo pipefail

# --- config (env-file overridable; defaults are the workstation pull model) ---
TFSTATE_BACKUP_ENABLED="${TFSTATE_BACKUP_ENABLED:-0}"
TFSTATE_LAPTOP="${TFSTATE_LAPTOP:-jol@10.60.60.33}"          # ssh source (laptop runs sshd)
TFSTATE_SRC_DIR="${TFSTATE_SRC_DIR:-/opt/projects/church}"    # church repo root ON THE LAPTOP
TFSTATE_RESTIC_REPO="${TFSTATE_RESTIC_REPO:-/mnt/backup/church-tfstate}"  # local encrypted repo
TFSTATE_RESTIC_PASS_FILE="${TFSTATE_RESTIC_PASS_FILE:-${HOME:-/root}/.config/church-tfstate-backup/restic.pass}"
STAGE="${STAGE_DIR:-${HOME:-/var/tmp}/church-tfstate-stage}"
KEEP_WITHIN="${KEEP_WITHIN:-100d}"                            # retain state for ~100 days
SSH_OPTS="-o BatchMode=yes -o StrictHostKeyChecking=accept-new"

log() { printf '%s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$*"; }

# --- gate: inert until explicitly enabled after provisioning ---
if [ "$TFSTATE_BACKUP_ENABLED" != "1" ]; then
  log "NOT-CONFIGURED: set TFSTATE_BACKUP_ENABLED=1 in /etc/church-tfstate-backup/env to activate."
  log "ACTIONS OWED: create the pass file, mkdir the repo dir, install units, escrow the pass."
  exit 0
fi

# --- preconditions ---
if ! mountpoint -q /mnt/backup; then
  log "ENDPOINT ABSENT: /mnt/backup is not mounted; skipping (backup target not present)."; exit 0
fi
[ -r "$TFSTATE_RESTIC_PASS_FILE" ] || { log "FATAL: pass file $TFSTATE_RESTIC_PASS_FILE unreadable"; exit 1; }
command -v restic >/dev/null || { log "FATAL: restic not installed"; exit 1; }
command -v rsync  >/dev/null || { log "FATAL: rsync not installed"; exit 1; }
install -d -m 700 "$STAGE"

# --- pull only state-shaped files from the laptop (keeps directory layout) ---
rsync -a -e "ssh $SSH_OPTS" \
  --include='**/terraform.tfstate' \
  --include='**/terraform.tfstate.backup' \
  --include='*/' --exclude='*' \
  "${TFSTATE_LAPTOP}:${TFSTATE_SRC_DIR}/" "${STAGE}/" || log "WARN: rsync pull non-zero (source may be empty pre-first-apply)"

mapfile -t present < <(find "$STAGE" -type f -name 'terraform.tfstate' 2>/dev/null | sort)
if [ "${#present[@]}" -eq 0 ]; then
  log "NO STATE YET: no terraform.tfstate under ${TFSTATE_LAPTOP}:${TFSTATE_SRC_DIR}; nothing to back up (expected pre-first-apply)."
  exit 0
fi

export RESTIC_PASSWORD_FILE="$TFSTATE_RESTIC_PASS_FILE"

# --- init destination once (idempotent) ---
if ! restic -r "$TFSTATE_RESTIC_REPO" cat config >/dev/null 2>&1; then
  log "initialising off-host restic repo $TFSTATE_RESTIC_REPO"
  restic -r "$TFSTATE_RESTIC_REPO" init
fi

# --- backup ---
log "backing up ${#present[@]} state file(s) to $TFSTATE_RESTIC_REPO"
restic -r "$TFSTATE_RESTIC_REPO" backup --tag church-tfstate "$STAGE"

# --- verify (integrity + a restore round-trip; never trust the backup banner) ---
log "restic check (read-data subset)"
restic -r "$TFSTATE_RESTIC_REPO" check --read-data-subset=2%
snap="$(restic -r "$TFSTATE_RESTIC_REPO" snapshots --tag church-tfstate --json | jq -r '.[-1].short_id')"
if [ -z "$snap" ] || [ "$snap" = "null" ]; then log "FATAL: no snapshot id after backup"; exit 1; fi
tmp="$(mktemp -d)"
restic -r "$TFSTATE_RESTIC_REPO" restore "$snap" -t "$tmp" >/dev/null
newest_local="${present[0]}"
restored="$(find "$tmp" -name 'terraform.tfstate' | head -1)"
if [ -n "$restored" ] && cmp -s "$newest_local" "$restored"; then
  log "RESTORE-VERIFY PASS: snapshot $snap byte-matches live state"
else
  log "FATAL: restore round-trip mismatch (snapshot $snap)"; rm -rf "$tmp"; exit 1
fi
rm -rf "$tmp"

# --- retention (prune, but never the only snapshot) ---
restic -r "$TFSTATE_RESTIC_REPO" forget --keep-within "$KEEP_WITHIN" --keep-last 1 --prune
log "OK: church state pulled off the laptop and restore-verified on the workstation (snapshot $snap)"
