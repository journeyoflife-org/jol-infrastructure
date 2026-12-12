#!/usr/bin/env bash
# dry-run idiom '[ test ] && echo || run' is intentional; config vars are audit documentation
# shellcheck disable=SC2015,SC2034
# =============================================================================
# 06-protect-snapshots.sh
# FINDING  : N-2 — snapshots protected:false (ransomware / accidental-deletion immutability)
# HOST     : pbs01  — RUNS ON: pbs01 (via proxmox-backup-client, NOT proxmox-backup-manager:
#            there is no `proxmox-backup-manager snapshot` verb on PBS 4.2.0 — verified live)
# INVOKE   : ssh pbs01 'bash -s' < scripts/pbs01-remediation/06-protect-snapshots.sh
#            APPLY = PROTECT_TIMES="<epoch>[,<epoch>...]" or PROTECT_ALL_NONTEST=1 + --apply
# PURPOSE  : set protected=true on the keep-weekly / keep-monthly vm/210 groups in
#            namespace jolarca-hv03. EXCLUDE the manual 'green-try' test snapshot.
# *** CAVEAT (MUST be in the ticket) ***
#   This is DEFENSE-IN-DEPTH ONLY. protected can be UNSET by root@pam, and root@pam is
#   SINGLE-FACTOR until H-4 (MFA) closes. Real immutability lands with the off-site
#   object-lock target (#178 / H-3). Do NOT report N-2 "closed" from this script alone.
# =============================================================================
set -euo pipefail
DRY_RUN="${DRY_RUN:-1}"
STORE="${STORE:-pbs-store}"; NS="${NS:-jolarca-hv03}"; BTYPE="vm"; BID="${BID:-210}"
REPO="${REPO:-root@pam@localhost:${STORE}}"
APPLY="${APPLY:-0}"; PROTECT_ALL_NONTEST="${PROTECT_ALL_NONTEST:-0}"; PROTECT_TIMES="${PROTECT_TIMES:-}"
echo "[pbs01] target=$(hostname -f)  DRY_RUN=${DRY_RUN}  APPLY=${APPLY}  finding=N-2"
run(){ echo "[pbs01]# $*"; [ "$DRY_RUN" = "1" ] || [ "$APPLY" = "1" ] && "$@" || echo "        (would run; set APPLY=1)"; }
[ "$APPLY" = "1" ] && [ "${I_HAVE_A_CHANGE_TICKET:-}" != "yes" ] && { echo "REFUSING: APPLY needs I_HAVE_A_CHANGE_TICKET=yes"; exit 1; }

# --- auth guard: require an existing login, NEVER a password on argv ----------
if ! proxmox-backup-client status >/dev/null 2>&1; then
  echo "[pbs01] ABORT: no cached proxmox-backup-client login. Run interactively first:"
  echo "           proxmox-backup-client login --repository ${REPO}    (password via prompt, never argv)"
  exit 1
fi

# --- enumerate (read-only, json) --------------------------------------------
echo "[pbs01] snapshot list for ${NS} vm/${BID} (protected flag + comment):"
proxmox-backup-client snapshot list "vm/${BID}" --repository "$REPO" --ns "$NS" --output-format json \
  > /tmp/jol-snap-list.json 2>/dev/null || proxmox-backup-client snapshot list --repository "$REPO" --ns "$NS" --output-format json > /tmp/jol-snap-list.json
python3 - <<'PY'
import json
d=json.load(open("/tmp/jol-snap-list.json"))
for s in d:
    if s.get("backup-type")=="vm" and s.get("backup-id")=="210":
        print(f'  {s["backup-time"]}  protected={s.get("protected")}  comment={s.get("comment","-")!r}')
PY

# --- select targets: keep-weekly/monthly, EXCLUDE green-try ------------------
TARGETS=$(python3 - <<PY
import json,os
sel=set(os.environ.get("PROTECT_TIMES","").split(",")) if os.environ.get("PROTECT_TIMES") else set()
allnt=os.environ.get("PROTECT_ALL_NONTEST")=="1"
d=json.load(open("/tmp/jol-snap-list.json")); out=[]
for s in d:
    if s.get("backup-type")!="vm" or s.get("backup-id")!="210": continue
    if (s.get("comment","") or "").strip()=="green-try": continue      # never protect the manual test
    bt=str(s["backup-time"])
    if sel and bt in sel: out.append(bt)
    elif allnt and not s.get("protected"): out.append(bt)
print(" ".join(out))
PY
)
echo "[pbs01] TARGETS to protect: ${TARGETS:-NONE}"
[ -z "$TARGETS" ] && { echo "[pbs01] Nothing selected. Provide PROTECT_TIMES=... or PROTECT_ALL_NONTEST=1 (weekly/monthly only)."; exit 0; }

for ts in $TARGETS; do
  run proxmox-backup-client snapshot protected update "${BTYPE}/${BID}/${ts}" 1 --repository "$REPO" --ns "$NS"
done

# --- POST-CHECK --------------------------------------------------------------
echo "[pbs01] re-read protected flags:"
proxmox-backup-client snapshot list "vm/${BID}" --repository "$REPO" --ns "$NS" --output-format json 2>/dev/null \
  | python3 -c 'import json,sys; d=json.load(sys.stdin); [print(" ",s["backup-time"],"protected=",s.get("protected")) for s in d if s.get("backup-id")=="210"]'
cat <<NOTE
[pbs01] REMINDER: N-2 is NOT closed — protection is defeatable by single-factor root@pam (H-4)
        and there is no off-site immutable copy yet (#178/H-3). Close order: H-4 -> this -> #178.
        Unprotect (rollback): proxmox-backup-client snapshot protected update vm/210/<ts> 0 --ns ${NS}
NOTE
