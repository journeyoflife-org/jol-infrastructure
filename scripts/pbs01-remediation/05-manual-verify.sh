#!/usr/bin/env bash
# dry-run idiom '[ test ] && echo || run' is intentional; config vars are audit documentation
# shellcheck disable=SC2015,SC2034
# =============================================================================
# 05-manual-verify.sh
# FINDING  : H-2 (verify half) — integrity-verification evidence BEFORE the Jan 1 first run
# HOST     : pbs01  — RUNS ON: pbs01
# INVOKE   : ssh pbs01 'bash -s' < scripts/pbs01-remediation/05-manual-verify.sh \
#              | tee docs/audit/pbs01-2026-12/evidence/h2-verify-$(date -u +%Y%m%dT%H%M%SZ)-pbs01.txt
# PURPOSE  : proxmox-backup-manager verify pbs-store (ad-hoc, forced). NON-DESTRUCTIVE, idempotent.
# NOTE     : verify reads chunk checksums + signatures; it does NOT need the archive
#            encryption key, so it works even for the undecryptable church groups.
# POLL     : watch the task list until the verify task leaves 'running'.
# =============================================================================
set -euo pipefail
DRY_RUN="${DRY_RUN:-1}"
STORE="${STORE:-pbs-store}"; TIMEOUT="${TIMEOUT:-3600}"; POLLED="${POLLED:-30}"
echo "[pbs01] target=$(hostname -f)  DRY_RUN=${DRY_RUN}  finding=H-2 (verify)"
[ "$DRY_RUN" != "1" ] && [ "${I_HAVE_A_CHANGE_TICKET:-}" != "yes" ] && { echo "REFUSING: need I_HAVE_A_CHANGE_TICKET=yes"; exit 1; }

echo "[pbs01] datastore health pre-check:"; proxmox-backup-manager datastore show "$STORE" | grep -iE 'name|status|total-chunks' || true
echo "[pbs01] verify NEVER ran before this point (confirmed 2026-12-09): prior task list had no 'verify' rows."

if [ "$DRY_RUN" = "1" ]; then
  echo "[pbs01] (dry-run) would execute:"
  echo "          proxmox-backup-manager verify ${STORE} --ignore-verified false --outdated-after 30"
  echo "          then poll: proxmox-backup-manager task list | grep -i verify"
  exit 0
fi

# start the forced verify, capture the task line
proxmox-backup-manager verify "$STORE" --ignore-verified false --outdated-after 30 | tee /tmp/jol-verify-start.txt
echo "[pbs01] verify started; polling up to ${TIMEOUT}s ..."
waited=0; status="running"
while [ "$waited" -lt "$TIMEOUT" ]; do
  sleep "$POLLED"; waited=$((waited+POLLED))
  line=$(proxmox-backup-manager task list --limit 50 --output-format json 2>/dev/null \
          | python3 -c 'import json,sys
d=json.load(sys.stdin); d=d if isinstance(d,list) else d.get("data",[])
v=[t for t in d if t.get("type")=="verify"]
print(v[0]["status"] if v else "unknown")')
  echo "[pbs01] +${waited}s verify status=${line}"
  [ "$line" != "running" ] && { status="$line"; break; }
done
echo "[pbs01] FINAL verify status=${status}"
[ "$status" = "OK" ] || { echo "[pbs01] FAIL/timeout — capture 'proxmox-backup-manager task list' and log dir before closing."; exit 1; }
echo "[pbs01] Rollback: none needed (read-only integrity pass). To silence future alarms keep the monthly verify-job."
