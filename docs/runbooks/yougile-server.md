# Runbook: YouGile boxed server (VMID 316 · yougile.jol.lan)

**Authoritative playbook:** `ansible/playbooks/deploy-yougile.yml` → role
`ansible/roles/yougile_server`. This is the single runbook for that playbook.
**Owner of record:** Journey of Life spoke (ADR-0013 §3). **Inventory host:** `yougile-lab-01`.
**Records:** install `CHG-hv02-yougile-install.md` · hierarchy `CHG-hv02-yougile-hierarchy.md` ·
codification `CHG-hv02-yougile-codify.md` (§11–§15 corrections) · audit
`docs/audit/yougile-config-audit-20261226.md`.

## 0. Preconditions (verify, do not assume)

```bash
# workstation — run from the ansible/ directory so roles_path and inventory resolve
cd /opt/projects/journeyoflife/repos/jol-infrastructure/ansible
ansible-galaxy collection list | grep -E "community.general|ansible.posix"
```

Both are required: `60_firewall.yml` uses `community.general.ufw`, and `roles/common` (if applied)
needs `ansible.posix.sysctl`. If absent and `galaxy.ansible.com` is unreachable, install from the hub's
vendored copy:
`ansible-galaxy collection install <custos-arcae-control>/ansible/collections/ansible_collections/<ns>/<col> -p ~/.ansible/collections`.
`community.general 9.5.0` and `ansible.posix 1.6.2` were installed that way on 2026-12-26.

Connection: `ansible_user: ca-lab-admin` is in the inventory; the guest **refuses root login** (Ubuntu
cloud image banner) and `ca-lab-admin` has passwordless sudo. ICMP is filtered — test with TCP, not ping.

## 1. Converge the host

```bash
ansible-playbook -i ../inventory/prod/hosts.yml playbooks/deploy-yougile.yml --syntax-check
ansible-playbook -i ../inventory/prod/hosts.yml playbooks/deploy-yougile.yml --check --diff   # read the drift
ansible-playbook -i ../inventory/prod/hosts.yml playbooks/deploy-yougile.yml                  # apply
```

Expected steady state (measured after the 19:29Z apply): `ok=31 changed=0 failed=0`, zero diff blocks.

**Three defects this role had after it "passed" `--check`, so never skip the dry-run *and* never trust
it as runnability:** `validate` directives do not execute in check mode (D7 nginx site, D8 systemd unit);
a `--check` verdict on an already-converged host skips validation entirely; and ownership changes look
innocuous in a diff while breaking the service (§2).

## 2. What the role deliberately does **not** touch

| Object | Rule | Reason (measured) |
|---|---|---|
| `license.key`, `machine.key`, `webplatform.key`, `.tmp-manage-key` | mode only (`0640`), **owner stays `yougile:yougile`** | the running server writes these itself — `license.key` mtime equals licence-activation time. Root ownership = group-read for the service = broken renewal |
| `/etc/ssl/yougile-ca/*` | created **only if absent** | regenerating the CA invalidates every leaf and every client trust anchor |
| `database/` | never | the whole product state lives inside `/opt/yougile/yougile` |
| `conf.json` | JSONC edited in place with a backup, never templated | it is JSONC + CRLF; `from_json` fails on it |

> **⚠ Corrected 2026-12-29 (see §16.3): the row above describes intent, not enforced state.**
> `80_hygiene.yml`'s tightening loop lists only `license.key`, `machine.key` and
> `webplatform.key`. `.tmp-manage-key` is named in that file's own comment header but is
> **absent from the loop**, and it measured `0644` (world-readable, 20 bytes) on the live
> guest. Because no task asserts it, `--check --diff` cannot report drift on this file and a
> green line-1 result says nothing about its mode. Separately: `conf.json` measured **LF**,
> 945 bytes, on 2026-12-29 — the CRLF note is stale for the current file.

## 3. Verification set (all read-only, run after any change)

```bash
# guest
systemctl is-active yougile nginx ufw
sudo stat -c '%a %U:%G %n' /opt/yougile/yougile/{conf.json,license.key,machine.key,webplatform.key}
sudo grep -ciE "EACCES|permission denied" /var/log/yougile/server.log   # expect 0
# workstation
curl -s -o /dev/null -w '%{http_code}\n' https://yougile.jol.lan/team/  # expect 200, system trust, no -k
timeout 5 bash -c 'cat < /dev/null > /dev/tcp/10.40.40.72/8001' && echo "OPEN — DEFECT" || echo "refused (correct)"
```

Known probe traps: a missing `--cacert` against the internal CA yields `000`, and reading the CA from a
non-root shell under its `0700` directory also yields `000`. Both look identical to an outage — re-run
with the anchor pinned before believing a failure.

## 4. Accounts, licence, API keys

- **Licence activation** is an owner web-UI action. `license.key`/`machine.key` are host-bound; a rebuilt
  guest must re-activate. Verify by **mtime**, not by log line order.
- **First admin account** is a web signup. Agents must not set passwords **without an explicit
  owner instruction**: the boxed install ships a vendor operator task that sets any user's
  password without knowing the old one (§16). Using it is a mutation of production auth state.
