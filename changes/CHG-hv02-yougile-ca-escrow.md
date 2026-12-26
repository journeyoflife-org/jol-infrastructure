# CHG-hv02-yougile-ca-escrow — put the JOL Internal CA key into custody

**Status: DRAFT — not executed.** No host, no media and no repository secret store was
touched while authoring this record. **Date:** 2026-12-26T19:40:18Z
**Change class:** secrets / key custody (governed by C4, not by the Ansible role)
**Runbook:** `docs/runbooks/internal-ca-key-escrow.md` (instantiated here for one CA)

## 1. Executor and approver

Executor: **the owner, personally** — the procedure reads private key material. An agent may
prepare commands, verify public anchors and record evidence, but must not be in the data path:
the transcript, shell history and any `record_vars`/`log_plays` callbacks would capture it.
Approver: platform owner (ADR-012 single-operator governance). Custodian roles: all three are
currently the same person; the residual risk was formally accepted in C4 §2 on 2026-08-26.

## 2. Target

- One object: the **JOL Internal CA** private key material on VMID 316 (`ca-lab-admin@10.40.40.72`),
  directory `/etc/ssl/yougile-ca`.
- Two custody media (on-site LUKS stick; sealed off-site copy). Optional third only if a live
  Vaultwarden instance is confirmed.
- No change to VM 316, nginx, the app, or the leaf certificate.

## 3. Maintenance window

None. Wrapping is a read of 4.1 KB and a write to removable media; the CA is not in the request
path (nginx loads the leaf at start, not the CA key).

## 4. Pre-flight — already measured (read-only, 2026-12-26)

