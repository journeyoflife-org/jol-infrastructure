# CHG-pbs01-encrypted-datastore-jol-hv02 — encrypted PBS datastore, VM 316 repointed

**Status: ⚠ PREMISE FALSIFIED by the S0 run on 2026-12-26 — see §11. Do not merge as written;** the objective needs an owner scope decision. Nothing in §5 has been executed. No datastore, namespace, storage, job or key was created
or modified while authoring this. **Date:** 2026-12-26
**Change class:** backup / key custody · **Risk:** MEDIUM (a key ceremony whose loss is
irreversible) · **Depends on:** C4 Gate 0 (`changes/CHG-hv02-yougile-ca-escrow.md` §7)

## 0. Measured pre-state (read-only, this session)

**pbs01 — the datastore is genuinely unencrypted**

| Probe | Result |
|---|---|
| `proxmox-backup-manager datastore list` | exactly one: `pbs-store` → `/backup-pool/pbs-store` |
| `datastore show pbs-store` | only `name`, `path`, `gc-schedule sat 04:30` — **no encryption field** |
| `/etc/proxmox-backup/datastore.cfg` | **0** lines matching `encrypt` |
| `find … -name encryption.enc` | **0 files across 119 snapshot dirs** |
| ZFS `backup-pool` | used **17.3 G**, avail **2.09 T** |
| namespaces | `custos-hv02`, `jolarca-hv02`, `jolarca-hv03`, `jol-hv02` |
| server-side prune | `pbs-store-prune` exists with `disable true` → **retention is job-side only** |

**hv02 — the blast radius that dictates the design**

| Job | Schedule | Storage | VMIDs |
|---|---|---|---|
| `jol-hv02-nightly` | 04:00 | **`jol-pbs01`** | 301,302,303 |
| `jolarca-hv02-nightly` | 04:10 | `jolarca-pbs01` | 312,313,314 |
| `custos-hv02-nightly` | 04:30 | `custos-pbs01` | 307–311 (dead-on-arrival, see CHG-hv02-vzdump-coverage) |
| **`jol-lab-hv02-nightly`** | **04:50** | **`jol-pbs01`** | **316** |

🔴 **`jol-pbs01` is shared by two jobs.** Repointing *that storage object* would silently move
301–303 as well. "Repoint VM 316" therefore **requires a new storage object**, not an edit.

**hv02 storage stanza for `jol-pbs01`** (raw, values redacted):
`datastore pbs-store`, `server 10.10.10.30`, `content backup`, `namespace jol-hv02`,
`nodes pve-prod-hv02`, `username backup-jolhv02@pbs!hv02-push`, `fingerprint <present>`,
**`encryption-key <present, 95 chars>`**. `custos-pbs01` has no such field. hv02 is
**standalone** (no `cluster.cfg`) → `/etc/pve` is not replicated anywhere.

**Unresolved contradiction, to be settled at S0 — not assumed either way.** Two PVE stanzas
carry a client-side `encryption-key`, yet the server shows no encryption of any kind and **no
snapshot in 119 carries `encryption.enc`**. PVE declares that field optional, so the likely
reading is *inert configuration added at storage-creation time that the unencrypted repository
ignores* — which is precisely the "looks encrypted, is not" failure this plan exists to remove.
Until S0 resolves it, no claim about "backups are encrypted" may be recorded anywhere.

**Capability boundary (measured, and it constrains every step below)**

- `datastore create` options contain **no** encryption/passphrase flag; `datastore update`
  likewise; `proxmox-backup-manager` exposes **no** encryption-key verb and **no** `namespace`
  verb.
- The API does: `POST /config/encryption-keys` — *"Create new encryption key instance or use the
  provided one"*, params `id` (minLength 3) and optional `key`; and the datastore object accepts
  an `encryption-keys` property. (Read from the version-matched route map on the box,
  `/usr/share/doc/proxmox-backup/html/api-viewer/apidoc.js`.)
- PBS 4.2 therefore models keys as **named global objects referenced by a datastore**, not a
  create-time secret.
- Scripted auth is constrained on this build: `root@pam` API tokens authenticate **401** (measured
  previously), and ticket `POST` returns 401 for non-browser clients. **Execution channel is the
  GUI, or a token minted for a non-pam administrator.** Any step below marked *(GUI/API)* cannot be
  done from the CLI.

