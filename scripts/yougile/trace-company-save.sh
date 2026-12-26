#!/usr/bin/env bash
# 150 s of combined evidence while a UI Save is attempted: non-heartbeat nginx
# requests PLUS the persisted preference value. A missing HTTP request does NOT
# mean a missing write — preference commits ride the websocket.
# RUNS ON the guest as root:  sudo bash trace-company-save.sh [prefName]
set -u
PREF=${1:-useMcp}
COMPANY_ID=${YOUGILE_COMPANY_ID:-c56123b5-2ea2-4f79-999d-55401876e154}
F="/opt/yougile/yougile/database/companies/db.company-${COMPANY_ID}.latest.data"
LOG=/tmp/yg-save-trace.log
[ "$(id -u)" = 0 ] || { echo "run with sudo"; exit 1; }
: > "$LOG"; chmod 600 "$LOG"
echo "start $(date -u +%H:%M:%S)Z  $PREF=$(grep -ao "\"$PREF\":\"[^\"]*\"" "$F" | head -1)" | tee -a "$LOG"
timeout 150 tail -F /var/log/nginx/access.log \
  | grep --line-buffered -vE '/data/endpoint|/data/time-v2|/js/|/img/|\.css|\.woff' >> "$LOG" &
TAILPID=$!
end=$(( $(date +%s) + 150 ))
prev=""
while [ "$(date +%s)" -lt "$end" ]; do
  v=$(grep -ao "\"$PREF\":\"[^\"]*\"" "$F" | head -1); m=$(stat -c %y "$F" | cut -d. -f1)
  if [ "$v$m" != "$prev" ]; then echo "  $(date -u +%H:%M:%S)Z datastore: $v (mtime $m)" | tee -a "$LOG"; fi
  prev="$v$m"; sleep 2
done
kill "$TAILPID" 2>/dev/null
echo "end $(date -u +%H:%M:%S)Z — full capture in $LOG"
echo "verdict: value change = saved; unchanged value AND no request = the UI never submitted"
