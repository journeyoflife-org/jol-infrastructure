# CHG-hv02-pbs-backup-encryption-keys — two backup paths have no key at all, and one already landed plaintext

**Status: DRAFT — nothing executed.** **Date:** 2026-12-26
**Change class:** backup / secrets · **Risk:** MEDIUM, with one step that can **stop backups**
**Depends on:** C4 Gate 0 · **Corrects an overclaim in** `changes/CHG-pbs01-backup-key-custody.md` (see §E)

## 0. Measured state (read-only, 2026-12-26)

**Storage inventory on pve-prod-hv02** — `/etc/pve/priv/storage/` is where PVE actually keeps a
configured key, as a 256-byte `0600 root:www-data` `<storage>.enc`:

| Storage | `priv/*.enc` | inline `encryption-key` in `storage.cfg` | Job | Plaintext risk today |
|---|---|---|---|---|
| `jol-pbs01` | **yes** (Dec 21 01:08) | yes, 95-char value (§E anomaly) | `jol-hv02-nightly` 301–303 04:00 · `jol-lab-hv02-nightly` 316 04:50 | key **configured**; effectiveness unproven |
| `jolarca-pbs01` | **yes** (Dec 21 00:45) | yes | `jolarca-hv02-nightly` 312–314 04:10 | same |
| **`custos-pbs01`** | **absent** | **absent** | `custos-hv02-nightly` 307–311 04:30, `enabled 1` | 🔴 **already landed** |
| **`vv-pbs01`** | **absent** | **absent** | **no job** (`grep -c vv /etc/pve/jobs.cfg` = 0) | prospective only |

**Confirmed exposure, not inferred.** `ns/custos-hv02` contains **five snapshots from tonight's run**
(04:30 EET = 02:30 UTC), i.e. the job works and pushes with **no key whatsoever**:

```
ns/custos-hv02/vm/307/2026-12-26T02:30:02Z   … /vm/311/2026-12-26T02:30:08Z
groups: 5    owner of each: backup-custoshv02@pbs!hv02-push
```

Under `keep-daily=7,keep-weekly=4,keep-monthly=6`, the current monthly copy of each survives to
roughly **2027-06** unless it is deliberately removed.

**vv path is empty, and provably so**: `/backup-pool/pbs-store/ns/vv-hv02` → **DIR ABSENT** (no
namespace on the server, consistent with `7 ns=vv-hv02` access-log hits returning 404). Nothing to
remediate retroactively — this is the cheap case, and the fix should land **before** the first job.

**Datastore-level encryption is off everywhere**: `datastore show pbs-store` exposes no encryption
field and `/etc/proxmox-backup/datastore.cfg` has 0 `encrypt` lines. All confidentiality therefore
depends on a **client-supplied key per storage**, which is exactly what two storages lack.

**Alerting cannot cover a failure here**: pbs01's mail path is dead (empty `relayhost`, unresolvable
recipient, ~19 h queue depth recorded previously), so if setting a key breaks pushes, **nothing will
tell us**. Verification in this plan is active, not alert-driven.

## 1. Executor and approver

Owner executes (key creation and any deletion). The agent prepares, measures and verifies public
anchors only. Approver: platform owner (ADR-012).

## 2. Target environment and device list

- **hv02**: set an encryption key on `custos-pbs01` and `vv-pbs01`; nothing else in `storage.cfg`.
- **pbs01**: create namespace `vv-hv02` (GUI/API — no CLI verb exists); verify snapshot arrival.
- **Guests**: read-only verification backups of 307 (representative) and, after namespace creation,
  none for vv until its job exists.
- **This repo**: this record, the §E correction, a C4 §3b custody row per key.

## 3. Maintenance window

30 minutes for S1–S3, plus the next 04:30/04:50 nights as observation. Not in 03:00–05:00.

## 4. Pre-flight

1. `[ "$(hostname)" = pbs01 ] || exit 1` — record the before-counts:
   `find /backup-pool/pbs-store/ns -type d -name "20*" | wc -l` (expect **119**) and
   `ls /backup-pool/pbs-store/ns`.
2. hv02: `sha256sum /etc/pve/storage.cfg` and `ls -l /etc/pve/priv/storage/` → record both; this is
   the rollback reference.
3. **Read the job's retention before touching anything**: `custos-hv02-nightly` carries
   `prune-backups keep-daily=7,keep-monthly=6,keep-weekly=4`. **Never invoke the job to test** — that
   clause executes immediately and already destroyed `ns/jol-hv02/vm/316/2026-12-26T02:50:03Z` on
   2026-12-26. Test with an explicit `vzdump <vmid>` **without** `--prune-backups`.
4. Gate 0 evidence present, else stop (§7.1).

## 5. Apply steps

**S1 — Establish the truth about the existing keys before changing anything.** This is the first step
because this record's own reasoning changed twice under measurement (§E), and because the answer
decides whether S2 is urgent hardening or a fix to a broken assumption.

- **Positive:** on a scratch guest, register a temporary PVE storage pointing at `pbs-store/ns/jol-hv02`
  using **only** the key extracted from `/etc/pve/priv/storage/jol-pbs01.enc`, then restore one known
  file from `vm/316/2026-12-26T20:06:25Z` and byte-compare.
