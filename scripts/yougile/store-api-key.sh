#!/usr/bin/env bash
# Stores an EXISTING YouGile API key on the guest without any prompt-less stdin
# sink (a bare `cat > file` silently swallows the next pasted line).
# RUNS ON the guest as root:  sudo bash store-api-key.sh
set -u
umask 077
BASE=${YOUGILE_BASE:-http://127.0.0.1:8001}
OUT=${YOUGILE_KEY_FILE:-/root/yougile-api-key}
[ "$(id -u)" = 0 ] || { echo "run with sudo"; exit 1; }
read -rs -p "Paste the API key and press Enter: " KEY; echo
[ -n "$KEY" ] || { echo "ABORT: empty input — nothing written"; exit 1; }
case "$KEY" in *" "*) echo "WARN: input contains whitespace — usually a pasted command, not a key";; esac
printf '%s' "$KEY" > "$OUT"; chmod 600 "$OUT"; unset KEY
echo "stored: $(stat -c '%a %U:%G %s bytes' "$OUT")"
K=$(cat "$OUT")
C=$(printf 'header = "Authorization: Bearer %s"\n' "$K" | curl -s -K - -m 20 -o /tmp/ygme.json -w '%{http_code}' "$BASE/api-v2/users/me")
unset K
echo "verify GET /api-v2/users/me -> HTTP $C"
if [ "$C" = "200" ]; then
  echo "  READY"
else
  echo "  rejected: $(head -c 160 /tmp/ygme.json)"
  rm -f /tmp/ygme.json
  exit 1
fi
rm -f /tmp/ygme.json
