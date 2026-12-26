# CHG-pbs01-backup-key-custody — the key that gates every JoL hv02 backup is uncustodied

**Status: DRAFT for review — nothing executed.** **Date:** 2026-12-26
**Change class:** secrets / key custody (with a backup-integrity dependency)
**Risk:** MEDIUM to execute, **HIGH to leave undone** · **Depends on:** C4 Gate 0
**Supersedes:** the `CHG-pbs01-encrypted-datastore-jol-hv02` design. Its §11 proved backups are
**already** encrypted client-side, so the new-datastore objective was wrong; the owner selected
**Option A (custody-first)** on 2026-12-26. §D records what was dropped and the facts retained.

## 0. Measured state (read-only, 2026-12-26)

**What the secret is**

| Attribute | Measured | Why it matters |
|---|---|---|
| Location of record | `/etc/pve/storage.cfg`, stanza `pbs: jol-pbs01`, field **`encryption-key`** (hyphen) | grep for `encryption_key` returns nothing and yields a false "absent" |
| Format | **95 chars, colon-delimited, does NOT start `1:1:`** | not the passphrase-wrapped form ⇒ a **raw key**: readable = usable, no second factor |
| File mode | `-rw-r----- root:www-data` | the **PVE web-service account can read a directly usable backup key** — any pveproxy/RWE exploit becomes a full backup-key compromise |
| PVE's own copy | `/etc/pve/priv/storage/jol-pbs01.enc`, `0600`, 256 B | correctly contained; this is the intended home |
| Integrity anchor | key sha256 prefix **`58ae7c3801e94b00`** | safe to store in Git: high-entropy input, so it is an integrity check, not a guess vector |
| Undocumented copies | **`/root/hv02-storage.cfg.bak-`** and **`/root/hv02-storage.cfg.bak-recon-20261225T223219Z`**, both 0640 root:www-data, mtime **2026-12-23T02:00:31Z** | leftovers from the storage.cfg recovery incident; both contain the key; the first filename is **truncated** (`bak-`), the signature of a clobbered shell variable |
| Historical copies | `/var/lib/pve-cluster/config.db` + a **4.1 MB `-wal`** | pmxcfs retains every previous version of storage.cfg ⇒ **old keys cannot be scrubbed** and rotation does not remove exposure |
| Node topology | standalone (no `cluster.cfg`, no `/var/lib/pve-cluster/backup/`) | one host, one copy of authority; no peer redundancy for the file that holds the key |
| What it guards | backups of **VMID 301, 302, 303, 316** — 119 snapshots, 17.3 G / 2.09 T | total loss of the key = **every one of those backups permanently unreadable** |

**Sibling storages, measured in the same pass**

| Storage | `encryption-key` | Consequence |
|---|---|---|
| `jol-pbs01` | **present** | backups are ciphertext (subject to this plan) |
| `jolarca-pbs01` | **present** (own key, `/etc/pve/priv/storage/jolarca-pbs01.enc`) | identical custody gap; **out of scope here**, same procedure applies |
| `custos-pbs01` | **absent** | pushes here would be **plaintext** |
| `vv-pbs01` | **absent** | no job yet and no `vv-hv02` namespace; if ViaVitae is enabled as-is, **its backups land plaintext** |

## 1. Executor and approver

**Executor: the owner** — the procedure reads and copies key material. The agent may prepare
commands, verify public anchors, and record evidence, and must not be in the data path: shell
history, `ps` argv, task logs and any agent transcript are all leak channels this estate has already
been bitten by. **Approver:** platform owner (ADR-012). Custodian: currently the same person (C4 §2).

## 2. Target environment and device list

- **pbs01** — read-only: negative/positive restore probes against existing backups. No datastore,
  namespace, ACL or job is created or modified.
- **pve-prod-hv02** — read-only. No `storage.cfg` edit. No rotation.
- **Custody media** — two copies per C4 D2 (on-site LUKS stick) and D3 (sealed off-site).
- **This repository** — the §3b register row and this record.

## 3. Maintenance window