| Check | Result |
|---|---|
| CA identity | `C = LT, O = Journey of Life, CN = JOL Internal CA` |
| Validity | notBefore **2026-12-26 14:29:31 GMT**, notAfter **2036-12-23** |
| Certificate sha256 fingerprint | `9C:35:B4:1A:13:20:84:F9:4F:E7:25:8B:C2:B2:11:B1:8D:61:12:F1:20:03:41:D6:70:65:56:93:FE:38:60:50` |
| **Key/cert pairing** | `cert pubkey=ef066484bed0dde2` = `key pubkey=ef066484bed0dde2` → **PAIR_MATCH=YES** (public halves only were compared; the anchor prefix is not secret and is the restore test's reference) |
| Key type | RSA **3072-bit**, `CA:TRUE` critical, **no pathlen constraint** |
| Files | `ca.key` 0600 root:root 2484 B · `ca.crt` 0644 1582 B · `ca.srl` 0644 **41 B** · no `index.txt`, no CRL |
| Recipient | `age-jol` public recipient, sourced from `.sops.yaml` (never typed from memory) |
| Splitting tool | `ssss-split` present on the workstation ✓ |
| **Gate 0 (decrypt capability)** | ⚠ **UNPROVEN** — see §7 |

## 5. Apply steps (owner-executed, in order)

1. **Gate 0** — prove the `age-jol` identity can be reconstructed from 2 of 3 shares and can
   decrypt a fixture. If this fails, stop; nothing below is safe to do.
2. Mount the on-site custody media; confirm the destination `custody/` directory.
3. Wrap by streaming (runbook §2), with `set -o pipefail`, into
   `custody/jol-internal-ca-<UTC timestamp>.tar.age`.
4. Record the blob sha256 and byte size (public values).
5. **Verify without landing plaintext** (runbook §3): decrypt-through-a-pipe and compare the
   pubkey prefix to `ef066484…`.
6. Copy to the second medium; seal and relocate off-site. Never store two shares of the same
   identity in one container (amendment rule 1).
7. Append the custody row to `sops-age-key-custody-plan.md` §3b — locations only.
8. Schedule the first restore **rehearsal** (runbook §5) and diarise it quarterly (C4 D5).

## 6. Verification and success criteria

- Blob exists, non-trivial size, sha256 recorded.
- Pubkey-prefix comparison matches the pre-flight anchor → the wrapped key is the live key.
- Rehearsal §5 step 4 succeeded at least once: the recovered CA key **signed a throwaway CSR**
  and `openssl verify -CAfile ca.crt` accepted it. Until this has happened once, the escrow is
  *asserted*, not *proven* — the register row must say so.
- Nothing found outside `/etc/ssl/yougile-ca` and the intended media:
  `sudo find / -xdev -name 'ca.key*' -not -path '/etc/ssl/yougile-ca/*' -printf '%p\n'` → empty;
  no `*.pem`/`*.tar` scratch left in `/tmp`; shell history contains no key content (the pipeline
  never echoes it).
- VM 316 unchanged: `ca.crt` sha, file modes and `systemctl is-active yougile nginx` identical to
  pre-flight.

## 7. Stop conditions

1. **Gate 0 fails** → the recovery path for `age-jol` is unproven. Measured 2026-12-26:
   `~/.config/sops/age/keys.txt` is **absent** on this workstation (the C4 §1 "workstation cache
   `700/600`" operational copy is not where the approved plan says it is), `DR-JOL*` is not
   mounted, and no Vaultwarden answers `127.0.0.1:8090` locally or `10.60.60.33:8090/8080/443`.
   Escrowing into an unverifiable recipient converts a recoverable secret into an unrecoverable
   one **plus** a false sense of safety. Fix custody first.
2. `PAIR_MATCH=NO` → the on-disk key did not issue the certificate in service; stop and
   investigate before copying anything.
3. Any step writing plaintext `ca.key` to a disk path, a repo, a ticket, or an agent session.
4. Performing this through Ansible (variable logging) or through a shared clipboard.
5. Bundling removal/re-signing with the wrap.

## 8. Recovery path

- **Worst case, key lost and no working escrow:** re-issue the CA and every leaf, then re-distribute
  the new anchor to each client machine (per-machine trust today; only the operator workstation is
  enrolled). `40_pki.yml` refuses to overwrite an existing `ca.crt` by design, so re-issuing is a
  deliberate act, not an accident of the next `ansible-playbook` run.
- **Key lost with escrow in place:** restore per runbook §5, re-verify pairing, no client changes.
- **Backup as an accidental recovery path — do not rely on it, and note the exposure:** VMID 316 is
  covered by an enabled vzdump job (`schedule 04:50`, `storage jol-pbs01`,
  `prune-backups keep-daily=7,keep-weekly=4,keep-monthly=6`) which images the whole guest disk,
  including `/etc/ssl/yougile-ca` and the 1.4 MB YouGile `database/`. Encryption is **not in
  use anywhere on this path** — three independent server-side reads show no encryption:
  `datastore show pbs-store` exposes no encryption field, `/etc/proxmox-backup/datastore.cfg` has
  **0** lines matching `encrypt`, and **0 of 119** snapshot directories contain `encryption.enc`. The
  single existing snapshot (`2026-12-26T02:50:03Z`) **predates the CA by ~11½ hours**, so it holds
  nothing useful; **tonight's run would have been the first replica of this key on a second
  machine — but it is NOT plaintext (corrected below).** That replica also contains every YouGile credential, so the backup
  encryption question is its own change class (see §9), not a footnote to this one.

> **Second correction, 2026-12-26 (S0 run).** The "plaintext replica" claim above is
> **falsified**: `vzdump 316 --storage jol-pbs01` logs `INFO: enabling encryption`, so the
> `encryption-key` in the PVE stanza is live and the backup payloads on pbs01 are ciphertext.
> `pbs-store` has no *server-side* key, so confidentiality depends entirely on that client key.
> Two consequences for this record: (1) the backup does **not** widen exposure to anyone who reads
> pbs01's disks; (2) it **does** make `/etc/pve/storage.cfg` (mode `0640 root:www-data`, one
> standalone node) a crown jewel that guards the backups of 301, 302, 303 **and** 316 and is
> **absent from the C4 register** — a larger custody gap than the CA key itself. See
> `changes/CHG-pbs01-encrypted-datastore-jol-hv02.md` §11. Also note this run **pruned the
> pre-CA anchor snapshot** `ns/jol-hv02/vm/316/2026-12-26T02:50:03Z` through the job's own retention
> policy, so the rollback anchor that §8 relied on no longer exists.

> **Correction 2026-12-26, same session.** An earlier draft of this bullet asserted
> "`encryption_key` appears **0** times in hv02 `storage.cfg`" and cited a path that does not exist
> (`pbs-store/config`). Both were wrong: the field is spelled **`encryption-key`** (hyphen) and
> appears **twice** — on `jol-pbs01` and `jolarca-pbs01`, each a 95-character value — while
> `custos-pbs01` has none. The *conclusion* survives because the server side is demonstrably
> unencrypted, but the evidence now rests only on server-side reads. The unexplained client-side
> field is tracked in `changes/CHG-pbs01-encrypted-datastore-jol-hv02.md` §0 and its step S0, and
> until that is resolved nobody may record "backups are encrypted" anywhere in this repo. Kept in
> the text rather than edited away: grepping a security-critical string with the wrong spelling
> yields a confident, wrong "absent" verdict, and that is the failure mode this estate keeps
> re-discovering.
>
> **Dated correction 2026-12-26 (appended before this record was merged) — the two sentences above are
> superseded, and one of them points at a file that does not exist.**
>
> 1. **Dead reference.** `changes/CHG-pbs01-encrypted-datastore-jol-hv02.md` was never merged: that plan
>    was recast into `changes/CHG-pbs01-backup-key-custody.md` when measurement showed the new encrypted
>    datastore would have added no protection. Anyone following the pointer above finds nothing. The
>    resolution lives in the custody record's §10–§13 instead.
> 2. **The prohibition is discharged.** Step S0 was executed and falsified the original premise —
>    `vzdump` logs `enabling encryption`, i.e. client-side encryption using the storage's
>    `encryption-key`. That was then **proved authoritatively**, not by a marker file or a header
>    comparison (both of my earlier tests were invalid — see the custody record §13) but with
>    `proxmox-backup-client snapshot files`, whose **`crypt-mode` column** reads `encrypt` for
>    `drive-scsi0.img.fidx` and `qemu-server.conf.blob` and `sign-only` for the index, and which answers
>    **without supplying a key**. So "backups are encrypted" is now a supported statement and is recorded
>    as such on `main` (audit, runbook §14). The distinction that matters and still stands: **PBS
>    `pbs-store` has no server-side encryption**, so the payload's confidentiality is exactly as strong as
>    the single `priv/storage/jol-pbs01.enc` file — which is precisely what this escrow plan exists to
>    extend to the CA key.
> 3. **What that means for this plan:** the crown jewel is now provable *and* quantified — two encrypted
>    snapshots of VMID 316 (one `protected`) are decryptable only with a key that has no copy outside
>    `hv02`. Restoring from backup is also no longer hypothetical: the drill in
>    `docs/runbooks/yougile-server.md` §12 restored `2026-12-26T20:06:25Z` to a scratch VMID and verified
>    the instance served, so the backup path this §6 risk depends on has been exercised end to end.
> the text rather than edited away: grepping a security-critical string with the wrong spelling
> yields a confident, wrong "absent" verdict, and that is the failure mode this estate keeps
> re-discovering.

## 9. Outstanding owner inputs (not invented here)

1. `TODO(owner)`: which physical media carry JOL-S1/S2/S3 today, and their identifiers.
2. `TODO(owner)`: does a Vaultwarden instance exist and where — the C4 §1 custodian is
   unverifiable from the estate addresses in the repo.
3. `TODO(backup-owners)`: decide PBS-at-rest encryption for `ns/jol-hv02` (PBS encryption is set at
   datastore creation, so this likely means an encrypted second datastore and repointing the job —
   a separate plan with its own key-custody row).
4. `TODO(owner)`: the CA has **no pathlen constraint** — decide whether to keep this CA leaf-only
   (recommended: no intermediate issuance) and record the constraint in the register.

## 10. Rollback owner and deadline

Rollback owner: platform owner. Removing escrow copies is a `shred -u` on media plus a dated
correction to the §3b row. Deadline: none for the escrow itself; **Gate 0 must be answered before
the next 04:50 backup is relied upon for anything**, and the register row should not be marked
"proven" until a §5 rehearsal has run once.
