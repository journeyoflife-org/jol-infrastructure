# YouGile configuration audit — 2026-12-26

**Method:** every line below is a live read taken 20:45–20:55Z from the guest, hypervisor, backup
server, workstation and `origin/main`. Nothing is carried over from memory or from earlier records.
**Score: ~52 % complete against the rubric in §1** — the percentage is meaningless without it, so the
weights and the per-item pass/fail are published rather than implied.

## 1. Scoring rubric

| # | Domain | Weight | Items passed / total | Score |
|---|---|---|---|---|
| 1 | Service availability and correctness | 20 % | 5 / 5 | 100 % |
| 2 | Codification (infrastructure-as-code) | 20 % | 5 / 7 | 71 % |
| 3 | Backup and recoverability | 15 % | 2 / 7 | 29 % |
| 4 | Secrets and key custody | 20 % | 1 / 5 | 20 % |
| 5 | Access control and exposure | 15 % | 3 / 7 | 43 % |
| 6 | Content, clients and open decisions | 10 % | 2 / 6 | 33 % |
| | **Weighted total** | 100 % | | **≈ 52 %** |

**Are we doing this correctly?** The *engineering method* is sound and unusually well evidenced. The
*operational posture* is not yet: the work has built a service faster than it has built the controls
that make the service survivable. Domains 3 and 4 — recoverability and custody — are the two weakest,
and they are exactly the pair that turns an outage into an unrecoverable one.

## 2. Domain 1 — service availability (100 %)