45–60 minutes, outside 03:00–05:00 (prune/verify/push band). The restore drill runs on a scratch
guest or a temporary PVE storage alias, **never** against `jol-lab-hv02-nightly`, and must not invoke
that job: **running a backup job executes its `prune-backups` clause**, which already destroyed one
snapshot of VM 316 on 2026-12-26 (§D.3).

## 4. Pre-flight checks (all read-only, with pass criteria)

1. `[ "$(hostname)" = pbs01 ] || exit 1` — then `find /backup-pool/pbs-store/ns -type d -name "20*" | wc -l`
   → record **119** as the before-count; it must not change during this change.
2. hv02: `stat -c '%A %U:%G %n' /etc/pve/storage.cfg /etc/pve/priv/storage/jol-pbs01.enc`
   → expect `0640 root:www-data` and `0600 root:www-data`.
3. hv02, key identity **without printing it**:
   `awk '/^pbs: jol-pbs01$/{f=1} f&&/encryption-key/{print $2; exit}' /etc/pve/storage.cfg | sha256sum`
   → must begin **`58ae7c3801e94b00`**. A mismatch means the key changed since this record was
   written: **stop**, because §0's inventory is then stale.
4. Gate 0 evidence exists (owner reconstructed the custody identity from 2 shares and decrypted a
   fixture). If not, stop — §7.1.
5. A current, **protected** backup of VM 316 exists to restore-test against: today that is
   `ns/jol-hv02/vm/316/2026-12-26T20:06:25Z`.

## 5. Apply steps

**S1 — Inventory snapshot (public data only).** Record: storage.cfg sha256, the key's sha256 prefix,
byte length, all five copy paths with modes, and `config.db-wal` size. This is the baseline the
quarterly rehearsal compares against.

**S2 — Wrap the key to custody** (streaming; plaintext never lands on any disk, in any `argv`, or in
a file on hv02). Run from the **workstation** in the owner's terminal:

```bash
set -o pipefail
R=$(grep -m1 -oE 'age1[a-z0-9]+' .sops.yaml)
OUT=/mnt/<custody-media>/custody/jol-pbs01-backupkey-$(date -u +%Y%m%dT%H%M%SZ).age
ssh -T root@pve-prod-hv02 "awk '/^pbs: jol-pbs01\$/{f=1} f&&/encryption-key/{print \$2; exit}' /etc/pve/storage.cfg" \
  | age -r "$R" -o "$OUT"
echo "wrapped rc=$? size=$(stat -c %s "$OUT")"      # expect a small non-zero blob
```

`pipefail` is load-bearing: without it a failed ssh still writes a valid-looking empty-ish blob.

**S3 — Verify the wrapped copy, without decrypting to disk.**

```bash
age -d -i <age-identity> "$OUT" | sha256sum | cut -c1-16     # must equal 58ae7c3801e94b00
```

**S4 — Prove it is actually confidential and actually recoverable** (the two halves; one without the
other is worthless):

- **Positive:** register a temporary PVE storage (or restore client) using **only** the unwrapped
  custody copy, and restore one known file from `vm/316/2026-12-26T20:06:25Z` to a scratch target.
  Content must match the original byte-for-byte.
- **Negative:** repeat from a client with **no** key. It must fail with an encryption/key error. If it
  succeeds, backups were never encrypted and this whole record needs re-deriving — that outcome is a
  finding, not a pass.
- This also settles the question §11 left open by inference: the marker test (`encryption.enc`) was
  invalid on PBS 4.2, so **the restore pair is the authoritative proof**, not magic bytes.

**S5 — Register in the C4 §3b custody log**, locations only: blob filename, media class, custodian
role, key sha256 prefix, the pass/fail of S4, and the rehearsal date. No key, no passphrase, no media
serial that doubles as a secret.

**S6 — Record the rotation truth** (this is where most key-custody plans go wrong, so it belongs in
the register, not a footnote):

1. Replacing `encryption-key` does **not** re-encrypt existing snapshots. Old backups need the **old**
   key forever, so rotation **adds** a secret to custody rather than replacing one.