- **There is no API-key screen.** Mint with `scripts/yougile/mint-api-key.sh` on the guest (prompts, stdin
  bodies, shreds raw responses, stores `0600`, verifies with `GET /api-v2/users/me`).
- **Revocation proof is a live `401`**, not the file — this app flushes memory to disk with lag.
- ⚠ `database/db.api-key.data` is keyed **by the secret itself**: any structure dump must mask *keys*, not
  only values. Truncating to N characters still leaks a high-entropy prefix.
- API surface is authoritative from the instance: `GET http://127.0.0.1:8001/api-json` (OpenAPI 3.0,
  73 operations). List envelopes are `{paging, content}`; `idempotencyKey` works on
  projects/boards/columns but **not** string-stickers; **no `DELETE` exists** for
  projects/boards/columns/stickers — undo means UI deletion or guest restore.

## 5. Board content

`scripts/yougile/bootstrap-hierarchy.py` is idempotent (proven: second run created 0 objects). Rate limit
50 req/min/company; the script paces at 1.5 s and retries on 429. Company id comes from
`GET /api-v2/companies`, not `users/me` (which has no company field).

## 6. Backup and restore

Nightly job `jol-lab-hv02-nightly`: `schedule 04:50`, `mode snapshot`, `storage jol-pbs01`,
`prune-backups keep-daily=7,keep-weekly=4,keep-monthly=6`, `repeat-missed 1`. Server-side
`pbs-store-prune` is `disable true` — **retention lives only in the job**.

**Encryption status is verifiable without a key:**
`proxmox-backup-client snapshot files <snapshot>` prints a per-artefact `crypt-mode`
(`encrypt` / `sign-only` / `none`). Measured on 2026-12-26: this tenant's backup reports `encrypt` with
key fingerprint `73:2e:82:38:…`, and a keyless restore fails with
`missing key - manifest was created with key 73:2e:82:38…`. Do **not** use `encryption.enc` counts or
artefact magic bytes — both are invalid on PBS 4.x.

### Restore procedure

```bash
# whole-archive/whole-guest restore to a NEW vmid (never overwrite the running guest)
# RUNS ON pve-prod-hv02 — the verb is `qmrestore`; `qm restore` does not exist.
qmrestore jol-pbs01:backup/vm/316/<snapshot> <free-vmid> --storage vmdata
```

> **⚠ Corrected 2026-12-29.** The command previously published here was
> `qm restore remote:jol-pbs01:backup/vm/316/<snapshot> --vmid … --storage vmdata`. It was
> executed and returned `ERROR: unknown command 'qm restore'`. The §12 drill that actually
> passed used `qmrestore`. A recovery command that fails at the moment of need is the worst
> kind of documentation defect, so this note is deliberately loud.

Hard constraints learned the expensive way:

1. **File-level restore is unavailable on these backups** — the manifest has no `catalog.pcat1.didx`.
   Recovery is whole-archive only. Do not promise per-file restore in an incident.
2. **Never invoke the nightly job to "test" something.** Running a job executes its `prune-backups`
   clause immediately; on 2026-12-26 that deleted the pre-CA anchor snapshot
   (`ns/jol-hv02/vm/316/2026-12-26T02:50:03Z`), which has no undo channel.
3. **The backup encryption key is the single point of failure.** It lives in
   `pve-prod-hv02:/etc/pve/priv/storage/jol-pbs01.enc` (256 B, `0600`; read verbatim by
   `pbs_get_encryption_key`). Losing it makes every backup of 301–303 and 316 permanently unreadable.
   Custody is **outstanding** — see `CHG-pbs01-backup-key-custody.md`.
4. Rotation is **not** revocation: old snapshots keep needing old keys, and pmxcfs
   `config.db`/`-wal` retain every historical value.

## 7. TLS and the internal CA

Leaf is re-issued by re-running the role only if files are absent; to re-issue deliberately, generate a
CSR with `-keyout` (existing key) + `-addext subjectAltName=DNS:…,IP:…` and sign with
`-copy_extensions copy` — without that flag the SAN is dropped. Trust distribution is **per machine**:
export `ca.crt` to `/usr/local/share/ca-certificates/` then `update-ca-certificates`, and prove it with a
`curl` that needs neither `-k` nor `--cacert`. CA private-key escrow is **outstanding**
(`CHG-hv02-yougile-ca-escrow.md`, `docs/runbooks/internal-ca-key-escrow.md`).

## 8. MCP and AI clients

The gate is **per company** and stored as `useMcp` in
`database/companies/db.company-<uuid>.latest.data`. Read **all** companies — a glob with `head -1` can
return a different tenant. As measured: `Journey Of Life` = `admins`, the stray `Profile` company =
`all`. Connections are created per user from Profile → *AI assistants (MCP)*, with a Read or Read/Write
level and OAuth browser sign-in; preference writes commit over the websocket, so **no HTTP request
appears in the access log when a save succeeds** — verify by reading the stored value, never by
"nothing was logged".

## 9. Client usage note (corrected 2026-12-26)

The estate instance is **in active use from a browser** (`Firefox 162` polling `/data/endpoint` and
`/data/time-v2` on a three-minute cadence; 418 `/data/*` requests recorded today). The **AppImage desktop
client remains configured to `yougile.com`** — its stored config references
`https://yougile.com`/`user-data.yougile.com` and its only established socket is `168.113.248.67:8443`.
Treat the desktop app as **not yet cut over**: work entered there lands in the cloud tenant, not here.

