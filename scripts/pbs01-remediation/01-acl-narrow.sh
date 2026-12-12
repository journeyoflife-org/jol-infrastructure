#!/usr/bin/env bash
# dry-run idiom '[ test ] && echo || run' is intentional; config vars are audit documentation
# shellcheck disable=SC2015,SC2034
# =============================================================================
# 01-acl-narrow.sh
# FINDING  : N-3 / NEW-1 (cross-tree ACL commingling) — partial, SAFE subset only
# HOST     : pbs01 (PBS 4.2.0)  — RUNS ON: pbs01
# INVOKE   : ssh pbs01 'bash -s' < scripts/pbs01-remediation/01-acl-narrow.sh
#            (add DRY_RUN=0 I_HAVE_A_CHANGE_TICKET=yes after signing CHG-pbs01-acl-narrow)
# PURPOSE  : Remove the WHOLE-DATASTORE DatastoreAudit grant from the non-token
#            principals that do not need it: the church client (pve-backup@pbs) and
#            the marketplace PARENT user (backup-jolarca@pbs). This narrows who can
#            enumerate the datastore root.
#
# *** CRITICAL — WHY WE DO NOT STRIP THE TOKEN ***
# The push token  backup-jolarca@pbs!hv03-push  MUST retain Datastore.Audit on
# /datastore/pbs-store. PBS has no namespace-scoped "datastore visible" primitive:
# a push token that lacks datastore-level audit cannot reach its own namespace, so
# removing it BREAKS the green jolarca-hv03 nightly (measured at storage registration
# 2026-12-08). Full A.8.13 segregation on a SHARED datastore is therefore impossible
# via ACL — it requires a datastore/appliance split. See docs/audit/pbs01-2026-12/DPIA_STUB.md.
# Set REMOVE_TOKEN_WHOLESTORE=1 only to PROVE this (the fail-closed push test re-grants).
# =============================================================================
set -euo pipefail
DRY_RUN="${DRY_RUN:-1}"
STORE="${STORE:-pbs-store}"
PATH_DS="/datastore/${STORE}"
PARENT="backup-jolarca@pbs"
TOKEN="backup-jolarca@pbs!hv03-push"      # MUST SURVIVE whole-store audit
CHURCH="pve-backup@pbs"
REMOVE_TOKEN_WHOLESTORE="${REMOVE_TOKEN_WHOLESTORE:-0}"

echo "[pbs01] target=$(hostname -f)  DRY_RUN=${DRY_RUN}  finding=N-3/NEW-1"
run(){ echo "[pbs01]# $*"; if [ "$DRY_RUN" = "1" ]; then echo "        (dry-run: not executed)"; else "$@"; fi; }

if [ "$DRY_RUN" != "1" ] && [ "${I_HAVE_A_CHANGE_TICKET:-}" != "yes" ]; then
  echo "REFUSING: destructive run requires I_HAVE_A_CHANGE_TICKET=yes + signed CHG-pbs01-acl-narrow"; exit 1
fi

# --- derive datastore + snapshot acl.cfg (rollback source) -------------------
DS_PATH=$(proxmox-backup-manager datastore show "$STORE" --output-format json \
          | python3 -c 'import json,sys;print(json.load(sys.stdin)["path"])')
echo "[pbs01] datastore ${STORE} -> ${DS_PATH}"
ACL=/etc/proxmox-backup/acl.cfg
BK="/var/backups/jol-acl-${STORE}-$(date -u +%Y%m%dT%H%M%SZ).cfg"
run cp -p "$ACL" "$BK"; echo "[pbs01] rollback snapshot -> ${BK}"
echo "[pbs01] BEFORE ${PATH_DS} DatastoreAudit principals:"
grep -nE "^acl:.*:${PATH_DS}:.*DatastoreAudit" "$ACL" || echo "  (no whole-store audit line found)"

# --- apply safe removals -----------------------------------------------------
del_audit(){ local id="$1"; run proxmox-backup-manager acl update "$PATH_DS" DatastoreAudit --auth-id "$id" --delete 1; }
del_audit "$CHURCH"          # church client: whole-store audit not required for its (dead) ns
del_audit "$PARENT"          # parent user: the token carries the push grant, not the parent
[ "$REMOVE_TOKEN_WHOLESTORE" = "1" ] && { echo "[pbs01] WARNING: stripping the TOKEN (expected to break push)"; del_audit "$TOKEN"; }

# --- FAIL-CLOSED assertion: the token must still hold datastore audit --------
echo "[pbs01] POST-CHECK: token whole-store audit present?"
if grep -qE "^acl:.*:${PATH_DS}:.*${TOKEN}.*DatastoreAudit|^acl:.*:${PATH_DS}:.*DatastoreAudit.*${TOKEN}" "$ACL" \
   || proxmox-backup-manager acl list --output-format json 2>/dev/null \
        | python3 -c 'import json,sys
d=json.load(sys.stdin)
ok=any(r.get("path")=="'"$PATH_DS"'" and r.get("role")=="DatastoreAudit" and "'"${TOKEN}"'" in (r.get("auth-id","")+","+r.get("users","")) for r in (d if isinstance(d,list) else d.get("data",[])))
sys.exit(0 if ok else 1)'; then
  echo "[pbs01] PASS: ${TOKEN} retains datastore audit -> push path intact."
else
  echo "[pbs01] FAIL-CLOSED: token lost datastore audit. Rolling back from ${BK}."
  run cp -p "$BK" "$ACL"
  echo "[pbs01] restored. Re-run with REMOVE_TOKEN_WHOLESTORE=0 (default). Aborting."
  exit 1
fi

# --- what success does NOT mean ---------------------------------------------
cat <<'NOTE'
[pbs01] NOTE: This narrow does NOT achieve A.8.13 segregation. The push token still
        holds whole-datastore DatastoreAudit (unavoidable on a shared datastore), so
        the marketplace identity can still enumerate sibling namespaces. Closing N-3/
        NEW-1 requires the datastore split (DPIA_STUB.md). Do NOT claim segregation met.
[pbs01] NEXT (mandatory before closing the change): confirm the NEXT SCHEDULED nightly
        (jolarca-hv03, 2026-12-10T00:30Z) reports OK. An ACL read-back alone is NOT success.
NOTE

# --- rollback -----------------------------------------------------------------
# Re-add removed grants (run individually):
#   proxmox-backup-manager acl update /datastore/pbs-store DatastoreAudit --auth-id pve-backup@pbs
#   proxmox-backup-manager acl update /datastore/pbs-store DatastoreAudit --auth-id backup-jolarca@pbs
# Or restore file wholesale:  cp -p <BK> /etc/proxmox-backup/acl.cfg
