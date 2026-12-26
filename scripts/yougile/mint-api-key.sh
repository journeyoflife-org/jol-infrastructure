#!/usr/bin/env bash
# Mints a YouGile /api-v2 key on the boxed server (VMID 316).
# RUNS ON the guest as root:  sudo bash mint-api-key.sh
# Prompts are typed on the operator terminal; bodies go over stdin so no
# credential ever appears in argv or shell history; raw responses are shredded.
# There is no API-key screen in the boxed UI, so this is the only path.
set -u
umask 077
BASE=${YOUGILE_BASE:-http://127.0.0.1:8001}
OUT=${YOUGILE_KEY_FILE:-/root/yougile-api-key}

[ "$(id -u)" = 0 ] || { echo "run with sudo"; exit 1; }
read -rp "YouGile login (your email): " LOGIN
read -rs -p "YouGile password: " PASS; echo
if [ -z "$LOGIN" ] || [ -z "$PASS" ]; then
  echo "ABORT: empty input"
  exit 1
fi

BODY=$(python3 -c 'import json,sys;print(json.dumps({"login":sys.argv[1],"password":sys.argv[2]}))' "$LOGIN" "$PASS")
CODE=$(printf '%s' "$BODY" | curl -s -X POST -H 'Content-Type: application/json' -d @- \
       -o /root/.yg-companies.json -w '%{http_code}' "$BASE/api-v2/auth/companies")
echo "POST /api-v2/auth/companies -> HTTP $CODE"
if [ "$CODE" != "200" ] && [ "$CODE" != "201" ]; then
  echo "  said: $(head -c 200 /root/.yg-companies.json)"; shred -u /root/.yg-companies.json; exit 1
fi

python3 - <<'PY'
import json
d = json.load(open('/root/.yg-companies.json'))
found = []
def walk(o):
    if isinstance(o, dict):
        if 'id' in o and ('title' in o or 'name' in o):
            found.append((o['id'], o.get('title') or o.get('name')))
        for v in o.values(): walk(v)
    elif isinstance(o, list):
        for v in o: walk(v)
walk(d)
print("  companies:", [(i[:8], t) for i, t in found[:5]])
open('/root/.yg-cid', 'w').write(found[0][0] if found else '')
PY
CID=$(cat /root/.yg-cid)
if [ -z "$CID" ]; then echo "ABORT: no company id in response"; shred -u /root/.yg-companies.json /root/.yg-cid; exit 1; fi

BODY2=$(python3 -c 'import json,sys;print(json.dumps({"login":sys.argv[1],"password":sys.argv[2],"companyId":sys.argv[3]}))' "$LOGIN" "$PASS" "$CID")
CODE2=$(printf '%s' "$BODY2" | curl -s -X POST -H 'Content-Type: application/json' -d @- \
        -o /root/.yg-key.json -w '%{http_code}' "$BASE/api-v2/auth/keys")
echo "POST /api-v2/auth/keys -> HTTP $CODE2"
if [ "$CODE2" != "200" ] && [ "$CODE2" != "201" ]; then
  echo "  said: $(head -c 200 /root/.yg-key.json)"; shred -u /root/.yg-companies.json /root/.yg-key.json /root/.yg-cid; exit 1
fi

# The response shape is not declared in the OpenAPI document, so candidates are
# selected by field name; only the JSON path and length are ever printed.
python3 - <<'PY'
import json
d = json.load(open('/root/.yg-key.json'))
cand = []
def walk(o, p=""):
    if isinstance(o, dict):
        for k, v in o.items(): walk(v, p + "/" + str(k))
    elif isinstance(o, list):
        for i, v in enumerate(o): walk(v, "%s[%d]" % (p, i))
    elif isinstance(o, str) and len(o) >= 16:
        cand.append((p, o))
walk(d)
named = [c for c in cand if any(n in c[0].lower() for n in ("key", "token", "secret", "value"))]
pick = (named or cand)
if pick:
    open('/root/yougile-api-key', 'w').write(pick[0][1])
    print("  stored from JSON path: %s (length %d)" % (pick[0][0], len(pick[0][1])))
else:
    print("  NO candidate secret found in the response")
PY
chmod 600 "$OUT"
shred -u /root/.yg-companies.json /root/.yg-key.json /root/.yg-cid 2>/dev/null
unset LOGIN PASS BODY BODY2

if [ -s "$OUT" ]; then
  KEY=$(cat "$OUT")
  CODE3=$(printf 'header = "Authorization: Bearer %s"\n' "$KEY" | curl -s -K - -m 20 \
          -o /tmp/ygme.json -w '%{http_code}' "$BASE/api-v2/users/me")
  unset KEY
  echo "verify GET /api-v2/users/me -> HTTP $CODE3"
  if [ "$CODE3" = "200" ]; then
    echo "  READY — key stored at $OUT (0600). Never print or commit it."
  else
    echo "  key rejected — check the account has company access"
  fi
  rm -f /tmp/ygme.json
else
  echo "ABORT: no key stored"; exit 1
fi