> **⚠ 2026-12-29: the same confusion reached the browser, not just the AppImage.** During the
> credential recovery in §16 the operator was found signed in to the **public cloud** tenant
> while believing it was the estate. Both tenants carry a company named `Journey Of Life` and
> an `Example Project`, and the two administrator addresses differ by a single character — a
> digit `0` in one, the letters `of` in the other. Personal addresses are deliberately not
> reproduced here (AGENTS §1.6). Discriminate by the **host in the address bar** and by
> project count: the estate serves five projects, including the four tenant slugs the audit
> names, while the cloud tenant showed one. Anything entered in the cloud tab is outside
> `jol-pbs01` and outside every control in this runbook.

## 10. Open items and stop conditions

Open (see the audit for evidence): client cutover, CA-key escrow, backup-key custody, C4 **Gate 0**,
`/admin` returning 200 with SMTP empty, a single unprotected never-restored backup, demo content and the
stray `Profile` company, `#323` rename, and onboarding to `roles/common`/`base_firewall`/`monitoring`.

Stop if: `--check --diff` proposes rewriting `database/` or the licence keys; the CA exists but a task
would regenerate it; firewall rules would be applied after `ufw` is enabled; or any step would print key
material.

## 11. Definition of done (adopted by the owner on 2026-12-26)

These six lines **replace** the six-domain weighted rubric in `docs/audit/yougile-config-audit-20261226.md`
§1 as the measure of this deployment. That rubric is retired as a planning instrument — not deleted, it is
valid history — because a percentage without an agreed acceptance target cannot show progress, and it was
invented by the same agent reporting it.

| # | Done when | Test (read-only unless noted) | Owner of the action |
|---|---|---|---|
| 1 | `main` describes the host | `ansible-playbook … --check --diff` reports **zero diff blocks**. The `Update apt cache` verdict is excluded: it reads `changed` whenever `cache_valid_time` (3600 s) has aged, under check mode, with no diff | agent |
| 2 | A restore has actually been performed and verified | Whole-archive restore of VMID 316 to a **new** VMID, boot it, confirm the app serves and the board data is present. File-level restore is impossible on these backups (no `catalog.pcat1.didx`) | **owner** (agent prepares and verifies) |
| 3 | Both crown jewels are in custody with a passing rehearsal | `CA key` and `jol-pbs01 backup key` wrapped to age, sha anchors match, and each has a **serving proof** — the CA signs a throwaway CSR; the backup key completes a restore | **owner** (physical shares) |
| 4 | VMID 316 has ≥2 backups and one is `protected` | `pvesh get /nodes/…/storage/jol-pbs01/content` shows ≥2 rows for `/vm/316/`, one with `protected: true` | agent or **owner** — protect is scriptable with the tenant push token (§12.1, re-verified §15.1) |
| 5 | `/admin` is restricted **or** the exposure is recorded as accepted | Either `standaloneAdminConsole` off / nginx allowlist in place, or a dated decision naming the risk and its compensating controls | **owner decision** |
| 6 | The board worked in daily is this estate's | AppImage server URL = `https://yougile.jol.lan`, or the AppImage is removed/disabled so no work can land in the cloud tenant | **owner** (in-app GUI step) |

> **⚠ 2026-12-29: line 5's substituted open item is closed.** §13 replaced line 5 with
> "admin-account recovery (SMTP empty)". That item no longer stands: recovery was achieved by a
> different mechanism, and the API-key rotation it was blocking is complete. See §16.

Rule attached to this list: **no further YouGile records, audits or percentages are opened unless one of
these six lines fails or needs correcting.** Verification precedes claims; `--check` is not runnability;
never invoke the nightly job to test anything, because its `prune-backups` clause executes immediately.

## 12. Restore drill — executed and passing, 2026-12-26 22:07Z (closes DoD line 2)

> **⚠ §12.1's capability claim was re-verified TRUE on 2026-12-29 — see §15.1.** The tenant
> push token can protect a snapshot. An earlier revision of §15.1 said otherwise; it was wrong and has
> been retracted. The *invocation form* in §12.1 is still not reproducible on this node's client build.

Ran on `pve-prod-hv02` as root against `jol-pbs01:backup/vm/316/2026-12-26T20:06:25Z`, restored to
scratch VMID **317**, booted **with no virtual NIC**, verified, destroyed.

| Step | Result |
|---|---|
| `qmrestore` of the encrypted snapshot | **rc=0**, 53 687 091 200 bytes in **16.2 s** (3155 MB/s); client used `Fingerprint: 73:2e:82:38:a3:63:51:87` from `priv/storage/jol-pbs01.enc` |
| Guest-identity collision handled by PVE | `backup uid … is in use by guest 316, keeping uid …` — the clone got a fresh UID automatically |
| Isolation | `qm set 317 --delete net0 --onboot 0` → **0** `net0` lines; `ipconfig0` remains in the config but is inert with no NIC |
| Boot / agent | agent answered ≈60 s (no network involved); `:8001` bound **8 s** into the wait loop |
| Services and app | `yougile=active nginx=active`; `http://127.0.0.1:8001/team/` → **200** with a **1700-byte** body; `/ws/info` → 200; `/api-v2/projects` → **401** (listener alive, auth enforced) |
| Data fidelity | **54** files in `database/`, **1344 KB**; `ca.crt` and leaf present |
| Errors | **0** `EACCES`/`permission denied` in the app log |
| Teardown | `destroy rc=0`; no residual config; **0** `vm-317` volumes in `pvesm list` and `zfs list`; source backup still present; VMID 316 `running`; estate `/team/` → 200 |