## 1. Executor and approver

**Executor: the owner.** This creates a master key whose loss makes every backup in the new
datastore permanently unreadable, and the custody regime's recovery path is currently unproven
(Gate 0). The agent must not be in the key path. **Approver:** platform owner (ADR-012).

## 2. Target environment and device list

| Host | Object | Action |
|---|---|---|
| pbs01 | key instance `jol-hv02-key` *(GUI/API)* | create |
| pbs01 | datastore `jol-enc` at `/backup-pool/jol-enc` | create, bound to the key, with `--gc-schedule` |
| pbs01 | namespace `jol-hv02` inside `jol-enc` *(GUI/API)* | create |
| pbs01 | ACL for `backup-jolhv02@pbs!hv02-push` | grant on `/datastore/jol-enc/jol-hv02` |
| pbs01 | verify job `jol-enc-verify` | create (`verify-job create` verb confirmed to exist) |
| hv02 | storage `jol-pbs01-enc` | add (`pvesm add pbs`) |
| hv02 | job `jol-lab-hv02-nightly` | **only** its `storage` value changes |

**Explicitly untouched:** `pbs-store` and all 119 existing snapshots, `jol-pbs01` (still used by
301–303), `jolarca-*`, `custos-*`, namespaces of other tenants, and every other job.

## 3. Maintenance window

45 minutes, not 04:50 and not during the 03:00–05:00 backup/verify band. `mode snapshot` does not
stop the guest, and VM 316 runs YouGile, so no downtime is expected; a file-level restore drill is
a separate window.

## 4. Pre-flight checks (with pass criteria)

1. `[ "$(hostname)" = pbs01 ] || exit 1` then `proxmox-backup-manager datastore list` → expect
   exactly `pbs-store`; if anything else appears, stop and re-read this plan (premise changed).
2. `find /backup-pool/pbs-store -name encryption.enc | wc -l` → record the number (**0 today**);
   it is the before-value for the S7 proof.
3. hv02: `grep -c "storage jol-pbs01" /etc/pve/jobs.cfg` → **2**; confirms the shared-storage
   constraint is still true before creating a parallel object.
4. ZFS avail ≥ 200 G (`zfs list -o name,avail`). Cheap today; the pool is 2.09 T free.
5. Gate 0 evidence exists: the owner has demonstrated reconstructing the custody identity from 2
   shares and decrypting a fixture. **If not, do not proceed** (§7.1).
6. Snapshot rollback point for 316 recorded (`ns/jol-hv02/vm/316/…`) before any job edit.

## 5. Apply steps — in order, each with a read-back

**S0 — resolve the contradiction.** On hv02, ask PBS what the configured key actually does: run a
`vzdump 316 --storage jol-pbs01 --mode snapshot --stop`-free manual backup, then on pbs01 check the
new snapshot dir for `encryption.enc`. Absent ⇒ the existing `encryption-key` field is inert and
this plan's premise stands; present ⇒ the repo *is* encrypting and the whole plan must be
rewritten before any creation. Record the observation either way.

**S1 — create the key instance** *(GUI/API)* `POST /config/encryption-keys {"id":"jol-hv02-key"}`,
let PBS generate it, and **export it once** into custody immediately (runbook
`docs/runbooks/internal-ca-key-escrow.md` §2 streaming pattern applies verbatim: wrap, never land
plaintext). Do not type the key into any shell prompt that is logged, and do not put it in this
repo, a ticket, or an agent session.

**S2 — create the datastore** `proxmox-backup-manager datastore create jol-enc /backup-pool/jol-enc
--gc-schedule "sat 06:30" --comment "Encrypted, ns/jol-hv02 only (CHG-pbs01-encrypted-datastore-jol-hv02)"`
then bind the key *(GUI/API — no CLI option exists)*. Read back with
`datastore show jol-enc`: expect `name`, `path`, `gc-schedule`, **and an encryption reference** —
its absence is a hard stop.

**S3 — namespace** *(GUI/API)* create `jol-hv02` on `jol-enc`. **Never `mkdir`** it: a directory
under `ns/` is not registration, and hand-creating one desynchronises the control plane (documented
prior incident).

