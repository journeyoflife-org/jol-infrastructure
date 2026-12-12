#!/usr/bin/env bash
# dry-run idiom '[ test ] && echo || run' is intentional; config vars are audit documentation
# shellcheck disable=SC2015,SC2034
# =============================================================================
# 03-disable-rpcbind.sh
# FINDING  : N-1 — rpcbind (port 111) bound to 0.0.0.0, unnecessary on a PBS appliance
# HOST     : pbs01  — RUNS ON: pbs01
# INVOKE   : ssh pbs01 'bash -s' < scripts/pbs01-remediation/03-disable-rpcbind.sh
#            add DRY_RUN=0 I_HAVE_A_CHANGE_TICKET=yes after signing CHG-pbs01-rpcbind
# PURPOSE  : systemctl disable --now rpcbind.socket rpcbind.service
# PRE-CHK  : abort if anything depends on rpcbind (NFS). PBS does not use it.
# ROLLBACK : systemctl enable --now rpcbind.socket rpcbind.service
# =============================================================================
set -euo pipefail
DRY_RUN="${DRY_RUN:-1}"
echo "[pbs01] target=$(hostname -f)  DRY_RUN=${DRY_RUN}  finding=N-1"
run(){ echo "[pbs01]# $*"; [ "$DRY_RUN" = "1" ] && echo "        (dry-run)" || "$@"; }
[ "$DRY_RUN" != "1" ] && [ "${I_HAVE_A_CHANGE_TICKET:-}" != "yes" ] && { echo "REFUSING: need I_HAVE_A_CHANGE_TICKET=yes"; exit 1; }

# --- dependency guard (read-only) -------------------------------------------
echo "[pbs01] dependents of rpcbind.socket:"
systemctl show -p RequiredBy --value rpcbind.socket 2>/dev/null || echo "  (unknown)"
echo "[pbs01] active NFS mounts (must be none to disable safely):"
if mount | grep -qE 'type nfs'; then
  echo "ABORT: NFS mounts present — rpcbind is required. Not disabling."; exit 1
fi
if systemctl is-active --quiet nfs-server nfs-client.target 2>/dev/null; then
  echo "ABORT: an NFS unit is active — investigate before disabling rpcbind."; exit 1
fi
echo "[pbs01] rpcbind pre-state:"; systemctl is-active rpcbind.socket rpcbind.service 2>&1 || true

# --- apply -------------------------------------------------------------------
run systemctl disable --now rpcbind.socket rpcbind.service

# --- POST-CHECK (fails closed) ----------------------------------------------
if [ "$DRY_RUN" != "1" ]; then
  if ss -tlnp | grep -q ':111 '; then
    echo "[pbs01] FAIL: :111 still listening. Re-enabling (rollback)."; systemctl enable --now rpcbind.socket rpcbind.service; exit 1
  fi
  en=$(systemctl is-enabled rpcbind.service 2>&1 || true)
  echo "[pbs01] PASS: :111 closed; rpcbind.service is-enabled=${en} (expect disabled/static)"
  if [ "$en" != "disabled" ] && [ "$en" != "static" ]; then echo "[pbs01] WARN: unexpected is-enabled=${en}"; fi
else
  echo "[pbs01] (dry-run) would assert: ss -tlnp shows no :111; is-enabled=disabled"
fi
echo "[pbs01] Rollback: systemctl enable --now rpcbind.socket rpcbind.service"