**Verdict: the encrypted nightly backup is restorable and the restored instance serves real content.**

### Two probe defects that produced a false FAIL on the first attempt (21:58Z)

1. **Wrong path.** I probed `/login`, which returns **404 on the live guest too** — `/login` is not a
   server route (the SPA is served under `/team/`). Correct probes: **`/team/` → 200**, `/ws/info` → 200,
   `/api-v2/projects` → 401, `/` → 302. A 404 here says nothing about restoration.
2. **No port wait.** The first run curled immediately after the agent answered; the app had not yet bound
   `:8001`, so `curl` reported **`000`** — indistinguishable from a dead service. Poll `ss -lnt | grep
   :8001` before the HTTP check. `000` is a transport failure; `404` is a wrong path; **`401` is a healthy
   API** — the three must not be conflated.

### Standing constraints for repeating this drill

- Never invoke the nightly job as a test: `prune-backups` executes immediately (§6).
- Never assign the clone a NIC on VLAN 40 while VMID 316 runs — `ipconfig0` still says `10.40.40.72`.
- This proves restore via **PVE's stored key**, not via a custody copy; the custody-copy variant is
  scheduled after C4 Gate 0.
- Whole-archive only: these backups have no `catalog.pcat1.didx`, so file-level restore cannot be tested.

### 12.1 Follow-through 22:14Z — the proven backup was marked protected, and the channel is scripted

`proxmox-backup-client snapshot protected update vm/316/2026-12-26T20:06:25Z true` (run on hv02, key
referenced by the existing storage config, token secret read from `priv/storage/jol-pbs01.pw` into the
environment rather than `argv`) returned rc=0, and protection was read back **twice** from independent
surfaces: client `snapshot protected show` → `true`, PVE
`/nodes/…/storage/jol-pbs01/content` → `protected = 1`.

**Correction to §11 line 4's classification.** Marking a PBS snapshot protected does **not** require the
GUI — `proxmox-backup-client snapshot protected show|update` works with the tenant push token
(`DatastorePowerUser`). This is the second PBS capability this estate had recorded as GUI/API-only and
found to be scripted after all (the first was `namespace create`, §R of
`CHG-hv02-pbs-backup-encryption-keys.md`). Both cases came from testing the *client* binary rather than
only `proxmox-backup-manager`, and both earlier conclusions had been carried forward as fact.

⚠ The same command set includes `snapshot forget` and `group forget` — **destructive** verbs that may now
also be reachable with a push token. They were **not** tested, and any deletion of backup data stays a
separately approved action under `docs/compliance/erasure-log.md`, per the existing
`CHG-pbs01-protect-snapshots` change class.

Line 4 remains open only on the count: one backup exists, now protected; the 04:50 nightly should produce
the second without intervention, which must be verified from the landing directory name rather than from
the job's completion log.

## 13. `/admin` investigation 2026-12-27 — DoD line 5's premise is **false**; no rule was added

The owner asked for an `/admin` restriction through the role. Before writing one, the surface was measured
from a non-allowlisted source (`pve-prod-hv02`, which does not trust the internal CA, so `-k`):

| Probe | Result |
|---|---|
| `GET /admin`, `GET /team/`, `GET /` (followed) | **identical body**, sha256 `b8b72174f1befa98…`, 1700 bytes each |
| `GET /admin/settings`, `/adminx` | same 1700-byte shell as `/admin` |
| `GET /totally-made-up-path` | **different**, 83 bytes → the app does distinguish unknown paths |
| `POST /data/endpoint` (unauthenticated) | `{"result":"error","error":"userId not defined"}`, 47 bytes |
| `GET /api-v2/projects`, `/users`, `/companies`, `/webhooks` | **401** on all four |

**Conclusion: there is no `/admin` endpoint to restrict.** `/admin` is a client-side route prefix served the
same SPA shell as the application root; every functional path requires a session (`/data/`) or an API key
(`/api-v2/*` → 401). A `location = /admin { deny all; }` rule would block nothing that is not already
public — the same bytes are reachable at `/` — while breaking legitimate deep-links into the admin console
that `standaloneAdminConsole: true` exists to provide. **It was therefore not implemented.** Writing it
would have been security theatre with a functional cost.

### Why the earlier "admin console exposed" claim was wrong

The audit recorded `/admin → 200` as evidence of exposure. A 200 on an SPA tells you nothing: the shell is
returned for every registered route prefix. The test that matters is **compare the body against the
application root**, plus probe the backing endpoints. Both are now in this runbook.

### The real residual risk on this line, which is not `/admin`

