#!/usr/bin/env bash
# =============================================================================
# church-tfstate-backup.sh — off-host backup of church control-plane state
#
# RUNS ON: the laptop (terraform.jol.lan, 10.60.60.33) — the CHURCH control
#          plane per ADR-011 Option A. Ships Terraform/OpenTofu state and
#          Ansible vault files OFF the laptop via restic (client-side encrypted).
#
# WHY: ADR-010 made local state acceptable for church ONLY under this mandatory
#      compensating control. A laptop is disposable; state that lives only there
#      recreates the pbs01.enc single-point-of-loss class.
#
# GATED / INERT BY DESIGN: if TFSTATE_RESTIC_REPO is unset the script logs an
#      explicit LOCAL-ONLY line and exits 0 — it never silently "succeeds" as if
#      it backed up. The off-host endpoint is an owner decision (see header of
#      the systemd unit); filling that one env var activates the control.
# =============================================================================
set -euo pipefail

# --- config (owner-provisioned) ---
# Off-host restic repo. Any restic backend works; only the URI is a decision:
#   sftp://backup@<host>/<path>   (e.g. pbs01 or a church VM)   |   rest:  |   a mounted path
TFSTATE_RESTIC_REPO="${TFSTATE_RESTIC_REPO:-}"
# Client-side encryption password FILE (never a literal, never in argv/history).
TFSTATE_RESTIC_PASS_FILE="${TFSTATE_RESTIC_PASS_FILE:-/root/.config/church-tfstate-backup/restic.pass}"
# Paths on the laptop that hold state. Adjust to the actual church repo root(s).
STATE_SOURCES=( "${TFSTATE_SOURCES_DIR:-/opt/projects/church}" )

log() { printf '%s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$*"; }

# --- gate: inert until the off-host target is provisioned ---
if [ -z "$TFSTATE_RESTIC_REPO" ]; then
  log "LOCAL-ONLY: TFSTATE_RESTIC_REPO is unset; off-host state backup NOT configured."
  log "ACTIONS OWED: pick the off-host repo, restic init it ONCE, escrow the pass file, set Environment= in the unit."
  exit 0
fi

# --- preconditions ---
[ -r "$TFSTATE_RESTIC_PASS_FILE" ] || { log "FATAL: pass file $TFSTATE_RESTIC_PASS_FILE unreadable"; exit 1; }
command -v restic >/dev/null || { log "FATAL: restic not installed"; exit 1; }

# collect only files that exist and are state-shaped (tfstate + backups + plans excluded)
mapfile -t present < <(for d in "${STATE_SOURCES[@]}"; do
  [ -d "$d" ] && find "$d" -type f \( -name 'terraform.tfstate' -o -name 'terraform.tfstate.backup' \) 2>/dev/null
done)
if [ "${#present[@]}" -eq 0 ]; then
  log "NO STATE YET: no terraform.tfstate* under ${STATE_SOURCES[*]}; nothing to back up (expected pre-first-apply)."
  exit 0
fi

export RESTIC_PASSWORD_FILE="$TFSTATE_RESTIC_PASS_FILE"

# --- init destination once (idempotent) ---
if ! restic -r "$TFSTATE_RESTIC_REPO" cat config >/dev/null 2>&1; then
  log "initialising off-host restic repo"
  restic -r "$TFSTATE_RESTIC_REPO" init
fi

# --- backup ---
log "backing up ${#present[@]} state file(s) to off-host repo"
restic -r "$TFSTATE_RESTIC_REPO" backup --tag church-tfstate "${STATE_SOURCES[@]}"

# --- verify (integrity + a restore round-trip; never trust the backup banner) ---
log "restic check (read-data subset)"
restic -r "$TFSTATE_RESTIC_REPO" check --read-data-subset=2%
snap="$(restic -r "$TFSTATE_RESTIC_REPO" snapshots --tag church-tfstate --json | jq -r '.[-1].short_id')"
[ -n "$snap" ] && [ "$snap" != "null" ] || { log "FATAL: no snapshot id after backup"; exit 1; }
tmp="$(mktemp -d)"
restic -r "$TFSTATE_RESTIC_REPO" restore "$snap" -t "$tmp" >/dev/null
# compare newest local state against the restored copy (byte equality)
newest_local="$(printf '%s\n' "${present[@]}" | grep -m1 'terraform.tfstate$' || true)"
if [ -n "$newest_local" ]; then
  restored="$(find "$tmp" -name 'terraform.tfstate' | head -1)"
  if [ -n "$restored" ] && cmp -s "$newest_local" "$restored"; then
    log "RESTORE-VERIFY PASS: snapshot $snap byte-matches live state"
  else
    log "FATAL: restore round-trip mismatch (snapshot $snap)"; rm -rf "$tmp"; exit 1
  fi
fi
rm -rf "$tmp"

# --- retention (prune, but never the only snapshot) ---
restic -r "$TFSTATE_RESTIC_REPO" forget --keep-daily 14 --keep-weekly 8 --prune
log "OK: church state backed up off-host and restore-verified (snapshot $snap)"