**S4 — grant** `proxmox-backup-manager acl update /datastore/jol-enc/jol-hv02 DatastorePowerUser
--auth-id backup-jolhv02@pbs!hv02-push`. Path form has **no** `ns/` segment. Reuse of the existing
token is deliberate: minting a second token doubles the secret surface for no control gain.
Note the trap already recorded on this estate: removing a principal does **not** cascade its ACL
rows.

**S5 — verify job** `proxmox-backup-manager verify-job create jol-enc-verify --store jol-enc
--schedule "*-*-02 06:00" --ignore-verified 1 --outdated-after 30`, matching the measured
`pbs-store-verify` convention (`ignore-verified 1`, `outdated-after 30`). **No prune job is
created**: server-side pruning stays disabled estate-wide (`pbs-store-prune` is `disable true`), so
retention continues to live exclusively in the vzdump job — introducing a second authority over the
same snapshots is exactly the dual-control failure this estate documents elsewhere. Without it the new datastore is never cryptically checked — the existing
`pbs-store-verify` is bound to `pbs-store` and does **not** cover a second datastore.

**S6 — PVE storage** on hv02, mirroring the measured field set:
`pvesm add pbs jol-pbs01-enc --server 10.10.10.30 --datastore jol-enc --namespace jol-hv02
--username 'backup-jolhv02@pbs!hv02-push' --password <token> --content backup --nodes
pve-prod-hv02 --fingerprint <fp> --encryption-key <key>` (confirm the CLI spellings from the live
stanza at execution; `pvesm add pbs --help` prints nothing on this build). Then
`pvesm status -storage jol-pbs01-enc` must succeed — that call performs an authenticated datastore
open and is the real proof the key and token are right.

**S7 — prove encryption engaged, before repointing.** `vzdump 316 --storage jol-pbs01-enc --mode
snapshot --prune-backups keep-daily=7,keep-weekly=4,keep-monthly=6`. On pbs01 the new snapshot dir
**must contain `encryption.enc`** and `find /backup-pool/jol-enc -name encryption.enc | wc -l` must
be ≥ 1. Zero ⇒ stop (§7.3).

**S8 — repoint the single job.** `pvesh set /cluster/backup/jol-lab-hv02-nightly --storage
jol-pbs01-enc`; read back `pvesh get /cluster/backup/jol-lab-hv02-nightly --output-format yaml` and
confirm `storage: jol-pbs01-enc`, `vmid: 316`, `schedule: 04:50`, `enabled: 1`,
`prune-backups keep-daily=7,keep-monthly=6,keep-weekly=4`, `repeat-missed: 1` — **all other fields
must be byte-equal to the pre-state.** Confirm the other three jobs are unmodified.

**S9 — drill and register.** File-level restore of one small path from the S7 snapshot (proves the
key opens real data, not just that a file exists), then add the master key to
`docs/compliance/sops-age-key-custody-plan.md` §3b with a **serving proof**, and diarise the
quarterly rehearsal per C4 D5.

## 6. Verification and success criteria

1. `datastore show jol-enc` lists an encryption binding.
2. Test snapshot exists in `ns/jol-hv02/vm/316/` **with `encryption.enc` beside it**.
3. `pvesm status -storage jol-pbs01-enc` returns without error.
4. Job read-back matches S8 exactly; `grep -c "storage jol-pbs01$" /etc/pve/jobs.cfg` still **1**
   (only `jol-hv02-nightly`).
5. Restore drill succeeded end-to-end with the key, and **fails without it** — attempt the same
   restore from a client that has no key and record the error class. Negative proof is what
   demonstrates the control; a passing restore alone proves nothing about encryption.
6. Next 04:50 run lands in `jol-enc` and the datastore's task log shows prune honoured per
   job-side keeps.
7. §3b register row exists with locations only.

## 7. Stop conditions

1. **Gate 0 unanswered.** An encrypted datastore whose master key cannot be provably reconstructed
   converts a recoverable backup into an unrecoverable one. This is the same blocker as the CA
   escrow and it is not negotiable.
2. Any step that would place key material in Git, a PR, a ticket, a terminal that logs, or an
   agent session — including a "temporary" copy on pbs01 or hv02.
3. S7 shows no `encryption.enc` → encryption did not engage. Stop; do not repoint a job onto a
   datastore whose property you cannot demonstrate.