2. Because pmxcfs retains every previous `storage.cfg` in `config.db`/`-wal`, the old key remains
   readable on hv02 after rotation. **Rotation is not a revocation mechanism on this node.**
3. Therefore: if the key is ever suspected compromised, the response is **Option B** — a new datastore
   with a fresh key and a fresh namespace — not a key edit. Keep §D.4 as the starting point.
4. The `/etc/pve/priv/storage/*.enc` files are 0600; **`storage.cfg` is 0640 `www-data`**, which is the
   weaker of the two. Reducing that exposure is a PVE behaviour, not a local edit, and is recorded as
   an open item rather than attempted here.

**S7 — Diarise the quarterly rehearsal** (C4 D5): re-run S3 and the S4 pair, compare against S1.
Record the row. An untested escrow is a rumour.

### Deliberately NOT bundled here

The two stale `/root/hv02-storage.cfg.bak*` files contain the key and are undocumented. **Deleting them
is a separate, explicitly approved operation** — enumerate both paths, confirm nothing else references
them, and act only after S5 lands. This estate has a recorded incident where a cleanup clause chained
into a production command deleted `/etc/pve/storage.cfg` itself; cleanup never rides along.

## 6. Verification and success criteria

1. S3 sha256 prefix equals `58ae7c3801e94b00`.
2. S4 positive restore byte-matches **and** S4 negative attempt fails with an encryption error.
3. §3b row exists with locations only; `git grep` for the key's first 16 chars → **zero** hits.
4. Snapshot count unchanged (**119**) and `datastore show pbs-store` unchanged — proving this change
   touched no backup data.
5. Rehearsal date recorded; next one scheduled within 90 days.
6. hv02 `storage.cfg` sha256 unchanged from S1 (nothing was edited).

## 7. Stop conditions

1. **Gate 0 unanswered.** Wrapping a crown jewel into a vault nobody can provably open is worse than
   the known gap.
2. Any step where the key appears in `ps` output, a shell history file, an agent session, a ticket,
   or a repo path. Note `grep -f <(...)` and `awk | sha256sum` are used precisely to keep it out of
   `argv`.
3. Key sha256 prefix mismatch at pre-flight → the inventory is stale; re-measure before acting.
4. S4 negative attempt **succeeding** → confidentiality assumption is false; stop and re-derive.
5. Never invoke `jol-lab-hv02-nightly` (or any job with `prune-backups`) as a test vehicle.
6. No rotation, no `storage.cfg` edit, and no deletion of the `/root` copies inside this change.

## 8. Recovery path and rollback

- **Key lost but custody intact:** restore the blob to `/etc/pve/priv/storage/jol-pbs01.enc` via the
  PVE storage definition (or re-add the storage with the key), then re-run S4 positive. Backups never
  become unreadable.
- **Key lost with no custody:** every backup of 301, 302, 303 and 316 is permanently unreadable. The
  only remaining recovery is whatever lives on the guests themselves — i.e. no recovery. That is the
  risk this change retires.
- **Rollback of this change:** delete the custody copies (`shred -u`) and retract the §3b row with a
  dated note. Nothing in the estate is modified, so there is nothing else to unwind.

## 9. Owner-only inputs

1. `TODO(owner)`: media identifiers for the hot and cold copies (agent cannot attest physical items).
2. `TODO(owner)`: whether `jolarca-pbs01`'s key is wrapped in the same session (recommended: yes, same
   ceremony, separate blobs, separate register rows).
3. `TODO(owner)`: disposition of the two `/root/hv02-storage.cfg.bak*` files.
4. `TODO(owner)`: risk acceptance for rotation-after-compromise = Option B (new datastore), since
   rotation cannot revoke on this node.

## D. Dropped scope, and the facts worth keeping

**D.1 Dropped.** Creating `jol-enc`, its key instance, a `jol-hv02` namespace on it, an ACL grant, a
verify job, a new PVE storage `jol-pbs01-enc`, and repointing `jol-lab-hv02-nightly`. Reason: measured
on 2026-12-26 that `vzdump` through the existing path logs `INFO: enabling encryption` — the backups
are already ciphertext, so that work buys **no confidentiality** over today's state; at most it adds
an independent second key (Option B), which is a different decision.