| Item | Status |
|---|---|
| Admin-console authentication | ✅ enforced server-side (`userId not defined` without a session) |
| API authentication | ✅ 401 unauthenticated on all probed `/api-v2` paths |
| **Admin-account recovery** | ⚠ **superseded 2026-12-29 — see §16: a supported reset path DOES exist** (`./server task set-password`, loopback `/manage`). The SMTP wording was also imprecise: `conf.json` holds the vendor **example** block, which the app logs as `SMTP settings are set to example in conf.json, skipping…`. The conclusion that followed from the missing reset path — one account on a 2-seat licence equals lockout-to-reinstall — **no longer applies**; the residual risk on this row is now the world-readable `/manage` key (§16.3), not password loss |
| `/api-json` served unauthenticated | acceptable/known — it exposes the 73-operation spec. Restricting it at nginx is a *legitimate*, low-cost rule (the SPA never needs it). Not done here; needs an owner decision |

Line 5 is therefore closed **as stated** (no exposure exists) and **replaced by a narrower open item**:
admin-account recovery. Either configure an SMTP relay reference, or accept single-account lockout risk in
writing, or record that recovery = restore from the protected backup.

**None of those three options survived contact with §16.** The account is recoverable without
mail and without the old password, and a restore recovers *data* only — it reproduces the same
lost password hash and the same API-key registry, so "recovery = restore" conflated two
different things and would have wasted an incident's worth of effort.

## 14. DoD line 4 closed 2026-12-26 22:35Z — two backups, one protected

> **⚠ Evidence superseded 2026-12-29 — read §15 before relying on this table.** The
> line-4 test still passes, but the second snapshot named below
> (`2026-12-26T22:35:16Z`) **no longer exists**, and the datastore now holds four
> snapshots rather than two. The table is retained as the record of what was measured
> on 2026-12-26; it is not current state.

| Snapshot (directory name on `pbs01`, `ns/jol-hv02/vm/316/`) | protected | crypt-mode / key |
|---|---|---|
| `2026-12-26T20:06:25Z` | **yes** | `encrypt` / `73:2e:82:38:a3:63:51:87` |
| `2026-12-26T22:35:16Z` | no | `encrypt` / same key |

### How the second backup was taken, and why not by waiting

The nightly `jol-lab-hv02-nightly` fires at **04:50 Europe/Vilnius**, which was still 4h15m away
(node clock read `00:33 EET` = `22:33Z`). VMID 316 held a single copy of a live production board, so the
second snapshot was taken deliberately rather than left to the schedule:

```bash
vzdump 316 --storage jol-pbs01 --mode snapshot      # NO --prune-backups → nothing can be deleted
```

Omitting the retention clause is the point: invoking the *job* executes its `prune-backups` immediately,
which is how `ns/jol-hv02/vm/316/2026-12-26T02:50:03Z` was lost on 2026-12-26. Verified afterwards that the
protected anchor survived and the directory count went **1 → 2**.

### What two backups do and do not buy here — stated plainly

- **Same-day, 2h29m apart.** RPO diversity is weak; the real second point of recovery arrives with the
  02:50Z nightly. Line 4 is satisfied as written, and the nightly should still be verified by directory
  name after it runs.
- **Incremental and chunk-shared.** `22:35:16Z` reused dirty-bitmap deltas, so both snapshots reference
  common chunks under `pbs-store/.chunks`. Two snapshots are not two physical copies: they protect against
  bad writes and accidental group deletion, **not** against loss of the datastore or the site.
- **Both depend on one key.** The same `priv/storage/jol-pbs01.enc` decrypts both. Until that key is in
  custody with a rehearsal (line 3), the whole backup set has a single point of failure — which is the
  actual reason line 3 outranks anything else remaining on this list.
- **Protection is not off-site.** `protected` prevents prune/forget; it does not replicate anywhere
  (no sync job exists).

## 15. DoD line 4 evidence decayed — §14's second backup was pruned (re-measured 2026-12-29 18:56Z)

Opened under §11's own rule: a record may be raised when a done-line "fails or needs
correcting". **Line 4 does not fail** — it still passes — but the evidence §14
published is no longer true, and a reader following §14 would believe a snapshot
exists that does not.

Inventory read directly from the datastore on `pbs01`,
`/backup-pool/pbs-store/ns/jol-hv02/vm/316/`, checking for the `.protected` marker
file inside each snapshot directory:

| Snapshot | `.protected` | Note |
|---|---|---|
| `2026-12-26T20:06:25Z` | **yes** | the §12 restore-drill anchor, 3 days old at this read |
| `2026-12-27T02:50:00Z` | no | nightly |
| `2026-12-28T02:50:02Z` | no | nightly |
| `2026-12-29T02:50:11Z` | no | nightly, newest |
| `2026-12-26T22:35:16Z` | — | **absent** — this is the row §14 published as the second backup |

*The `protected` column above is the 18:56Z measurement. §15.1 records the newest nightly
being protected at 19:41Z the same day; §15.2 records why the reported GUI action had left
no trace on either management API.*

### What removed it, and why the section that warns about it did not survive it

§14 took the second snapshot with `vzdump 316 --storage jol-pbs01 --mode snapshot`
and deliberately omitted `--prune-backups` so that invocation could delete nothing.
That reasoning was correct and still is. What it did not cover is that the **nightly
job** runs its own `prune-backups` clause on schedule, and a manual snapshot in the
same group is inside its reach. This is precisely the mechanism that destroyed
`2026-12-26T02:50:03Z`, which §14 records as a warning — the warning was right, and
the evidence it was written to protect was later removed by the same clause.