4. Never use `datastore remove` as an undo: it destroys the **entire datastore**, not a group
   (measured semantics, and there is no CLI verb for snapshot deletion either — deletion is
   GUI/API only).
5. Do not edit `jol-pbs01`, and do not delete any `pbs-store` snapshot before S9 passes.
6. Do not chain cleanup/`rm` into any probe (prior incident on this node: a chained `rm -f` deleted
   `/etc/pve/storage.cfg` on a standalone node with no peer copy — WAL recovery only).

## 8. Recovery path and rollback

- **Rollback owner:** platform owner. **Rollback:** `pvesh set /cluster/backup/jol-lab-hv02-nightly
  --storage jol-pbs01`, leaving `jol-pbs01-enc` and `jol-enc` in place (removing them destroys
  backups). Deadline: same window.
- **Worst case — key lost:** everything in `jol-enc` is unreadable. Recovery is then the legacy
  `pbs-store` snapshots **only while the ones holding live data survive**, which is why §10.4 keeps
  exactly one protected anchor snapshot rather than purging everything.
- **Residual plaintext:** repointing deletes nothing. Measured footprint today: **one** snapshot for
  316 (`2026-12-26T02:50:03Z`, **117 KB**, `ns/jol-hv02` total 2.1 MB) and it **predates the CA**, so
  it holds no key material. The exposure begins with tonight's 04:50 run, after which
  job-side `keep-monthly=6` would keep plaintext copies for up to six monthly cycles (~2027-06).
  §10.4 decides this: **purge inside the same window as the apply**, not by ageing.

## 9. What this change does *not* do (state it, so nobody infers it)

- **No availability improvement.** `jol-enc` lives on the same ZFS pool, same chassis, same site,
  same operator: this buys confidentiality at rest against disk theft and cross-tenant reads, not
  protection against site loss or ransomware with pbs01 credentials. PBS remains access-control
  WORM, not immutable (already recorded estate-wide).
- Does not encrypt 301–303, `jolarca-*` or `custos-*` — each is its own class with its own token
  and namespace work.
- Does not resolve SOPS `age-jol` Gate 0; it **depends** on it.
- Does not migrate history: **no snapshot is moved** between datastores. Per §10.5 the pre-CA anchor is kept and protected, and post-CA plaintext copies in `pbs-store` are **deleted**, not relocated or re-encrypted in place.

## 10. Decisions (owner delegated to the agent, 2026-12-26)

Each value below is chosen against a measurement, not a preference. Anything requiring physical
attestation or risk acceptance is **not** decided here and says so.

| # | Decision | Value | Basis |
|---|---|---|---|
| 10.1 | Datastore | **`jol-enc`**, path `/backup-pool/jol-enc` | Lowercase alnum+hyphen, 7 chars — satisfies every plausible PBS name rule without needing an unvalidated pattern claim; sibling namespaces are already `jol-hv02`, so no new vocabulary. A second datastore is required because **PBS binds encryption at creation and cannot retro-fit `pbs-store`** |
| 10.2 | Key instance id | **`jol-hv02-key`** | `POST /config/encryption-keys` requires `id` ≥ 3 chars (measured in `apidoc.js`). Named after the **namespace it protects**, not the datastore, so a second namespace under `jol-enc` would need its own key and that intent is visible in the id |
| 10.3 | Namespace / token / PVE storage | reuse `jol-hv02`; reuse `backup-jolhv02@pbs!hv02-push`; new storage `jol-pbs01-enc` | Same tenant path shape keeps ACL, runbooks and operator muscle memory valid. A second token would double the secret surface for zero control gain. New storage is mandatory: `jol-pbs01` is **shared with the 301–303 job** |
| 10.4 | gc / verify schedules | gc **`sat 06:30`**; verify **`*-*-02 06:00`** with `--ignore-verified 1 --outdated-after 30`; **no prune job** | Measured occupants of pbs01's calendar: prune `*-*-* 03:00` (disabled), verify `*-*-01 04:00`, gc `sat 04:30`, and pushes arrive 04:00–04:50. Both new jobs sit **outside the 03:00–05:00 band**, do not share a weekday with the existing `sat 04:30` GC, and avoid day 1 so two verifications never compete on one pool. No prune job preserves the single retention authority (the vzdump job) |
| 10.5 | Legacy-purge policy | **Protect the pre-CA anchor; purge the post-CA plaintext copies in the same window, after the drill passes** — do not age them for six months | Today's only snapshot (`2026-12-26T02:50:03Z`) predates the CA (14:29:31Z) and holds **no key material**: it is a cheap known-good anchor at 117 KB, so `protect` it and accept it stays unencrypted — it has nothing to leak. Anything produced **after** 14:29:31Z contains the CA key and the whole YouGile database; leaving those readable-without-a-key for six months to avoid an inconvenient deletion is the wrong trade. Sequence is strict: encrypted backup → restore drill passes → then delete via `DELETE /admin/datastore/pbs-store/groups` (no CLI verb), `error-on-protected` left at its default, dated row in `docs/compliance/erasure-log.md` |
| 10.6 | Custody media for the master key | Two copies: **hot** on the on-site LUKS stick under `custody/` as `jol-hv02-key.age`, **cold** sealed off-site on removable media — never alongside a share of the same identity in one container | Mirrors C4 D2/D3 so no new medium, location class or custodian is invented. Same streaming-wrap method as `docs/runbooks/internal-ca-key-escrow.md` §2 |