**D.2 Retained, still true and useful.** PBS binds datastore-level encryption **at creation** and
cannot retro-fit `pbs-store`; a new datastore needs its own `--gc-schedule` and its own **verify**
job, because `pbs-store-verify` covers only `pbs-store`; server-side `pbs-store-prune` is `disable
true`, so retention lives solely in each vzdump job's `prune-backups`; `jol-pbs01` is **shared** by
`jol-hv02-nightly` (301–303) and `jol-lab-hv02-nightly` (316), so any future retarget must create a
new storage object rather than edit it; datastore names/ids and the `POST /config/encryption-keys`
route were confirmed from the box's own `apidoc.js`; and namespace creation/deletion remains
GUI/API-only on this build.

**D.3 Recorded so it is not silently dropped.** Running the job during S0 caused
`prune-backups keep-daily=7,keep-weekly=4,keep-monthly=6` to delete
`ns/jol-hv02/vm/316/2026-12-26T02:50:03Z` — the pre-CA anchor. Restoring an equivalent anchor is now
part of protecting this path (§4.5 names the current one), and §3 forbids using a real job as a test
vehicle.

**D.4 If Option B is ever chosen,** the retained design starts at: new encrypted datastore →
`POST /config/encryption-keys` → namespace via API → `acl update /datastore/<store>/jol-hv02` →
verify job → new PVE storage → repoint one job → prove with a restore pair. Also note that a
compromised raw key on a standalone node cannot be revoked in place (§S6.2), which is the strongest
argument for B beyond mere defence-in-depth.


---

## 12. Dated correction 2026-12-26 — §11's "already ciphertext" is **configured, not proven**

Superseded detail, added the same day this record merged, after measuring two PBS paths that have **no**
key at all. Full reasoning in `changes/CHG-hv02-pbs-backup-encryption-keys.md` §E and §S1. Summary:

1. §11.2's fallback argument — that artefacts lack a zstd frame magic, therefore look encrypted — is
   **invalid**. `index.json.blob` (`31 b9 58 42 …`) and `drive-scsi0.img.fidx` (`2f 7f 41 ed …`) begin
   **identically** on a keyed push (`ns/jol-hv02`) and a keyless one (`ns/custos-hv02`): those are PBS's
   ordinary container magics, and PBS encrypts at **chunk** level. Header inspection cannot decide.
2. `vzdump`'s `INFO: enabling encryption` proves PVE **passed** a key, not that the repository honours it.
   Confirmed per guest: `qemu-316.log` has the line, `qemu-311.log` does not — that is an option, not an outcome.
3. New anomaly: the inline `encryption-key` values for `jol-pbs01` and `jolarca-pbs01` are each **95 chars
   in 32 two-hex-digit groups** — the shape of a SHA-256 fingerprint, not a PBS key — and differ from the
   adjacent `fingerprint` values, while PVE's real material sits in `/etc/pve/priv/storage/<id>.enc`
   (256 B, `0600`). Likely a mis-paste during the 2026-12-25 `storage.cfg` WAL recovery; **unconfirmed**.
4. Therefore §0's "raw key, readable equals usable" reading and §11's ciphertext claim both drop to
   **configured, effectiveness unproven**. The authoritative test is a **restore pair** — restore with the
   key, and show the same restore fails without it — which is why it is step S1 of the new record and not
   a verification afterthought.
5. **No key was created, rotated, or removed by this correction, and the inline values are deliberately
   left in place**: if the existing snapshots really are encrypted under them, deleting or rotating one
   makes those backups unreadable. §S6's rotation warning applies with force.

§1–§11 are otherwise preserved verbatim, including the record of the anchor snapshot lost to the job's own
retention clause.

---

## 13. S1 executed 2026-12-26 (20:40–20:47Z) — encryption is **proven**, and §12's downgrade is resolved