- **Negative:** repeat from a client with **no** key. It must fail.
- Outcomes and their meaning:
  | Positive | Negative | Meaning |
  |---|---|---|
  | passes | fails | keyed paths really are encrypted → custos/vv are the plaintext outliers, S2 proceeds |
  | passes | **passes** | the key is **not** protecting anything → §E is right, and the whole estate's backups are plaintext; escalate as a new finding rather than continuing |
  | fails | — | custody or key material is broken → **stop**, this becomes an incident |

- **Do not** infer from artefact bytes. Two inference routes were tried and falsified: the
  `encryption.enc` marker (PBS 4.2 writes no such file, and no `data.json` either) and magic-byte
  comparison — `index.json.blob` and `drive-scsi0.img.fidx` begin **identically on keyed and keyless
  pushes** (`31 b9 58 42 …` / `2f 7f 41 ed …`), because PBS encrypts at **chunk** level. Only behaviour
  proves it.

**S2 — `custos-pbs01`: create a key the supported way.**

```bash
# hv02 — PVE generates the key and stores it in /etc/pve/priv/storage/custos-pbs01.enc (0600)
pvesm set custos-pbs01 --encryption-key autogen
ls -l /etc/pve/priv/storage/custos-pbs01.enc      # expect 0600 root:www-data, ~256 bytes
pvesm status -storage custos-pbs01                # must still report active
```

