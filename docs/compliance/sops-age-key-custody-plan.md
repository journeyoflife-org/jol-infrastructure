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

## 3a. How to read the evidence labels in this document

Three kinds of statement appear below and they are not interchangeable. Mixing
them up is the defect class this whole thread keeps hitting, so the vocabulary is
declared before it is used:

| Label | Means | Example |
|---|---|---|
| **OBSERVED** | A command was run against the host and its output is quoted or reproducible. Falsifiable now. | `ls -l /usr/local/bin/jol-*.sh` → three files, mode 750 |
| **ATTESTED** | A human declared it. Recorded, dated, attributable — and NOT a measurement. It gains force from the signature, not from evidence. | `reachable_without_home=yes`; the 2026-08-27 custody closure |
| **UNVERIFIED** | The check could not be performed from this vantage point. Says nothing about the underlying state: not true, not false, not absent. | anything under `/var/lib/jol-workstation` at uid 1000 |

The rule that keeps them apart: **an absence may only be asserted from a place
that could have seen the thing.** A permission denial, a missing binary, or an
uninstalled script are each a limit on the observer, and converting one into a
finding about the world is exactly how the F-42 "has never been installed" claim
survived five minutes past being true.

## 3b. Other secrets held under this regime (locations only)

Not Shamir shares, but held to the same rule: location recorded, material never
recorded. Added 2026-11-05 because the workstation LUKS volume created that day
introduced a secret whose loss now destroys data rather than an empty container.

| Secret | Held where (class only) | Verified to open the volume? | Custodian | Status |
|---|---|---|---|---|
| LUKS recovery passphrase, volume `jolhome` (header UUID `4fc2ae29-3dd3-43c7-b43b-325ba9ed2690`, slot created 2026-11-05T14:17:39Z) | to be placed in Vaultwarden `SOPS-Custody` (the same folder the 2026-08-27 closure used for LUKS passphrases) | **UNVERIFIED — and no stronger statement is supportable.** Corrected 2026-11-07: an earlier revision of this row claimed the test had *never been performed*, reasoning from `/usr/local/bin/jol-record-custody.sh` being measured absent. That inference does not hold. The recorder is a shell script; it can be run straight from a checkout with no installation at all, and a keyslot can be exercised by any `cryptsetup luksOpen --test-passphrase --key-slot` typed by hand. Absence of an installed tool is evidence about the tool, not about whether a verification happened. What IS supportable: **no record of one exists in this repository**, and the artifact itself cannot be inspected from uid 1000 because `/var/lib/jol-workstation` is `700 root:root` — a permission denial, which is never absence. Two keyslots are occupied; `cryptsetup luksDump` marks a slot occupied regardless of whether the written-down passphrase is the one in it, so occupancy is not verification either | owner | ⚠ **PENDING — blocks Phase 2** |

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

> **What `reachable_without_home=yes` actually is: an operator ATTESTATION, not an
> automated proof.** Nothing in the code can verify it, because the thing being
> asserted is where a human keeps a secret. The gate records that the question was
> asked and answered yes, which is strictly better than never asking — and it is
> not equivalent to a rehearsal. The proof is a drill: deliberately lose access to
> the primary passphrase and confirm the recovery copy is reachable at the console.
> Until such a drill is recorded, this row is a declaration, and §4 is the table
> where declarations are supposed to be replaced by rehearsals.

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

## Change History

| Date | Change | Evidence |
|------|--------|----------|
| 2026-11-06 | Custody gate extended: the attestation must carry `reachable_without_home=yes`, and `custody_verdict` returns `OFFLINE_UNATTESTED` when it is absent, blank, `no`, or predates the field. Rationale recorded in §3b — after the Phase 2 cutover the passphrase is consumed at a boot prompt with no `/home` mounted, so a location inside `/home` is not a recovery path even though every other field reads PASS. No passphrase was seen, written or transmitted by this change; the recorder asks the operator and cryptsetup still reads the secret from the terminal alone. | branch `docs/cc81-offline-fsck-all-three-vmids`; issue #150; migration fixtures 153 passed, 0 failed (`tests/test-home-migration.sh` groups 8–11 cover the new branch and the recorder↔gate field contract) |
| 2026-11-05 | Phase 1 created LUKS volume `jolhome` on the workstation with two keyslots; §3b added to record it as a secret under this regime. Its custody status is PENDING and **not** covered by the 2026-08-27 closure, which predates the volume. Enforcement added: `record-jolhome-custody.sh` verifies the recovery slot opens the volume and writes a 600 attestation; `migrate-home-to-jolhome.sh` now refuses Phase 2 without one. No passphrase was seen, written or transmitted by this change — the artifact records locations and metadata only. | branch `docs/cc81-offline-fsck-all-three-vmids`; issue #150; custody gate fixtures 46 passing, 10 mutants proven red |
| 2026-08-26 | Plan drafted — DRAFT, all D1–D6 decisions pending owner sign-off; Gate 5 remains blocked | ADR-003 amendment C4; issue #36 |
| 2026-08-26 | APPROVED — owner directive accepts all architect recommendations (D1–D6) + single-custodian residual risk; C4 CLOSED; Gate 5 gated on C5 only | chat directive 2026-08-26; PR #38 (fc5056e) |
| 2026-08-27 | Gate 5 EXECUTED — dual identities generated (recipients age17ne7f... / age1h6knx...), M=2/N=3 split, rehearsal PASS both trees, S1 shares on LUKS sticks (digest-verified), S2/S3 staged for owner placement. Design correction recorded: shares carry the BARE key line only (ssss 128-char limit truncates commented identity files) | issue #36; digest evidence in issue comment |
| 2026-08-27 | Custody CLOSED — owner attests: sticks in safe (LUKS volumes closed), S2 envelopes sealed off-site, identities + LUKS passphrases + S3 shares in Vaultwarden SOPS-Custody folder; ALL staged workstation share copies shredded. Zero share material remains on the workstation | terminal evidence 2026-08-27; issue #36 |