Run on pve-prod-hv02 against `vm/316/2026-12-26T20:06:25Z`, read-only, with `proxmox-backup-client`
supplied the key by path (`--keyfile`) so no secret ever entered `argv`, output, or this transcript.
Five independent results, mutually corroborating:

| # | Test | Result |
|---|---|---|
| 1 | `catalog dump` **with** the key | manifest decrypted; failed only on `manifest does not contain file 'catalog.pcat1.didx'` — a missing catalog, **not** a key problem |
| 2 | `catalog dump` / `restore` **without** any key | 🔴 `Error: missing key - manifest was created with key 73:2e:82:38:a3:63:51:87` (rc=255) |
| 3 | same with the **wrong** key (`jolarca-pbs01.enc`) | `Error: wrong key - … manifest's key 73:2e:82:38… does not match provided key d7:df:87:af:43:1f:99:79` (rc=255) |
| 4 | with the correct key, client reports | `Using encryption key from '/etc/pve/priv/storage/jol-pbs01.enc'` / `Fingerprint: 73:2e:82:38:a3:63:51:87` |
| 5 | server-side `snapshot files` (read **without** a key) | `drive-scsi0.img.fidx = encrypt`, `qemu-server.conf.blob = encrypt`, `index.json.blob = sign-only` |

The fingerprint `73:2e:82:38…` is **the same value** PVE reports in the `encrypted` column of
`/nodes/{node}/storage/{storage}/content`, the same value the manifest declares, and the same value the
client derives from `priv/*.enc`. Three sources agree, so §11's "already ciphertext" was **right** and
§12's downgrade to "configured, not proven" is now **lifted** — but §11 reached it by invalid evidence,
which is why §12 was correct to file it.

### 13.1 The authoritative marker I had been looking for

`proxmox-backup-client snapshot files <snapshot>` prints a **`crypt-mode` column per artefact**
(`encrypt` / `sign-only` / `none`), served by the backup server and readable **without holding any key**.
This replaces both invalid markers: the `encryption.enc` file test (§11.2) and the magic-byte comparison
(§12.1) — the latter failed because PBS records the cipher mode *outside* the payload, so headers look
identical either way. Same datastore, same server, same moment:

| Backup | `drive-scsi0.img.fidx` | `index.json.blob` | `qemu-server.conf.blob` |
|---|---|---|---|
| `ns/jol-hv02/vm/316/2026-12-26T20:06:25Z` | **encrypt** | sign-only | **encrypt** |
| `ns/custos-hv02/vm/307/2026-12-26T02:30:02Z` | **none** | none | **none** |

So `CHG-hv02-pbs-backup-encryption-keys.md` §0's plaintext exposure is **confirmed at artefact level**,
not inferred from an absent `.enc` file.

### 13.2 The byte-match half: done, with a correction to what the reference should be

`restore <snapshot> qemu-server.conf.blob <target-file>` with the key produced a readable 797-byte PVE
config. It is **not** byte-identical to `/etc/pve/qemu-server/316.conf`, and that is correct behaviour,
not a failure — the diff is structural:

```
< #qmdump#map:scsi0:drive-scsi0:vmdata:raw:      (present only in the backup's dump form)
> [special:cloudinit]                             (present only in the live config)
> added: nameserver
```

The stored artefact is the **qmdump form taken at backup time**; the live file is the managed config.
A strict byte-equality reference must therefore be captured from **inside the guest filesystem**, which
requires mapping the drive image (`proxmox-backup-client map` → NBD) or restoring the whole 50 GB
archive. I did not load the `nbd` module on a production hypervisor for a verification step; the claim
is limited accordingly: **decryption demonstrably yields correct, coherent, key-bound plaintext** — not
"a file hash matched".

### 13.3 New operational finding: these backups support no file-level restore

The manifest lacks `catalog.pcat1.didx` (test 1), which is what the file-restore/catalog path needs. So
**per-file recovery from VM 316's backups is unavailable today**; recovery is whole-archive. This affects
`docs/runbooks/hv02-backup-restore-drill.md` expectations and should be verified on the other tenants
before anyone relies on file-level restore in an incident.