`autogen` is the documented value ("Use 'autogen' to generate one automatically without
passphrase") and keeps the secret **out of `storage.cfg`** — which is how the existing jol stanzas got
their anomalous inline value in the first place.

**S2b — Prove the next push lands and is readable.** `vzdump 307 --storage custos-pbs01 --mode
snapshot` (no prune flag). Then on pbs01 confirm a new dated dir under `ns/custos-hv02/vm/307/`, and
immediately run the S1 restore pair against **that** backup. If the push **fails** with an
encryption/repository mismatch — a real possibility, since `pbs-store` was created without a
server-side key — **roll back at once (§8)**: backups that run in plaintext beat backups that stop,
and with mail delivery dead a silent failure would be discovered only at restore time.

**S3 — `vv-pbs01`: namespace first, then key.**

1. Create `vv-hv02` on `pbs-store` via the **GUI or `POST /admin/datastore/pbs-store/namespace`**
   (no CLI verb; never `mkdir`, which desynchronises control-plane state).
2. Verify with a functional probe, not a directory listing — the 404-vs-401 distinction is what proved
   absence before.
3. Then S2's `pvesm set vv-pbs01 --encryption-key autogen`.
4. The `vv-hv02-nightly` job and its FRESH_GROUPS entry remain a **separate change class** and must not
   be created inside this one.

**S4 — Custody every key this change touches.** Each new `*.enc` becomes a second crown jewel with the
same properties measured for `jol-pbs01`: raw, readable-equals-usable, single node, retained in
`config.db`/`-wal` history. Wrap per `docs/runbooks/internal-ca-key-escrow.md` §2 (streaming,
`set -o pipefail`, age recipient read from `.sops.yaml`), verify by sha256 anchor, and append one C4 §3b
row per key with locations only.

**S5 — Decide the existing plaintext custody.** Five custos snapshots exist with no key. After S2b
passes, the owner chooses: let them age (to ~2027-06) or delete via
`DELETE /admin/datastore/pbs-store/groups` (API/GUI only; `error-on-protected` default) with a dated row
in `docs/compliance/erasure-log.md`. Deletion is **excluded from this change** and is separately
approved; the groups' owner principal is recorded in §0 in case ownership must be changed first.

## 6. Verification

1. `pvesm status` active for both storages; `priv/*.enc` exists `0600` for `custos-pbs01`, `vv-pbs01`.
2. New snapshots present for 307 and, once a vv job exists, for its guests — with names, not mtimes.
3. S1 restore pair passes for the **new** keys.
4. Next scheduled `custos-hv02-nightly` run succeeds (check by snapshot dir name after 04:30 EET).
5. `git grep` for any key value → zero hits; no `.enc`/`.pw` contents in any log or transcript.
6. §3b rows exist, one per key, each with a serving proof.

## 7. Stop conditions

1. **Gate 0 unanswered** → do not create keys. A key nobody can recover is a future total backup loss.
2. **S1 negative test passing** → encryption is decorative; stop and re-scope (this is a finding, not a
   pass).
3. Any push failure after S2 → roll back immediately; do not "wait for tonight".
4. Never run a job with `prune-backups` as a test (see §4.3 — the incident is already on record).
5. Never hand-edit `encryption-key` into `storage.cfg`; use `pvesm set --encryption-key autogen` so it
   lands in `priv/`.
6. No deletion of existing snapshots inside this change.

## 8. Recovery and rollback

- **Rollback of a key:** `pvesm set custos-pbs01 --encryption-key ''` (or restore `storage.cfg` from the
  §4.2 reference) — but note **snapshots already written under a key require that key forever**; rolling
  back the option does not make old backups readable without it. Keep the wrapped custody copy
  whatever you do.
- If `storage.cfg` is damaged: hv02 is **standalone** — no peer copy, no
  `/var/lib/pve-cluster/backup/`; the only recovery source is the pmxcfs SQLite WAL. Take the §4.2
  off-node copy before starting, and never chain a cleanup clause into the command (§7.6, prior incident).
- Worst case for the estate: a lost `*.enc` → that tenant's backups are permanently unreadable, with no
  second copy (no sync job exists).

## 9. What this change does **not** do

- It does not add **server-side** datastore encryption (impossible on `pbs-store`: bound at creation);
  it configures client-side keys, which is what the working paths already rely on.
- It does not create `vv-hv02-nightly`, touch FRESH_GROUPS, or enroll any guest.
- It does not rotate `jol-pbs01` / `jolarca-pbs01` keys. **Deliberately:** if those backups really are
  encrypted under the current values, rotation makes them unreadable. Rotate only after S1 passes and
  the old keys are in custody.
- It does not fix alerting, off-site replication, or immutability — all separately recorded.

## E. Dated correction to `changes/CHG-pbs01-backup-key-custody.md` §11 (merged, `a7a2f3b`)

That record states backups "are already ciphertext" and lists it as measured. **Downgraded: configured,
not proven.** What changed since:

1. §11.2's residual argument — "no artefact begins with a zstd frame magic" — is **invalid**. Compared
   in the same datastore, `index.json.blob` (`31 b9 58 42 …`) and `drive-scsi0.img.fidx`
   (`2f 7f 41 ed …`) start **identically** on a keyed push (`ns/jol-hv02`) and a keyless one
   (`ns/custos-hv02`). Those are PBS's normal container magics; PBS encrypts at chunk level, so header
   inspection cannot decide either way.
2. `vzdump`'s `INFO: enabling encryption` proves PVE **passed a key**, not that the repository honours
   it. Per-guest logs confirm the option's presence (316 logs it, 311 does not) and nothing more.
3. A new anomaly: the inline `encryption-key` values in `storage.cfg` for `jol-pbs01` and
   `jolarca-pbs01` are each **95 chars, 32 segments, all `[0-9A-Fa-f]{2}`** — structurally a SHA-256
   **fingerprint**, not a PBS key — while PVE's real key material sits separately in
   `/etc/pve/priv/storage/<id>.enc` (256 B, `0600`). They are not equal to the neighbouring
   `fingerprint` values. The likeliest explanation is the 2026-12-25 `storage.cfg` WAL recovery
   re-inserting a digest into the wrong field; it is **not** confirmed, and no cleanup is authorised
   here — S1 must establish which value is effective before anything is removed.

So §11's conclusion stands only as "encryption is configured on two of four paths", and the operative
question moves to S1's restore pair. The custody plan itself is unaffected: whatever the answer, the
`priv/*.enc` material is uncustodied and guards the only copies of those tenants' backups.

---

## R. S1 results (2026-12-26) — the plan's two open questions are answered

1. **`custos-pbs01` is confirmed plaintext at artefact level**, not merely "no key configured": server
   `snapshot files` reports `crypt-mode = none` for all three artefacts of
   `vm/307/2026-12-26T02:30:02Z`, while the jol backup reports `encrypt`. S2 is therefore a live
   exposure fix, not a hardening nicety. The five snapshots (307–311, 02:30Z) hold guest data with no
   key at rest.
2. **The jol path really is encrypted and key-bound**, proven by the missing-key and wrong-key failures
   plus a triple-agreeing fingerprint — full evidence in
   `changes/CHG-pbs01-backup-key-custody.md` §13. Consequence for §S5/§7: rotating or deleting the
   `priv/*.enc` material without a custody copy makes those backups **permanently unreadable**, which is
   now demonstrated rather than assumed.
3. **Correction to §0's "inline key anomaly" framing.** `pbs_get_encryption_key()` in
   `/usr/share/perl5/PVE/Storage/PBSPlugin.pm` reads `/etc/pve/priv/storage/<id>.enc` verbatim
   (`file_get_contents`, no unwrapping), so the **`.enc` file is the effective key**; the 95-char
   colon-hex value inline in `storage.cfg` is a different, shorter string whose shape matches a
   **key fingerprint** (`73:2e:82:38:…` is exactly that form), not a key. It is inert metadata — but it
   is still wrong to have a digest where a key field is expected, so §10's cleanup item stands.
4. **Correction to §S3's premise about namespaces.** `proxmox-backup-client` *does* expose
   `namespace create|delete|list|move` — the "no namespace verb anywhere" finding applies only to
   `proxmox-backup-manager`. With the tenant push token the call returned `authentication failed`
   (insufficient privilege, not missing capability), so scripted namespace creation is likely available
   to a suitably privileged principal. That should be re-tested before anyone assumes the GUI is the
   only route — it is the exact blocker that stalled the ViaVitae namespace.
5. **Verification method to reuse:** `proxmox-backup-client snapshot files <snapshot>` without any key
   is the cheapest authoritative encryption check available on this build. Prefer it over directory
   markers or magic bytes, both of which failed here.