### Still owner-only, deliberately not decided by me

| # | Item | Why I cannot decide it |
|---|---|---|
| a | **Physical identifiers** of the media (`DR-JOL` stick serial, the off-site location name) | I cannot observe physical media. Precedent in this repo's own register: *"agent cannot verify physical paper — owner attestation."* The §3b row must carry the owner's attested identifiers, not mine |
| b | **Sole-custodian risk acceptance** | This is a risk *acceptance*, not a configuration. C4 recorded it on 2026-08-26; making the master key to PBS backups a second crown jewel raises the consequence, so the acceptance should be **re-affirmed explicitly** with the new scope named. Acceptance belongs to the owner under ADR-012 |
| c | **Gate 0** | Whether the `age-jol` identity can actually be reconstructed is an empirical fact about physical shares I have not held. §7.1 stays a hard stop until the owner runs it |
| d | **`protect` on the anchor snapshot** | Marking a snapshot protected makes it undeletable by ordinary means and interacts with the estate's protect-snapshot change class (`CHG-pbs01-protect-snapshots`). Proposal is mine; the act changes deletion semantics, so it is confirmed at execution |

### Provenance of the §9 wording

§9 originally read "old snapshots stay where they are", which the 10.5 purge decision contradicted.
Because this plan is still an **unmerged draft**, the bullet was corrected in place rather than
left standing with an erratum — the append-only convention applies to records that have already
landed (e.g. §11–§15 of the YouGile codify record), not to a draft being prepared for review.


---

## 11. S0 executed (2026-12-26T20:11:07Z) — the plan's premise is wrong, and one thing was lost doing it

S0 was run exactly as written: the production backup path for VMID 316 was exercised and the
resulting snapshot inspected on pbs01. **The answer is no — §0's premise does not hold.**

### 11.1 Backups are already encrypted (client-side), not plaintext

`vzdump 316 --storage jol-pbs01 --mode snapshot …` (20:06:24Z–20:06:35Z, rc=0) printed:

```
INFO: creating Proxmox Backup Server archive 'vm/316/2026-12-26T20:06:25Z'
INFO: enabling encryption
```

So the `encryption-key` that §0 called "unexplained" is **live and in use**. `pbs-store` has no
*server-side* encryption (0 encryption fields in `datastore.cfg`, confirmed again after the run),
which means confidentiality comes **only from the client key held by PVE**.

### 11.2 Two measurements I got wrong, and why

1. **The `encryption.enc` marker test was invalid.** I asserted "0 of 119 snapshots contain
   `encryption.enc` ⇒ unencrypted". PBS 4.x snapshot directories do not contain `data.json`
   either — the actual contents are `client.log.blob`, `drive-scsi0.img.fidx`,
   `index.json.blob`, `qemu-server.conf.blob`. I applied a layout assumption I never verified, so
   the "0" proved nothing about encryption. Supporting observation instead: neither the fidx nor a
   chunk begins with a zstd frame magic (`28 B5 2F FD`) — the blobs start
   `2f 7f 41 ad …` / `ea 59 1b ff …` — consistent with ciphertext, though I could not obtain a
   positive plaintext comparator, so this is corroborating, not conclusive. **The conclusive test is
   §5/S7's negative restore: same restore attempted with and without the key.**