### What this changes about line 4, in both directions

- **Still MET.** Four rows exist for `/vm/316/` and one carries `.protected`, which is
  the test as written. The recorded score of 3 of 6 does not move.
- **Improved.** §14's caveat "same-day, 2h29m apart, RPO diversity is weak" no longer
  describes reality: three consecutive nightly points now exist, so genuine
  time-separated recovery points arrived without anyone intervening.
- **Worsened, and this is the actionable part.** Protection sits on the **oldest**
  snapshot. Three of the four are unprotected and inside the prune policy. If the
  anchor is forgotten, pruned by a retention change, or found corrupt, nothing else in
  the group is protected at all. §14's closing claim that "protection is not off-site"
  remains true and is now the lesser of the two problems.

### Recommended follow-up — performed 2026-12-29 19:41Z

The **newest** nightly (`2026-12-29T02:50:11Z`) is now `protected`, so the protected
copy is also the freshest recovery point. Done with the tenant push token over REST
(`PUT /admin/datastore/pbs-store/protected` → 200), read back three ways: API
`{"data":true}`, the `.protected` marker on disk, and the `protected` column of
`pvesh get …/storage/jol-pbs01/content`. Reversible by clearing the same flag. This
was performed only after the owner reported having protected it in the GUI and the
read-back came back negative — see §15.2.

### 15.1 Correction: §12's "push token can protect" claim is **true** (re-measured 2026-12-29 19:41Z)

**An earlier revision of this section, pushed ~75 minutes before this one, retracted that
claim. That retraction was wrong and is withdrawn.** Protecting a snapshot **does** work
with the tenant push token. Measured from `pve-prod-hv02` with
`backup-jolhv02@pbs!hv02-push`, using only the credential on disk (value never printed):

| Call | Result |
|---|---|
| `GET …/admin/datastore/pbs-store/protected?…&ns=jol-hv02` | **200** `{"data":false}` — the nightly was **not** protected |
| `GET …/admin/datastore/pbs-store/snapshots?ns=jol-hv02…` | **200** with real rows |
| `PUT …/protected?…&protected=true` | **200** |
| `GET` again | **200** `{"data":true}` |

Corroborated out-of-band on `pbs01`: `.protected` exists in
`ns/jol-hv02/vm/316/2026-12-29T02:50:11Z/` (owner `backup`, mtime 21:41:14 +0200), and the
access log carries the 200s under the tenant identity from `10.60.60.21`.

#### The two errors that produced the earlier 403

1. **Wrong ACL path shape.** PBS namespace grants live at
   `/datastore/<store>/<ns>` — **not** `/datastore/<store>/ns/<ns>`. The temporary
   principal was granted at the `ns/` form, so the grant attached to a path that no
   permission check consults, and every call 403'd regardless of how the role was bound.
   The 403 body names the path it actually checked (`/datastore/pbs-store/jol-hv02`);
   reading it instead of theorising would have shown the mismatch immediately. The
   "three grant-binding variants" were three variants of the same wrong path.
2. **The teardown deleted a live grant.** Re-testing the tenant token at 21:37 returned
   403, while the identical read had returned **200 at 15:47:59** the same day. The only
   known write to `acl.cfg` in that window is this agent's teardown at **21:22:46**. The
   `--delete` step did not remove only the temporary principal: row 4 of `acl.cfg` was
   left holding `backup-jolhv02@pbs` alone, and because PBS applies privilege separation
   to API tokens, a token inherits **nothing** from its user — it needs its own row.

#### Production impact of error 2, and the repair

The nightly push needs `Datastore.Backup` on exactly that path, so the next `vzdump`
(04:50 Europe/Vilnius) would have **failed**. Repaired with:

```bash
proxmox-backup-manager acl update /datastore/pbs-store/jol-hv02 DatastorePowerUser \
  --auth-id backup-jolhv02@pbs!hv02-push
```

`diff` of `acl.cfg` before/after shows **one line changed**, restoring row 4 to the shape
the four peer tenants already use. Independent confirmation that the grant is what gated
access: `pvesh get /nodes/pve-prod-hv02/storage/jol-pbs01/content` had failed with
`Cannot find datastore 'pbs-store', check permissions and existence!` and now lists every
snapshot normally.

#### Claims retracted by this correction

- "A separate, **pre-existing** asymmetry … not attributed to this work" — **withdrawn.**
  The missing token row was created by the teardown above, not inherited.
- "`pvesh get …/content` fails on this node while the other two tenant storages list
  normally" — **no longer true** after the repair.
- "the documented route for protecting a snapshot on this estate is the PBS GUI as
  `root@pam`" — **withdrawn.** The push token suffices; `Datastore.Modify` comes from
  `DatastorePowerUser`, which the token already held before it was deleted.
- `GET /access/permissions` returning `{"data":{}}` was read as evidence of a broken
  grant. It is not: that call reflects the *authenticated* principal's own view, so an
  empty result from a low-privilege probe proves nothing about the target.

#### What §12.1 still gets wrong — the invocation, not the capability

On this node's `proxmox-backup-client` (1.0, shipped by PVE 8) §12.1's exact command form
is **not** reproducible:

