#!/usr/bin/env bash
# Watch one company preference until it changes.
# Company preferences commit over the websocket, so nginx records NOTHING while
# the value changes: this datastore read is the only reliable verification.
# RUNS ON the guest as root:  sudo bash watch-company-pref.sh [prefName]
set -u
PREF=${1:-useMcp}
COMPANY_ID=${YOUGILE_COMPANY_ID:-c56123b5-2ea2-4f79-999d-55401876e154}
F="/opt/yougile/yougile/database/companies/db.company-${COMPANY_ID}.latest.data"
[ "$(id -u)" = 0 ] || { echo "run with sudo"; exit 1; }
[ -f "$F" ] || { echo "missing $F"; exit 1; }
echo "watching $PREF in $COMPANY_ID — make the change in the UI now (Ctrl-C to stop)"
prev=""
while :; do
  v=$(grep -ao "\"$PREF\":\"[^\"]*\"" "$F" | head -1)
  if [ "$v" != "$prev" ]; then
    echo "  $(date -u +%H:%M:%S)Z  $v   (mtime $(stat -c %y "$F" | cut -d. -f1))"
    prev="$v"
  fi
  sleep 2
done