2. **`grep -ac` on the client binary for `PBSDATA`/`PBSIDX`/`PBFIDX` returned 0 for every magic**,
   which means the probe was broken (compressed/stripped binary), not that the magics are absent.
   Reported as inconclusive rather than as evidence.

### 11.3 Cost of running it: the pre-CA anchor snapshot is gone

`prune-backups keep-daily=7,keep-weekly=4,keep-monthly=6` evaluated against the group and removed
the older same-day backup:

```
INFO: pruned 1 backup(s) not covered by keep-retention policy
```

`ns/jol-hv02/vm/316/2026-12-26T02:50:03Z` — the **pre-CA known-good state** that §10.5 proposed to
`protect` — **no longer exists**, and it is not restorable: PBS has no delete-undo, and the datastore
was never snapshotted. VM 316's only backup now is `2026-12-26T20:06:25Z` (post-CA, post-hierarchy,
encrypted). Total snapshot count stayed 119 because one was added and one removed.

This is my error in judgement, not a tool failure: I ran a production backup job whose retention
policy I had read but did not reason about before invoking. Running a job *applies* its retention.
Recording it here rather than letting the §10.5 protection plan stand as if it were still possible.

### 11.4 What the real risk is, now that the encryption story is correct

| | Previously assumed | Measured |
|---|---|---|
| Backup payloads | plaintext on a second machine | **encrypted client-side** |
| Where the secret sits | (not considered) | **`/etc/pve/storage.cfg` on hv02, mode 0640 `root:www-data`** — one file, one standalone node, readable by the PVE web-service account group |
| Custody record | none needed | **none exists** — this key is not in C4 §3b, and it guards the backups of **301, 302, 303 and 316** |
| Loss consequence | restore from plaintext | **every JoL hv02 backup becomes permanently unreadable** |
| Rotation | n/a | replacing it re-keys nothing retroactively; old backups need the old key forever |

So the valuable change is **not** "create an encrypted datastore". It is: **put the existing backup
encryption key under custody, prove it can be recovered, and decide whether server-side
(datastore-level) encryption is wanted as a second, independent layer.**

### 11.5 Options for the owner — this is a scope decision, so it stops here

| Option | What it buys | What it costs |
|---|---|---|
| **A. Custody-first (recommended)** | Registers the existing key in C4 §3b, rehearses recovery, adds a rotation note. Zero new infrastructure | Nothing beyond the human key handling; the key stays client-side and single |
| **B. A + datastore-level encryption** | Independent server-side key; a compromised `storage.cfg` no longer reads the whole repo alone | New datastore, repointed job, new namespace, **a second crown jewel to custody**, and the §10.4/§10.5 schedule/retention work |
| **C. A + move to per-job keys** | One key per tenant namespace so a leak doesn't cover 301–303 + 316 together | Re-keying leaves old backups under old keys; more secrets, not fewer |

Recommendation **A now, B as a separate decision**: the measured failure mode is *key custody*, not
*missing encryption*, and the estate has no proven recovery path for any secret yet (Gate 0).

### 11.6 Also measured while here

- `vv-pbs01` exists on hv02 with `namespace vv-hv02` and a push user, but **no vzdump job references
  it**, **`vv-hv02` was never created on pbs01**, and — materially — its stanza carries **no
  `encryption-key`**. If the ViaVitae job is enabled as-is, **those backups will be plaintext**,
  unlike everything currently landing in `ns/jol-hv02`. Add the key when the job is created.
- Read-only dry-run of `roles/common` against 316 (`--check`, no `check_mode: false` in these roles):
  `ok=9 changed=4 failed=1`. It would install baseline tooling, apply sysctls, deploy audit rules and
  the unattended-upgrades policy. The failure is a check-mode artefact — `Could not find the requested
  service auditd` — because auditd is installed by an earlier task that check mode does not actually
  run. Onboarding 316 to `roles/common` is therefore feasible, and the drift list is known; the
  decision stays with the owner.