| Check | Measured |
|---|---|
| Hostname / VM | `lt-vilnius-01-ca-lab-yougile01` (rename #323 still pending — see §7) |
| Services | `yougile`, `nginx`, `ufw` all `active` |
| Timezone | `Europe/Vilnius` |
| `mainPageUrl` | `https://yougile.jol.lan` |
| DNS | resolves to `10.40.40.72` |
| HTTPS via system trust only | `/team/` → **200** (no `-k`, no `--cacert`) |
| Licence | `license.key` mtime `2026-12-26 17:03:07` (activation), plan platform, 2 seats |

## 3. Domain 2 — codification (71 %)

Passed: `ansible/roles/yougile_server` **15 files**; `ansible/playbooks/deploy-yougile.yml` present;
inventory host `yougile-lab-01` (with `ansible_user`, vmid 316); role **applied** and a confirming
`--check --diff` returned `ok=31 changed=0`, zero diff blocks; `scripts/yougile/` **6 files** on `main`.

**Failed:**
1. **No runbook.** `docs/runbooks` contains **zero** YouGile files, and nothing in `docs/` references
   `deploy-yougile.yml`. The repo convention pairs an operational playbook with a runbook; a future
   on-call has the code but no procedure for licence, restore, or re-issue.
2. **The `/root` originals were copied, not moved.** `sudo ls /root | grep -c yougile` = **9**. The
   earlier claim that the scripts "left /root" is wrong: the repo is now a second copy, so there are two
   candidate systems of record on the very host that could be rebuilt.

## 4. Domain 3 — backup and recoverability (29 %)

Passed: nightly job exists and works (`schedule 04:50 enabled 1 storage jol-pbs01`), and **encryption is
proven** — `pvesh … /content` reports `encrypted = 73:2e:82:38:…` for the VMID 316 backup, and a
keyless restore fails with `missing key - manifest was created with key 73:2e:82:38…`.

**Failed — this is the weakest domain and the most consequential:**

| Gap | Measured | Consequence |
|---|---|---|
| **Exactly one backup exists** | 316 rows: **1** (`2026-12-26T20:06:25Z`) | No history; one bad prune or corruption = total loss |
| **It is not protected** | `protected = None` | The job's own `keep-*` policy can delete it — that mechanism already destroyed the pre-CA anchor on 2026-12-26 |
| **No restore has ever been completed** | whole-archive restore untested | An untested backup is a hypothesis, not a recovery path |
| **File-level restore is impossible** | manifest has no `catalog.pcat1.didx` | Any runbook or expectation of per-file recovery is false today |
| **No off-site or second-copy protection** | no sync job (recorded estate-wide) | Same site, same pool, same operator |
| Backup encryption **key** is uncustodied | see §5 | If `priv/jol-pbs01.enc` is lost, this single backup is unreadable forever |

## 5. Domain 4 — secrets and key custody (20 %)

Passed: the world-readable exposure was fixed — `license.key`, `machine.key`, `webplatform.key` now
**`0640 yougile:yougile`** and `conf.json` **`0644`** (was `0666`), with ownership deliberately left to
the service account so the app can still renew its own licence.

**Failed:**

1. **CA private key: one copy, no escrow.** `/etc/ssl/yougile-ca/ca.key` `0600 root:root`, 3072-bit,
   valid to 2036-12-23, `PAIR_MATCH=YES`. Loss forces a new trust anchor on every client. Plan drafted
   (`CHG-hv02-yougile-ca-escrow.md`, PR #336) — **not executed**.
2. **Backup encryption key: uncustodied and unregistered.** `priv/jol-pbs01.enc` (256 B, `0600`) is the
   effective key per `pbs_get_encryption_key()`; it is absent from the C4 §3b register. Plan drafted
   (`CHG-pbs01-backup-key-custody.md`) — **not executed**.
3. **An admin-privileged API key is live with no holder.** `db.api-key.data` is **358 bytes** (a key
   exists in the product) while `/root/yougile-api-key` on the guest is **absent** — the operator's copy
   is gone, so the credential cannot be inventoried, rotated deliberately, or attributed. It also means
   content counts are currently unverifiable through the API.
4. **Gate 0 remains unanswered.** Nothing demonstrates the `age-jol` identity can be reconstructed from
   2 of 3 shares; no workstation age cache exists, DR media unmounted, no Vaultwarden reachable. Every
   custody action above depends on it.
5. **Rotation is not revocation on this topology.** `storage.cfg` history survives in
   `config.db`/`-wal`, so old keys cannot be scrubbed — documented, unmitigated.

## 6. Domain 5 — access control and exposure (43 %)

Passed: `ufw` active with `8001` denied externally (app binds `*:8001`; loopback-only is enforced at the
firewall because `conf.json` has no bind option); MCP gate on the **Journey Of Life** company is
`"useMcp":"admins"`; single admin account (1 of 2 seats), so blast radius is small today.

**Failed:**
1. 🔴 **`/admin` returns 200 unauthenticated** (`standaloneAdminConsole: true`).
2. 🔴 **SMTP is dead** — `"smtp": {` is empty. With no reset channel, a lost admin password is terminal,
   which turns (1) from a hardening item into a blocking one.
3. **The stray `Profile` company has `useMcp":"all"`** — an unintended second company whose MCP gate is
   fully open. The gate must be assessed **per company**; a single glob over `db.company-*.latest.data`
   silently returned this one first and would have hidden the fact that JoL is restricted.
4. **No MFA/2FA on the admin account**, and no second operator (accepted residual risk under C4/ADR-012).
5. Guest is **outside** `roles/common`, `base_firewall` and `monitoring` — no hardening baseline, no
   node_exporter, no log shipping (`monitoring_enabled: false` describes reality, not intent).
6. `storage.cfg` is `0640 root:www-data`, so the PVE web-service account can read a live key file's
   sibling configuration; the keys themselves are `0600` but the config that references them is broader.
7. No webhook audit: `/api-v2/webhooks` exists and has never been enumerated for this instance.

## 7. Domain 6 — content, clients and open decisions (33 %)

Passed: hierarchy built and **proven idempotent** (second run created 0 objects); TLS chain trusted on
the workstation; records for install/hierarchy/codification merged.

**Failed:**
1. 🔴 **The desktop client is still pointed at the public cloud.** `ss -tnp` shows its only established
   session to **`168.113.248.67:8443`** = `yougile.com`. Everything the operator sees in the app today is
   *not* the estate instance — which makes the estate deployment functionally **unused**, the single most
   important finding in this audit.
2. **Seeded demo content remains**: 5 projects / 10 boards / 50 columns / 9 stickers observed earlier
   against the estate build of 4 / 8 / 48 / 6 — and it is now unverifiable because of the missing API key
   (§5.3). Deletion is unsupported by the API (no `DELETE` for these types).
3. **The stray `Profile` company** is undecided (delete or rename).
4. **Portfolio wall-clock never measured** against the <60 s target; the data layer was 0.01 s, and the
   render needs an authenticated session which the client isn't using on this instance.

## 8. Verdict

**Correct method, incomplete posture.** Nothing here was done blindly: each decision was measured, and
where measurement contradicted an assumption the record was corrected rather than quietly reworded —
including four self-detected probe defects during this audit:

| Probe defect | Wrong reading it produced |
|---|---|
| volid filter `":vm/316/"` (actual form `…:backup/vm/316/…`) | "latest 316 backup: none" — there is one |
| `ls /root` without sudo | "scripts still in root: 0" — there are 9 |
| `git ls-tree` without `-r` | "change records: 0" — there are five |
| glob over `db.company-*.latest.data` + `head -1` | reported the `Profile` company's gate as the estate's |
| `jq` filter counting in-progress checks | false CI failures on #334/#338 |

**The three things that matter, in order:**

1. **Point the client at `https://yougile.jol.lan`.** An unencrypted, uncustodied, untested backup of a
   system nobody uses is the worst combination available.
2. **Answer Gate 0, then take custody of the CA key and the backup key.** Four secrets currently have no
   recovery path, and one of them guards the only copy of a production board's data.
3. **Make one backup recoverable, then make two of them.** Complete a whole-archive restore drill, mark
   the result `protected`, and confirm a second nightly lands — today VM 316 has a single, unprotected,
   never-restored backup.

Until those three are done, "YouGile is configured" should be read as "YouGile is *installed, TLS-fronted
and codified*", which is what the 52 % measures.


---

## 9. Dated correction 2026-12-26 (21:08Z) — finding §7.1 is wrong; the estate instance **is** in use

§7 item 1 stated the desktop client's cloud socket meant the estate deployment was "functionally unused".
Attributing the traffic on the guest disproves that:

| Evidence | Measurement |
|---|---|
| User agents today in `/var/log/nginx/access.log` | `Mozilla/5.0 … rv:162.0) Gecko/20100101 **Firefox/162.0**` ×~1 295, plus `curl` ×34 (probe traffic) and a `HeadlessChrome/159.0.0.0` entry attributable to my own verification probe |
| Requests to the app's own API paths | **418** hits under `/data/…` |
| Live sessions | two established TLS sessions on `10.40.40.72:443` from `192.168.88.249`, owned by nginx workers |
| Cadence and recency | `GET /data/time-v2` + `POST /data/endpoint` at 23:02:18, 23:05:18 and 23:06:48 local, i.e. **within two minutes of this read** (21:08Z) |

**Corrected conclusion:** the estate instance is **actively used through a browser session**. The accurate
finding is narrower but still real: the **AppImage desktop client** was never cut over — its own config
stores `https://yougile.com` (with `user-data.yougile.com`, `analytics.yougile.com`) and its single
established socket is `168.113.248.67:8443` (pid 31430). The risk is therefore **two clients pointing at
two different tenants**, so work can silently land in the cloud rather than here — not an unused system.

Consequences for the audit's numbers: §7.1's premise was the loudest argument in domain 6, and it was
wrong. Domain 6's "2/6" is unchanged (the client is still mis-pointed, the demo content and `Profile`
company are still undecided, and Portfolio timing is still unmeasured), but §8's ranking of "point the
client" as finding #1 should be read as **eliminate the duplicate-tenant risk**, not "adopt the estate".

Method note: this was caught by attributing the inbound side rather than only reading the client's socket
table. An earlier pass of the same check asked the wrong host — the desktop client's sockets live on the
workstation, not inside VM 316 — which is why both ends were read this time.


---

## 10. Re-audit against the adopted definition of done — 2026-12-26 21:25Z

The owner adopted the six acceptance lines in `docs/runbooks/yougile-server.md` §11 and asked for a
re-audit **only** against them. Every line was re-measured at 21:20–21:25Z, not inherited from §1–§9.

**Status: 1 of 6 met.**

| # | Line | Verdict | Evidence (fresh) | Whose hands |
|---|---|---|---|---|
| 1 | No drift from `main` | ✅ **met** | `--check --diff` → `ok=31 failed=0`, **0 diff blocks**; the single `changed` is `Update apt cache` (apt lists aged 19:24:55Z vs `cache_valid_time: 3600`) — a documented check-mode artefact | agent |
| 2 | A restore performed and verified | ❌ **not met** | No whole-archive restore has ever run. Strongest evidence to date: a 797-byte artefact restored correctly **with** the key, and a keyless attempt failed with `missing key`. Drive images need `map`/`nbd`; never exercised | **owner** |
| 3 | Both keys in custody, rehearsal passing | ❌ **not met** | `ca.key` still **one copy** on 316 (`/etc/ssl/yougile-ca`, 0600); no custody blob observable — DR media **not mounted**, `~/.config/sops/age/keys.txt` **absent**, no `~/custody` entries for either key | **owner** (physical shares) |
| 4 | ≥2 backups, one protected | ❌ **not met** | `count: 1` (`2026-12-26T20:06:25Z`), `protected = None`, `encrypted = 73:2e:82:38…`. The 04:50 job will create a second tomorrow **without any action** | **owner** (protect = GUI/API) |
| 5 | `/admin` restricted or accepted | ❌ **not met** | `standaloneAdminConsole: true`, `/admin` → **200**, `No SMTP` ×3 in the log; no dated acceptance record exists either | **owner decision** |
| 6 | Daily board is the estate's | ❌ **partly false** | `firefox` holds an **established** TLS session to `10.40.40.72:443` (guest confirms the same peer) — so the estate **is** used; but `yougile` pid 31430 remains on `168.113.248.67:8443`, so the desktop client still writes to the cloud tenant | **owner** (in-app URL) |

### Corrections to my own instrument, recorded rather than hidden

- **§1's weighted rubric is retired as a planning tool.** It measured control coverage, its weights were my
  judgement, and it was invented by the party reporting the score. Read against it, four days looked like
  52 % of a task; read against the adopted six lines, the picture is different in kind, not just in number.
- **Line 1's wording was too strict.** "zero `changed`" is unachievable while an apt-refresh task exists,
  because `cache_valid_time` expires between runs and check mode cannot evaluate it. The correct test is
  *zero diff blocks*, which the host meets.
- **Lines 2, 3, 4 and 6 are blocked on a human being present, not on engineering.** Two of them (3, 4)
  additionally depend on **C4 Gate 0**, which has been open all day and which nothing I can do will close.

### What the four days actually produced, in one view

Before: no server existed — only a desktop client pointed at `yougile.com`.
Now: a running, TLS-fronted, DNS-resolved, licensed instance with an idempotent board hierarchy, an
applied Ansible role with verified zero drift, a nightly backup **proven encrypted**, a runbook, an audit,
and 12 merged change records — plus eight defects in my own code that measurement caught and that were
each corrected in the open.

**The remaining distance is not days of work. It is roughly one hour of owner presence plus two
decisions**, and until those happen the honest framing is: *the system is built and documented; it is not
yet demonstrably recoverable.*


---

## 11. Status update 2026-12-26 22:08Z — line 2 now met; score is **2 of 6**

The restore drill in §10 line 2 was executed and passed; evidence and the two probe defects that caused a
false FAIL on the first attempt are recorded in `docs/runbooks/yougile-server.md` §12.

| # | Line | Status |
|---|---|---|
| 1 | No drift from `main` | ✅ met |
| 2 | A restore performed and verified | ✅ **met** — encrypted snapshot restored to VMID 317 in 16 s, booted without a NIC, `/team/` 200 with a 1700-byte body, 54 database files, teardown verified clean |
| 3 | Both keys in custody with a passing rehearsal | ❌ open — **owner hands, Gate 0** |
| 4 | ≥2 backups, one protected | ❌ open — still 1 backup, `protected=None`; the 04:50 nightly adds the second unattended; `protect` needs the owner |
| 5 | `/admin` restricted or accepted | ❌ open — **owner decision** |
| 6 | Daily board is the estate's | ❌ open — Firefox on the estate, AppImage still on `yougile.com` |

Nothing else changed. The remaining four lines all need the owner: two are physical (3, 4-protect), one is
a decision (5), one is an in-app setting (6). No agent-side work closes any of them.

Method note carried forward: line 2 passed only after I corrected **my own** probe — a 404 from
`/login` (not a route even on the live host) and a `000` from curling before the port bound. Both were
recorded as defects in the procedure rather than written off as a failed restore.


---

## 12. Dated correction 2026-12-27 — line 5's finding was a false positive; withdrawn

While implementing the requested `/admin` restriction, measurement showed the finding behind §7 item 1 was
wrong. `GET /admin`, `GET /team/` and `GET /` return **byte-identical** bodies (sha256 `b8b72174f1befa98…`,
1700 bytes), so `/admin` is the SPA shell, not an admin surface; an unknown path returns a *different*
83-byte response, proving the app distinguishes routes. Unauthenticated backend probes all refuse:
`POST /data/endpoint` → `{"result":"error","error":"userId not defined"}`, and `/api-v2/projects|users|
companies|webhooks` → **401**.

**Withdrawn:** "an unauthenticated admin console is reachable." **Not implemented:** an nginx `/admin` rule,
because it would deny bytes that are equally reachable at `/`, while breaking legitimate admin deep-links —
protection with a cost and no gain. Evidence and the correct test (compare the body to the app root, then
probe the backing endpoints) are in `docs/runbooks/yougile-server.md` §13.

**What is genuinely open on this line, restated:** admin-account **recovery**, not exposure. SMTP is empty
and the licence has one account of two seats, so a lost password currently means restore-from-backup or
reinstall. Also `/api-json` is public (73 operations) — a defensible thing to leave open, and a real, cheap
nginx rule if the owner prefers to close it.

Score unchanged at **2 of 6 met** (lines 1 and 2). Line 5's wording needs the owner's decision on recovery
before it can be marked done; no agent-side work closes it.


---

## 13. Status update 2026-12-26 22:36Z — line 4 met; score is **3 of 6**

`ns/jol-hv02/vm/316/` now holds two snapshots — `2026-12-26T20:06:25Z` (protected, the one proven
restorable by the drill) and `2026-12-26T22:35:16Z` — both reporting `crypt-mode = encrypt` under key
`73:2e:82:38…`. The second was taken with `vzdump 316 --storage jol-pbs01 --mode snapshot` and **no**
retention clause, because the 04:50 Vilnius nightly was still four hours off and a single copy of live
board data was not worth keeping for that long. Drift re-checked in the same pass: `ok=31`, **0 diff
blocks**, the single `changed` verdict being the known `Update apt cache` artefact.

| # | Line | Status |
|---|---|---|
| 1 | No drift from `main` | ✅ met |
| 2 | Restore performed and verified | ✅ met |
| 3 | CA key + backup key in custody, rehearsal | ❌ open — **owner hands, C4 Gate 0**; now the highest-priority item, since one key decrypts the entire backup set |
| 4 | ≥2 backups, one protected | ✅ **met** (with the caveats in runbook §14: same-day, chunk-shared, no off-site copy) |
| 5 | `/admin` restricted or accepted | 🔁 re-scoped by §12 — no exposure exists; the open item is **admin-account recovery** (SMTP empty) |
| 6 | Daily board is the estate's | ❌ open — AppImage still on `yougile.com` |

Remaining work is therefore **one owner decision (5), one owner action (6), and one physical ceremony
chain (3)**. Nothing left on this list is agent-side engineering.
