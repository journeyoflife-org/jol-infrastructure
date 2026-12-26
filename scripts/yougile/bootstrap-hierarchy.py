import json, time, urllib.request, urllib.error
B = "http://127.0.0.1:8001"
KEY = open("/root/yougile-api-key").read().strip()
MAN = {}

def call(method, path, body=None):
    for _ in range(4):
        data = json.dumps(body).encode() if body is not None else None
        req = urllib.request.Request(B + path, data=data, method=method,
              headers={"Authorization": "Bearer " + KEY, "Content-Type": "application/json"})
        try:
            with urllib.request.urlopen(req, timeout=30) as r:
                raw = r.read().decode()
                return r.status, (json.loads(raw) if raw else {})
        except urllib.error.HTTPError as e:
            if e.code == 429:
                time.sleep(20); continue
            return e.code, {"_err": e.read().decode()[:160]}
        except Exception as ex:
            return 0, {"_err": str(ex)}
    return 429, {"_err": "rate-limited after retries"}

def items(d): return d.get("content", []) if isinstance(d, dict) else d

st, me = call("GET", "/api-v2/users/me")
print("auth users/me ->", st, "| user isAdmin:", me.get("isAdmin"))
st, c = call("GET", "/api-v2/companies")
CID = c["id"]; MAN["companyId"] = CID
print("company:", repr(c["title"]), CID)
if c["title"] != "Journey Of Life":
    st, r = call("PUT", "/api-v2/companies/" + CID, {"title": "Journey Of Life"})
    print("  rename ->", st, r.get("title") if isinstance(r, dict) else r)

WANT_P = ["custos-arcae", "journeyoflife", "viavitae", "jolarca"]
st, pr = call("GET", "/api-v2/projects")
have = {p["title"]: p["id"] for p in items(pr)}
for t in WANT_P:
    if t in have:
        print(" project exists:", t); continue
    st, r = call("POST", "/api-v2/projects", {"title": t, "idempotencyKey": "ygh-20261226-p-" + t})
    have[t] = r.get("id"); print(" project create:", t, st, r.get("id") or r.get("_err", ""))
    time.sleep(1.5)
MAN["projects"] = {t: have[t] for t in WANT_P}

WANT_B = ["Delivery", "Governance"]
boards = []
for t in WANT_P:
    st, bl = call("GET", "/api-v2/boards?projectId=" + have[t])
    hb = {b["title"]: b["id"] for b in items(bl)}
    for bt in WANT_B:
        if bt in hb:
            boards.append((t, bt, hb[bt])); print(" board exists:", t, bt); continue
        st, r = call("POST", "/api-v2/boards", {"title": bt, "projectId": have[t],
                       "idempotencyKey": "ygh-20261226-b-%s-%s" % (t, bt)})
        if st in (200, 201): boards.append((t, bt, r["id"])); print(" board create:", t, bt, r["id"])
        else: print(" board FAIL:", t, bt, st, r.get("_err", ""))
        time.sleep(1.5)
MAN["boards"] = [{"project": a, "title": b, "id": i} for a, b, i in boards]

COLS = ["Backlog", "Ready", "In progress", "Review", "Testing", "Done"]
made = skipped = fails = 0
for t, bt, bid in boards:
    st, cl = call("GET", "/api-v2/columns?boardId=" + bid)
    hc = {x["title"] for x in items(cl)}
    for ct in COLS:
        if ct in hc: skipped += 1; continue
        st, r = call("POST", "/api-v2/columns", {"title": ct, "boardId": bid,
                       "idempotencyKey": "ygh-20261226-c-%s-%s" % (bid, ct)})
        if st in (200, 201): made += 1
        else: fails += 1; print("  column FAIL:", bt, ct, st, r.get("_err", "")[:90])
        time.sleep(1.5)
print("columns: created=%d existed=%d failed=%d" % (made, skipped, fails))

STK = [("security", "shield"), ("gdpr", "key"), ("blocked", "alarm"),
       ("backup", "box"), ("tenant", "user"), ("infra", "gear")]
st, sl = call("GET", "/api-v2/string-stickers")
hs = {x["name"] for x in items(sl)}
print("stickers already present:", sorted(hs))
for n, ic in STK:
    if n in hs: print(" sticker exists:", n); continue
    st, r = call("POST", "/api-v2/string-stickers", {"name": n, "icon": ic})
    print(" sticker create:", n, st, "" if st in (200, 201) else r.get("_err", "")[:90])
    time.sleep(1.5)

print("=== READ-BACK ===")
st, pr = call("GET", "/api-v2/projects")
allp = {p["title"]: p["id"] for p in items(pr)}
print(" projects total:", len(allp), sorted(allp))
for t in WANT_P:
    st, bl = call("GET", "/api-v2/boards?projectId=" + allp[t])
    bs = items(bl)
    tot = 0
    for b in bs:
        st2, cl = call("GET", "/api-v2/columns?boardId=" + b["id"])
        tot += len(items(cl))
    print("  %-14s boards=%d columns=%d titles=%s" % (t, len(bs), tot, [b["title"] for b in bs]))
st, sl = call("GET", "/api-v2/string-stickers")
print(" string-stickers total:", len(items(sl)), [x["name"] for x in items(sl)])

print("=== TIMING (portfolio data path) ===")
for i in range(3):
    t0 = time.time(); st, d = call("GET", "/api-v2/projects"); t1 = time.time()
    n = len(items(d)); t2 = 0
    for t in WANT_P:
        s0 = time.time(); call("GET", "/api-v2/boards?projectId=" + allp[t]); t2 += time.time() - s0
    print("  run%d projects=%.2fs (%d)  4x boards=%.2fs  total=%.2fs" % (i, t1 - t0, n, t2, (t1 - t0) + t2))

json.dump(MAN, open("/root/yougile-hierarchy.json", "w"), indent=1)
import os; os.chmod("/root/yougile-hierarchy.json", 0o600)
print("manifest: /root/yougile-hierarchy.json (%d boards)" % len(MAN["boards"]))
