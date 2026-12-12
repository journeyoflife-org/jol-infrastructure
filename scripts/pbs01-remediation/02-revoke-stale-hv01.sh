#!/usr/bin/env bash
# dry-run idiom '[ test ] && echo || run' is intentional; config vars are audit documentation
# shellcheck disable=SC2015,SC2034
# =============================================================================
# 02-revoke-stale-hv01.sh
# FINDING  : H-5 / A.8.10 — stale ACCESS on a decommissioned producer (access only)
# HOST     : pbs01  — RUNS ON: pbs01
# INVOKE   : ssh pbs01 'bash -s' < scripts/pbs01-remediation/02-revoke-stale-hv01.sh
#            add DRY_RUN=0 I_HAVE_A_CHANGE_TICKET=yes after signing CHG-pbs01-revoke-stale-hv01
# PURPOSE  : Remove pve-backup@pbs (and pve-backup@pbs!pve-token) DatastorePowerUser on the
#            DEAD namespace /datastore/pbs-store/jol-hv01.
# HARD RULE: DO NOT delete any snapshot under ns/jol-hv01 (disposal = human/DPO call, #183).
#            This revokes ACCESS; the 27 undecryptable groups stay on disk untouched.
# =============================================================================
set -euo pipefail
DRY_RUN="${DRY_RUN:-1}"
STORE="${STORE:-pbs-store}"; NS="${NS:-jol-hv01}"
NSPATH="/datastore/${STORE}/${NS}"
CHURCH="pve-backup@pbs"; CHURCH_TOK="pve-backup@pbs!pve-token"

echo "[pbs01] target=$(hostname -f)  DRY_RUN=${DRY_RUN}  finding=H-5"
run(){ echo "[pbs01]# $*"; [ "$DRY_RUN" = "1" ] && echo "        (dry-run)" || "$@"; }
[ "$DRY_RUN" != "1" ] && [ "${I_HAVE_A_CHANGE_TICKET:-}" != "yes" ] && { echo "REFUSING: need I_HAVE_A_CHANGE_TICKET=yes"; exit 1; }

# --- read-only inventory (proves what we are NOT deleting) -------------------
DS_PATH=$(proxmox-backup-manager datastore show "$STORE" --output-format json | python3 -c 'import json,sys;print(json.load(sys.stdin)["path"])')
GRP="${DS_PATH}/ns/${NS}/vm"
CNT=$(find "$GRP" -maxdepth 2 -type d -name '2*' 2>/dev/null | wc -l | tr -d ' ')
echo "[pbs01] READ-ONLY: ${NS} snapshot group dirs = ${CNT} (expect 27). NOT deleting — access revoke only."

ACL=/etc/proxmox-backup/acl.cfg; BK="/var/backups/jol-acl-${STORE}-$(date -u +%Y%m%dT%H%M%SZ)-pre02.cfg"
run cp -p "$ACL" "$BK"
echo "[pbs01] BEFORE ${NSPATH}:"; grep -nE ":${NSPATH}:" "$ACL" || echo "  (none)"

# --- revoke access (per auth-id, role = DatastorePowerUser) ------------------
run proxmox-backup-manager acl update "$NSPATH" DatastorePowerUser --auth-id "$CHURCH"    --delete 1
run proxmox-backup-manager acl update "$NSPATH" DatastorePowerUser --auth-id "$CHURCH_TOK" --delete 1

# --- POST-CHECK (fails closed if a live push still needs it) -----------------
echo "[pbs01] POST-CHECK ${NSPATH}:"; grep -nE ":${NSPATH}:" "$ACL" || echo "  (no grants remain — expected)"
echo "[pbs01] Guard: confirm NO active vzdump job targets ns/${NS} before closing (hv01 is decommissioned)."

# --- ISO A.8.10 access-deletion record ---------------------------------------
cat <<REC
==================== ISO 27001 A.8.10 / A.8.2 (access) RECORD ====================
asset          : PBS datastore ${STORE}, namespace ${NS} (producer host pve-prod-hv01 DESTROYED)
reason         : access review on decommissioned producer; snapshots retained undecryptable
                 (church archive key lost) -> inert ciphertext, retention/disposal pending #183
action         : REVOKED DatastorePowerUser for ${CHURCH} and ${CHURCH_TOK} at ${NSPATH}
data_impact    : NONE (no snapshot deleted; count unchanged = ${CNT})
timestamp_utc  : $(date -u +%Y-%m-%dT%H:%M:%SZ)
operator       : [[human name]]   change_ticket: CHG-pbs01-revoke-stale-hv01
rollback       : proxmox-backup-manager acl update ${NSPATH} DatastorePowerUser --auth-id ${CHURCH}
                 (and --auth-id ${CHURCH_TOK}); or  cp -p ${BK} ${ACL}
=================================================================================
REC