- `--repository` accepts `[[auth-id@]server[:port]:]datastore` and **rejects a namespace
  suffix** — `datastore/ns` fails `parameter verification failed - 'repository': value
  does not match the regex pattern`. The namespace is a separate `--ns jol-hv02`.
- `--repository` is a **subcommand option**; as a global flag before the subcommand it
  yields `no such command '--repository'`.
- The `snapshot …` subcommands do **not** read `PBS_AUTH`; with it exported they fail
  `error building client for repository … - no password input mechanism available`.

`§12.1` recorded rc=0 from this same client on 2026-12-26, so a working form exists and
has not been re-derived here. Until it is, use the REST route above — it is the same
endpoint the client calls, and it is what this correction is evidenced by.

### 15.2 The GUI action reported as done never reached the server (2026-12-29 21:35)

The owner reported that `2026-12-29T02:50:11Z` had been protected in the PBS GUI. It had
not, and no part of the estate recorded the attempt:

| Check | Result |
|---|---|
| `.protected` marker for that snapshot | **absent** at 21:35 (present at 21:41 after this work) |
| Newest `.protected` anywhere in the datastore | 2026-12-27T00:16:04 — the §12.1 action, not a GUI one |
| Browser-user-agent API requests to `pbs01` today | **0** of 78 807 |
| Control: same grep on the previous log | **48 677** Firefox lines as `root@pam` from `10.10.10.51` — the probe works |
| Browser requests to `pve-prod-hv02` (8006) today | **0** |
| `PUT`/`POST` on the `protected` route today, before this work | only this agent's own 400/403 attempts |

The control line matters: without it, "0 matches" is indistinguishable from a broken
grep. So the action was not performed against either management API — no rejected
attempt, no partial write. The likely explanations are a stale GUI view or a click that
did not submit; **neither is provable from the server**, and it is recorded as
unattributed rather than explained.

This is the second time in this estate that a reported action left no server-side trace
(the first being a `jobs.cfg` copy run on the wrong host). The standing rule it
justifies: **a PBS/PVE action is not done until the target host's own log or filesystem
shows it**, and the verifying probe must be run against a control that proves the probe
can detect success.

### Method note — how this was measured, and one probe that failed loudly

`pvesh get /nodes/hv02/storage/jol-pbs01/content` was **not** usable in this pass: the
`hv02` ssh alias failed name resolution from the workstation, and an earlier attempt
returned empty output only because stderr had been discarded — an empty result from a
broken probe is not an empty datastore. The directory listing above is therefore the
primary source for this section, and the `.protected` marker file is the authoritative
on-disk signal for protection.

## 16. Admin-account recovery — §13's "no reset path" is **false** (2026-12-29T21:48Z)

Opened under §11's rule (a record is due when a line "fails or needs correcting"). This one
matters more than a stale table: for a full day the estate believed that a lost admin password
meant **lockout-to-reinstall**, and that belief was load-bearing — it drove the decision not to
revoke the disclosed API key, and it ranked a guest restore above several cheaper options. None
of that was true.

### 16.1 What the install actually ships

`/opt/yougile/yougile/tasks/` is a vendor **operator CLI suite**, driven from the app directory:

```bash
# RUNS ON guest 316, as root (or via the service account)
cd /opt/yougile/yougile && sudo -u yougile ./server task <name> [<args>…]
```

Each task POSTs to a **`/manage/` control plane on `localhost:8001`**, authenticated by
`conf.manageKey` or the contents of `.tmp-manage-key`. The relevant verbs:

| Task | Arguments | Effect |
|---|---|---|
| `set-password` | `<email> <new password>` | resets a user's password — **no old password, no e-mail** |
| `add-user` | `<email> <name> <password>` | creates a user with a password directly |
| `add-admin-to-company` | `<userId> <companyId>` | grants admin in a company |
| `change-user` | `admin\|user <email> <companyId>` | toggles the admin flag |
| `change-email` | `<old> <new>` | rewrites a login address |
| `list-users`, `list-companies`, `remove-user`, `check-data`, `show-license`, `update` | — | inventory and maintenance |

Proven read-only before anything was mutated:

```
cd /opt/yougile/yougile && sudo -u yougile ./server task list-companies
  Version=2.18 ix=87 · Server time 29 Dec 23:41
  Journey Of Life  c56123b5-2ea2-4f79-999d-55401876e154  (main)
```

The three password routes in the SPA (`/data/pass-change`, `/data/recovery-request`,
`/data/recover`) are *not* the whole surface, and the OpenAPI document at `/api-json` does not
describe `/manage/` at all. **Enumerating only the REST spec is how §13 concluded a capability
was absent.** The `setPassword`/`resetPassword` strings that look like an admin console feature
are localization entries for the reset *e-mail* — the real admin capability is the CLI above.

### 16.2 What was executed, and how each step was proven

