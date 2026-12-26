# SOPS age Key Custody Plan (C4) — APPROVED

> **Status**: APPROVED — D1–D6 signed off 2026-08-26 (owner directive:
> accept all architect recommendations; recorded verbatim below).
> Gate 5 key generation remains conditional on C5 (jol-hub reconciliation).
> Historical draft state: This document records LOCATIONS AND PROCEDURES ONLY —
> no key material, share content, or Vaultwarden item names with secrets
> ever appear here or in git (AGENTS.md §0.1; amendment rule 3).
> **Basis**: ADR-003 amendment (PR #35, `3dd9fda`) Condition C4;
> PCI-DSS Req. 3.6 key-management documentation; ISO 27001 A.8.24.

## 1. Key inventory (post-Gate 5 target state)

| Identity | Tree | Operational copy | Shamir scheme | Shares |
|---|---|---|---|---|
| `age-jol` | Church (`/opt/jol/**`) | Vaultwarden (authoritative) + workstation cache `700/600` | M=2 of N=3 | JOL-S1, JOL-S2, JOL-S3 |
| `age-jolm` | Marketplace (`/opt/jol-m/**`) | Vaultwarden (authoritative) + workstation cache `700/600` | M=2 of N=3 | JOLM-S1, JOLM-S2, JOLM-S3 |

No share of one identity may be stored alongside a share of the other in the
same physical container (segregation, amendment rule 1).

## 2. Custody decisions (⚠ = owner must decide)

| # | Decision | Architect recommendation | Owner decision |
|---|---|---|---|
| D1 | Splitting tool | `ssss-split`/`ssss-combine` (apt) — sops has no Shamir feature | ACCEPTED 2026-08-26 |
| D2 | Share 1 location per identity (hot DR) | Offline encrypted USB in the on-site safe; container label only, no content description | ACCEPTED 2026-08-26 |
| D3 | Share 2 location per identity (cold DR) | Sealed+signed envelope, off-site (bank safe deposit or trusted third location); separate building from Share 1 | ACCEPTED 2026-08-26 |
| D4 | Share 3 location per identity (cyber DR) | Dedicated DR-only recipient generated at Gate 5, itself immediately Shamir-split; Vaultwarden emergency-access item is the fallback (owner accepted recommendation, 2026-08-26) | ACCEPTED 2026-08-26 |
| D5 | Rehearsal cadence | Quarterly: reconstruct from 2 shares, verify public key, decrypt fixture; log result below | ACCEPTED 2026-08-26 |
| D6 | Revocation trigger list | Suspected share exposure, personnel/custodian change, identity rotation (12-month default), Vaultwarden compromise | ACCEPTED 2026-08-26 |

Single-owner note: all three custodian roles are currently one person.
Residual risk formally ACCEPTED by owner 2026-08-26 (same directive).
Compensating control = time-locked locations (safe deposit opening hours,
sealed-envelope tamper evidence) + rehearsal log; record acceptance of this
residual risk with the sign-off below (ISO 27001 A.5.9 risk acceptance).

## 3. Share custody log (locations only)

| Share ID | Location class | Specific location (no content) | Custodian | Sealed | Date |
|---|---|---|---|---|---|
| JOL-S1 | D2 hot DR | LUKS stick DR-JOL (ext4 SHARE-JOL), custody/ dir, on-site safe | owner | ☑ | 2026-08-27 |
| JOL-S2 | D3 cold DR | sealed envelope, off-site (owner-attested) | owner | ☑ | 2026-08-27 |
| JOL-S3 | D4 cyber DR | Vaultwarden SOPS-Custody folder (owner-attested) | owner | ☑ | 2026-08-27 |
| JOLM-S1 | D2 hot DR | LUKS stick DR-JOLM (ext4 SHARE-JOLM), custody/ dir, on-site safe | owner | ☑ | 2026-08-27 |
| JOLM-S2 | D3 cold DR | sealed envelope, off-site (owner-attested) | owner | ☑ | 2026-08-27 |
| JOLM-S3 | D4 cyber DR | Vaultwarden SOPS-Custody folder (owner-attested) | owner | ☑ | 2026-08-27 |

## 3b. Other secrets held under this regime (locations only)

Not Shamir shares, but held to the same rule: location recorded, material never
recorded. Added 2026-11-05 because the workstation LUKS volume created that day
introduced a secret whose loss now destroys data rather than an empty container.

| Secret | Held where (class only) | Verified to open the volume? | Custodian | Status |
|---|---|---|---|---|
| LUKS recovery passphrase, volume `jolhome` (header UUID `4fc2ae29-3dd3-43c7-b43b-325ba9ed2690`, slot created 2026-11-05T14:17:39Z) | to be placed in Vaultwarden `SOPS-Custody` (the same folder the 2026-08-27 closure used for LUKS passphrases) | **NO — never tested.** Two keyslots exist; no evidence the second one opens the volume. Since 2026-11-06 the gate additionally requires the secret to be **readable with `/home` unmounted** | owner | ⚠ **PENDING — blocks Phase 2** |
| LUKS recovery passphrase + header backup, host `terraform.jol.lan` (root `/dev/sda3`, header UUID `aa657af9-717d-4166-b2aa-3b401324a9e0`) | passphrase -> sealed paper envelope, on-site safe (readable at the boot prompt with `/home` unmounted); header image -> church DR-JOL LUKS stick `custody/` **and** workstation `~/custody/` (single-slot final image `luks-header-terraform-20261218-final.img`, sha256 `0b8ca6ce3141a5f4e5a7625d2a22f4058c0485b512307d5ef4c146de37c2d522`, byte-identical across both) | **YES — served 2026-12-18.** Sealed-paper passphrase opened the volume on the first prompt: `cryptsetup open --test-passphrase --key-slot 0 /dev/sda3` → **rc=0**. Volume found with **3 LUKS2 keyslots**; reduced to a single controlled slot — Slot 1 (unknown second passphrase, no written record) and Slot 2 (duplicate of Slot 0) removed via `luksKillSlot`, Slot 0 re-proven **rc=0 after the mutation**, final listing = only `0: luks2`. `reachable_without_home` satisfied (paper in safe). | owner | ✅ **CLOSED — passphrase escrow proven, single Slot 0, clean header in dual custody.** Caveat retained: church stick also holds `JOL-S1.share` (custos-arcae-plane header on church medium) — a D6 rotation trigger under the segregation rule |
| restic repository passphrase, church Terraform-state off-host backup (repo `be4564cd3e`, workstation `/mnt/backup/church-tfstate`) | passphrase -> sealed paper envelope, on-site safe (same envelope as the terraform.jol.lan LUKS passphrase); the repo itself sits on the operator workstation backup disk — off-**host** from the laptop, **same-site** | **YES — serving-proven 2026-12-19**: `restic init` -> snapshot `db49a4cd` -> `restic check` "no errors were found" -> `RESTORE-VERIFY PASS … byte-matches live state`; snapshots re-read with the pass; timer `church-tfstate-backup.timer` enabled (next 2026-12-20T03:24 EET), retention `--keep-within 100d` | owner | ✅ **CLOSED (off-host tier).** Escrow **CONFIRMED by owner 2026-12-19**: the restic pass and the terraform.jol.lan LUKS passphrase are both written to the single sealed envelope in the on-site safe (agent cannot verify physical paper — owner attestation). Site-loss RPO/RTO still **OPEN** — off-host only, no off-site copy yet (upgrade trigger: first real data / SLA) |
| JOL Internal CA private key (`/etc/ssl/yougile-ca`: `ca.key` RSA-3072 + `ca.crt` + `ca.srl`), issued on VMID 316 2026-12-26T14:29:31Z, cert sha256 `9C:35:B4:1A…:60:50` | to be held as an **age-encrypted blob** to the `age-jol` recipient on: on-site LUKS stick `custody/` + sealed off-site removable copy (locations only, per rule 3) | **NO — not wrapped yet.** Gate 0 unproven: no `~/.config/sops/age/keys.txt` on the workstation, `DR-JOL*` unmounted, no Vaultwarden answer on `127.0.0.1:8090` or `10.60.60.33:8090/8080/443`. Recovery rehearsal not run | owner | ⚠ **PENDING — runbook `docs/runbooks/internal-ca-key-escrow.md`, plan `changes/CHG-hv02-yougile-ca-escrow.md`** |
| PBS archive master key, church tenant ns `jol-hv02` (PVE storage `jol-pbs01`, pbs01 datastore `pbs-store`) | sealed paper x1, on-site safe (JSON master key); operational copy `/etc/pve/priv/storage/jol-pbs01.enc` (0600) on pve-prod-hv02 | **owner-attested 2026-12-21** — paper written, loose transcription + token copies shredded after confirming the operational `.enc` persists and `jol-pbs01` stayed active; distinct from the marketplace `jolarca-pbs01` key and the lost church-fleet `pbs01.enc` | owner | 🟡 **escrowed (attested, machine-unverifiable)**; **restore drill PENDING** first run + negative-encryption gate before 301-303 declared PROTECTED; upgrade to dual-copy split custody on first real data / SLA |

The 2026-08-27 custody closure below covers the age identities and the LUKS
passphrases that existed then. This volume did not exist then, so it is **not**
covered by that attestation, and no existing row may be read as covering it.

Why "two keyslots exist" is not the verification: `cryptsetup luksDump` reports a
slot as occupied whether or not the passphrase written down for it is the one in
that slot. The failure surfaces only after the primary passphrase has already been
mistyped once — at which point /home is unreachable and the recovery secret is
fiction. `scripts/maintenance/record-jolhome-custody.sh` exists to make that
distinction a measurement: it has cryptsetup verify the slot on the operator's own
terminal (the script never sees the passphrase) and writes an attestation that
`migrate-home-to-jolhome.sh` refuses the cutover without.

A **second** question became mandatory on 2026-11-06, and the recorder now asks it:
is the secret readable when `/home` is not? After the cutover the passphrase is
typed at a boot prompt with no `/home` mounted, so a secret whose only copy lives
under `/home` — a Vaultwarden cache, a browser profile, a note in `~/Documents` —
is unreachable at precisely the moment it would be needed, while the attestation
still reads PASS. The artifact therefore carries `reachable_without_home=yes`, and
`custody_verdict` returns `OFFLINE_UNATTESTED` for anything else, **including an
artifact that predates the field**: absence is not an affirmative answer, and an
old attestation cannot grandfather a cutover. Re-running the recorder re-verifies
the keyslot as well, so the expiry is a feature rather than a cost.

⚠ Ordering: this row must reach a completed state **before** the Phase 2 cutover.
Before it, a lost passphrase costs an empty volume. After it, a lost passphrase
costs the operator's entire home tree, the SSH key and the Tier-1 material under
it. Once /home lives on this volume, §4 rehearsal and D6 revocation apply to it as
well.

## 4. DR rehearsal log

| Date | Identity | Shares used | Public key match | Fixture decrypt | Operator | Result |
|---|---|---|---|---|---|---|
| 2026-08-27 | age-jol | S1+S2 (digest match) then S2+S3 (sops round-trip) | PASS | PASS (byte-exact, --input-type yaml) | Qoder agent + owner | PASS |
| 2026-08-27 | age-jolm | S1+S2 (digest match) then S2+S3 (sops round-trip) | PASS | PASS (byte-exact, --input-type yaml) | Qoder agent + owner | PASS |

## 5. Procedure (unblocked: D1–D6 signed off; PR #37 merged bd17f16; pending C5 only)

1. Generate identity with `age-keygen` into a temporary 600 file (never the
   final path); display recipient (public key only).
2. Split the identity file with the D1 tool (M=2/N=3); verify recombination
   round-trip in the rehearsal step BEFORE destroying the temporary file.
3. Distribute shares per §3 log; record seal/tamper-evidence state.
4. Import the identity into Vaultwarden (authoritative operational copy);
   workstation cache written last with 600 inside 700 directory.
5. Update `docs/dev-setup/tool-versions.md` provenance section with the
   rehearsal date; commit rehearsal row to §4 via docs PR.

## 5b. Reconstruction procedure (combine M shares → identity)

Used by the §4 quarterly DR rehearsal and by any D6 rotation that must first
decrypt existing ciphertext. Applies to both identities (`age-jol` Church,
`age-jolm` Marketplace); the Church paths are shown, the Marketplace identity
uses its own stick (`DR-JOLM` / `SHARE-JOLM`), its own `JOLM-S*` shares and its
own registry recipient.

**Precondition: M=2 shares must be physically present.** A single share cannot
reconstruct — `ssss-combine` fed one valid share plus any filler or placeholder
interpolates GF(2^8) garbage and never yields a usable key. Which shares exist
and where is the §3 log; as of 2026-12-07 only `JOL-S1` (LUKS stick `DR-JOL`) is
on the workstation, `JOL-S2` is the off-site sealed envelope and `JOL-S3` is in
Vaultwarden, so reconstruction is blocked until a second share is retrieved or
Vaultwarden is restored.

Share token format (measured 2026-12-07): each `ssss` share is
`<index>-<hexdata>` — the threshold is **not** carried in the token; pass it to
`ssss-combine -t`. Shares carry the **bare key line only**
(`AGE-SECRET-KEY-1<bech32>`, 74 chars); see the 2026-08-27 design correction —
a commented identity file exceeds the ssss 128-char limit and is truncated.

```bash
# Feed the share FILES; never retype them and never leave a placeholder.
# Substitute a REAL second share from the SAME split: JOL-S2 (off-site
# envelope) or JOL-S3 (Vaultwarden).
{ cat /run/media/jol/SHARE-JOL/custody/JOL-S1.share; printf '%s\n' '<REAL 2nd share token>'; } \
  | ssss-combine -t 2 > /tmp/recon.key
chmod 600 /tmp/recon.key
# Integrity checks — the age-keygen line is the authoritative gate:
grep -c '^AGE-SECRET-KEY-1' /tmp/recon.key    # must be 1
age-keygen -y /tmp/recon.key                  # must equal the registry recipient for the tree
wc -c < /tmp/recon.key                        # sanity: the 74-char line (75 with a trailing newline)
shred -u /tmp/recon.key                       # never leave the identity on disk
```

The registry recipient is in `docs/security/sops-recipients-registry.md`
(`age-jol` Church, `age-jolm` Marketplace); it is a public value, so this check
leaks nothing.

Integrity rules learned in practice (issue #192):

- Both shares must have the **same hex-data length**; a mismatch aborts with
  `FATAL: shares have different security levels` and means the two tokens came
  from different splits — that error is the integrity check, not a formatting
  fault to `tr` away.
- Correct output is a **single 74-char** `AGE-SECRET-KEY-1…` line, already in
  canonical case. Do **not** pipe it through `tr` or `xxd`. Variable-length
  output with no `1` separator (`malformed secret key: separator '1' at invalid
  position`) or a `mixed case` error means the combine did not receive two
  valid, matching shares.
- **Never inspect a share file by field-parsing it** (`awk -F-`, `cut`, `sed`):
  on the 2-field `<index>-<hexdata>` token, field 2 *is* the secret y-value.
  Classify a share by `wc -c` and `stat` permissions only (AGENTS.md §0.1).

Escrow precondition for a D6 rotation: do **not** generate a replacement
identity while the authoritative Vaultwarden copy is unavailable — a new key
with no escrow recreates the single-copy loss pattern recorded in §3b. Restore
the escrow channel first, then rotate.

## Change History

| Date | Change | Evidence |
|------|--------|----------|
| 2026-12-20T23:10:00Z | Added the §3b row for the CHURCH `jol-pbs01` PBS archive master key (datastore `pbs-store`, namespace `jol-hv02`): single sealed-paper custody on pve-prod-hv02, operational `.enc` 600, distinct from the marketplace `jolarca-pbs01` key and the lost church-fleet `pbs01.enc`. Escrow owner-attested 2026-12-21; loose key + token copies shredded after `.enc` confirmed persisting. Status escrowed-attested (machine-unverifiable); restore drill pending first run + negative-encryption gate before 301-303 are declared PROTECTED. Records the #178 church backup-plane build (`jol-pbs01` active + `jol-hv02-nightly` job). No secret value. | #178; `docs/servers/pve-prod-hv02.md`; `pvesm status` |
| 2026-12-19T22:15:00Z | Escrow attestation: owner confirmed both sealed-paper passphrases — terraform.jol.lan LUKS Slot 0 and the church tfstate off-host restic repository key (`/mnt/backup/church-tfstate`, repo `be4564cd`) — are written to the single sealed envelope held in the on-site safe. Completes the ADR-010 durability chain: single-slot header backup (dual media) + a passphrase proven to open the volume + off-host restore-verified state, with the keys recoverable from escrow. Agent cannot verify physical paper; recorded as a dated owner attestation, not an agent-verified control. | owner confirmation 2026-12-19; this file §3b; ADR-010; #253 |
| 2026-12-19T21:52:38Z | Activated t9b — added the §3b row for the church Terraform-state off-host restic backup. The control pivoted from a laptop-PUSH to a WORKSTATION-PULL model: the operator workstation runs no inbound sshd (laptop pinged both its IPs, TCP/22 CLOSED on each), and opening inbound SSH on the box holding the custody stick + main restic repo was rejected, so the script now pulls `terraform.tfstate*` from the laptop over the proven `jol@ubuntu→jol@terraform` SSH into an encrypted repo at `/mnt/backup/church-tfstate`. Unit runs as `User=jol`, retention `--keep-within 100d`, endpoint-absent guard. Serving-proof 2026-12-19: repo `be4564cd` init → snapshot `db49a4cd` → `restic check` "no errors were found" → `RESTORE-VERIFY PASS` byte-match; timer enabled (next 2026-12-20T03:24 EET). Passphrase escrowed to sealed paper (same envelope as the LUKS passphrase); escrow is owner-attested physical (agent cannot verify paper). Failure domain: off-host, SAME-SITE — site-loss RPO/RTO recorded as still open (no off-site copy pre-launch). No passphrase value seen, written or committed; locations + metadata only. | commit (pull model); repo db49a4cd; this file §3b; ADR-010; #253 |
| 2026-12-18T00:02:00Z | §3b `terraform.jol.lan` row **PENDING → CLOSED**. Sealed-paper passphrase proven to open the volume: `cryptsetup open --test-passphrase --key-slot 0 /dev/sda3` → rc=0 on the first prompt. Found **3 LUKS2 keyslots**; removed Slot 1 (unknown second passphrase, no written record — `--key-slot 1` rc=2 after three rejections) and Slot 2 (duplicate of Slot 0 — `--key-slot 2` rc=0), re-proved Slot 0 rc=0 post-mutation, final `luksDump` listing = only `0: luks2`. Re-took a single-slot header backup `luks-header-terraform-20261218-final.img` (sha256 `0b8ca6ce3141a5f4…`), pulled to workstation `~/custody/` and the church DR-JOL stick `custody/`, verified byte-identical by sha256 and `luksDump` read back **from the stick** (Version 2, UUID aa657af9, one slot); obsolete 3-slot images shredded from both media **after** the fresh copy was verified (custody-sequencing rule that previously lost this host's backups twice). Last passphrase use before this session was the 2026-12-16T23:05 EET boot (LUKS2 has no per-slot activation timestamp; boot time is the only proxy). No passphrase was seen, written or transmitted by this change; locations and metadata only. Segregation caveat retained: the church stick also holds `JOL-S1.share` — a D6 rotation trigger. | workstation `luksDump`/`sha256sum` read-back + laptop console `test-passphrase` rc, 2026-12-18; ADR-010/ADR-011; #253; this file §3b |
| 2026-12-16T23:46:37Z | Added §3b row for the terraform.jol.lan LUKS volume (root /dev/sda3, header UUID aa657af9): header image placed on the church DR-JOL stick custody/ dir (luksDump Version 2 verified); passphrase routed to a sealed paper envelope (Vaultwarden non-serving per #195). Locations only, no key material. PENDING until the passphrase is escrowed and an unlock test proves it opens the volume. | ADR-010/ADR-011; #253; this file §3b |
| 2026-12-07T16:35:00Z | Added §5b reconstruction procedure after two failed age-jol recombine attempts (issue #192) showed the plan documented the split scheme but not how to recombine. Records the share token format (`<index>-<hexdata>`, threshold via `-t`), the bare-74-char-key-line payload, the four integrity checks with `age-keygen -y` as the authoritative gate, the same-hex-length rule behind `FATAL: shares have different security levels`, and the "never field-parse a share file" §0.1 rule. States that a single share cannot reconstruct (M=2 of N=3), so rotation is blocked while JOL-S2 is off-site and Vaultwarden (JOL-S3 and the authoritative copy) is down. Locations and procedure only — no key material, share content or secret value appears. | issue #192; this file §5b |
| 2026-11-06 | Custody gate extended: the attestation must carry `reachable_without_home=yes`, and `custody_verdict` returns `OFFLINE_UNATTESTED` when it is absent, blank, `no`, or predates the field. Rationale recorded in §3b — after the Phase 2 cutover the passphrase is consumed at a boot prompt with no `/home` mounted, so a location inside `/home` is not a recovery path even though every other field reads PASS. No passphrase was seen, written or transmitted by this change; the recorder asks the operator and cryptsetup still reads the secret from the terminal alone. | branch `docs/cc81-offline-fsck-all-three-vmids`; issue #150; migration fixtures 153 passed, 0 failed (`tests/test-home-migration.sh` groups 8–11 cover the new branch and the recorder↔gate field contract) |
| 2026-11-05 | Phase 1 created LUKS volume `jolhome` on the workstation with two keyslots; §3b added to record it as a secret under this regime. Its custody status is PENDING and **not** covered by the 2026-08-27 closure, which predates the volume. Enforcement added: `record-jolhome-custody.sh` verifies the recovery slot opens the volume and writes a 600 attestation; `migrate-home-to-jolhome.sh` now refuses Phase 2 without one. No passphrase was seen, written or transmitted by this change — the artifact records locations and metadata only. | branch `docs/cc81-offline-fsck-all-three-vmids`; issue #150; custody gate fixtures 46 passing, 10 mutants proven red |
| 2026-08-26 | Plan drafted — DRAFT, all D1–D6 decisions pending owner sign-off; Gate 5 remains blocked | ADR-003 amendment C4; issue #36 |
| 2026-08-26 | APPROVED — owner directive accepts all architect recommendations (D1–D6) + single-custodian residual risk; C4 CLOSED; Gate 5 gated on C5 only | chat directive 2026-08-26; PR #38 (fc5056e) |
| 2026-08-27 | Gate 5 EXECUTED — dual identities generated (recipients age17ne7f... / age1h6knx...), M=2/N=3 split, rehearsal PASS both trees, S1 shares on LUKS sticks (digest-verified), S2/S3 staged for owner placement. Design correction recorded: shares carry the BARE key line only (ssss 128-char limit truncates commented identity files) | issue #36; digest evidence in issue comment |
| 2026-08-27 | Custody CLOSED — owner attests: sticks in safe (LUKS volumes closed), S2 envelopes sealed off-site, identities + LUKS passphrases + S3 shares in Vaultwarden SOPS-Custody folder; ALL staged workstation share copies shredded. Zero share material remains on the workstation | terminal evidence 2026-08-27; issue #36 |

> **Added 2026-12-26.** Registering a fourth secret under this regime surfaced a prerequisite, not a procedure: C4 §1 lists an age *operational copy* at a workstation cache `700/600`, and that file does not exist on the host this row was authored from, while the two attested custodian locations (DR stick, Vaultwarden) could not be reached or observed. Nothing here proves the age identity is **lost** — the stick was simply not mounted and no Vaultwarden host is recorded in the repo — but nothing proves it is **recoverable** either, and an escrow into an unrecoverable recipient is worse than an acknowledged gap. Gate 0 in the runbook is therefore the blocking step for every future wrap under this regime, not just this one.