| Step | Evidence used | Result |
|---|---|---|
| Reset the admin password | task printed `Done`; **and** `db.auth.data` (`email`, `passHash`) mtime moved | `21:48Z` → flush landed `21:49Z`, **one minute late** |
| Prove the credential, not the banner | `POST /api-v2/auth/companies` with the new value, plus a **wrong-password control** | `200` (1 company) vs **`401`** vs `400` on empty → the endpoint does verify |
| Mint a successor key | `POST /api-v2/auth/keys` | **`201`**, 64 chars |
| Repoint every consumer | sops store `600`, guest `/root/yougile-api-key` `600`, `hermes-gateway` restarted, Qoder MCP respawn | all carry the successor |
| Revoke the disclosed key | `DELETE /api-v2/auth/keys/<old>` | `200 {"result":"ok"}` |
| **Prove revocation** | live `users/me` with the disclosed value, recovered from the leak cache by its recorded SHA-256 | **`401`** at `22:15:54Z` |
| Prove the web login path | `POST /data/key` correct vs wrong password | `200 150 B` (session key issued) vs `200 72 B` (`Неверный e-mail или пароль`) |

Two measurement traps, both of which produced a wrong verdict before being caught:

1. **`db.auth.data` did not move when first read**, seconds after a successful task. §4 already
   warns that this app flushes with lag — the same lag made `db.api-key.data` look untouched
   after a proven `201`. **File mtime is not a gate for a credential mutation; the functional
   probe is.**
2. A byte-scan for the leaked token returned **zero matches** and read as "not in the cache".
   The pattern was `[A-Za-z0-9]{64}` and the token contains `-`/`_`. Widening the class found it
   immediately. An absence derived from a guessed charset is not an absence.

### 16.3 The exposure this mechanism creates — and the role gap behind it

`.tmp-manage-key` measured **`0644`, 20 bytes, `yougile:yougile`**. That key can create users, set
any user's password, and remove users — a **broader** privilege than the API key that was the
subject of the disclosure incident, and §2's table claims the role sets `0640` on it. It does not
(§2 note). Compensating control: `8001` is loopback-only and ufw denies it externally, so the
blast radius is *local accounts and processes inside the guest*, not the LAN.

Required fix, deliberately **not** applied by hand (a guest-only edit is what ADR-0013 forbids):
add `.tmp-manage-key` to the `80_hygiene.yml` loop, and make the role's own `conf.json` backup
`0600` — the existing `conf.json.bak-*` was `0666` and contains the SMTP block.

### 16.4 Cautions for reuse

- `set-password` takes the password in **argv**: visible in `ps` and in shell history. Pipe it on
  stdin and generate the value; do not type it into a chat client.
- `/manage` calls do not appear in the nginx access log the way `/data/*` and `/api-v2/*` do, so
  an operator cannot audit them from the web log.
- The product supports 2FA on login (`/data/key` returns a `nextStep`). For a single-admin
  instance, that is worth more than password length.
- Do **not** revoke a credential before a successor is proven live in every consumer; that rule
  reversed here only because the successor existed. See §4.

## 17. Backup state re-measured 2026-12-29 — and protect is reachable through PVE

### 17.1 Inventory

`pbs01:/backup-pool/pbs-store/ns/jol-hv02/vm/316/`, read by directory name and by the
`.protected` marker, cross-checked against `pvesh …/content`:

| Snapshot | protected | origin |
|---|---|---|
| `2026-12-26T20:06:25Z` | **yes** | §12 restore-drill anchor |
| `2026-12-27T02:50:00Z` | no | nightly |
| `2026-12-28T02:50:02Z` | no | nightly |
| `2026-12-29T02:50:11Z` | **yes** | nightly |
| `2026-12-29T21:27:50Z` | **yes** | deliberate pre-recovery snapshot, this session |

This supersedes §15's four-row table (measured earlier the same day) and §14's two-row table.

### 17.2 Taking a snapshot that cannot delete anything

```bash
# RUNS ON pve-prod-hv02 — no --prune-backups clause, so no deletion verb exists in the command
vzdump 316 --storage jol-pbs01 --mode snapshot
```

Measured: `rc=0`, **3 s**, dirty-bitmap incremental reused 49.36 GiB of 50.0 GiB, and
**zero lines mentioning `prune`** in the output. The `protected` marker of the anchor was
re-read afterwards and was intact. §14's warning about invoking the *job* still stands — the job
carries a retention clause and runs it immediately.

### 17.3 Protection does not need the PBS token

```bash
# RUNS ON pve-prod-hv02
pvesh set "/nodes/pve-prod-hv02/storage/jol-pbs01/content/<volid>" --protected 1
```

Verified by two independent read-backs: PVE's content JSON (`protected=1`) and the on-disk
`.protected` marker. This is a third path, alongside §12.1's tenant push token, and it handles no
PBS credential at all. Note `drive-scsi0.img.fidx` for a fresh incremental is ~414 KB because it
is a chunk-reference index, not the payload — do not read it as "the backup is 400 KB".

### 17.4 What protection buys, and what it does not

| Threat | `protected` helps? |
|---|---|
| Nightly `prune-backups` removing a good snapshot | **yes** — the only thing it does |
| Loss or corruption of the `pbs-store` datastore | no — no sync job exists |
| Loss of `priv/storage/jol-pbs01.enc` | **no** — all five become permanently unreadable |
| Site loss | no |

Three of five snapshots now depend on a single encryption key that has never had a custody
rehearsal. That is why line 3 outranks everything else here, and no amount of protecting changes
it. Protection is also a one-way growth commitment: server-side pruning is disabled, so protected
rows pin their unique chunks until someone explicitly unprotects them.
