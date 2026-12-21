# Erasure Register — GDPR Art. 17 (JOL Pilot Lithuania)

> **Status**: ACTIVE register — created with the pilot backup/DR plan.
> **Date**: 2026-08-23
> **Legal basis**: GDPR Art. 17 (right to erasure), Art. 5(1)(e),
> Art. 12(2) (facilitation of data-subject rights).
> **Policy source**: `docs/runbooks/jol-pilot-backup-plan.md` §3
> (erasure-vs-backup resolution).
> **CONFIDENTIALITY**: this register contains data-subject request
> metadata — access restricted to compliance role; never attach raw
> personal data to entries.

## Policy summary

1. Live erasure executed ≤ 30 days via app-tier Art. 17 endpoints
   (jol-app-pilot-lt01 → jol-db-pilot-lt01): **logical deletion** —
   `deleted_at` timestamp marks the record erased (referential integrity
   and audit trail preserved), followed by scheduled hard-purge of
   tombstoned rows; the marking itself carries the audit entry (fleet
   audit.jsonl pattern).
2. Backups are NOT rewritten — residual copies age out at backup expiry
   (keep-monthly=6 ⇒ maximum 6-month residual), declared in the Privacy
   Notice and the DPIA.
3. **Restore-replay**: any restore of a backup containing erased records
   MUST replay this register against the restored dataset before the
   system serves traffic.
4. Erasure requests that are lawfully declined (Art. 17(3) exemptions —
   legal obligation, public interest, etc.) are recorded here with the
   legal basis of the refusal **and legal-counsel sign-off**.

## Register

| # | Date received (UTC) | Request ref | Scope (data classes) | Live erasure executed (UTC) | Executed by | Backup residual expiry (latest) | Restore-replay needed? | Status |
|---|---------------------|-------------|----------------------|-----------------------------|-------------|---------------------------------|------------------------|--------|
| — | _YYYY-MM-DDTHH:MMZ_ | _ER-YYYY-NNN_ | _e.g., parishioner record + CRM sync_ | — | — | _≤ 6 months from erasure date_ | no | _example row — delete on first real entry_ |

## Host-level retention determinations (non-request-driven)

> **Scope note.** The Register above records **data-subject erasure requests**. This section
> records a different thing: the retention disposition of backup groups whose producing
> hosts were deleted, where no request was received but a determination is still owed.
> The two must not be conflated — an entry here is not evidence of an Art. 17 request.

### D-1 — 2026-12-06: the pbs01 archive key is lost; 38 retained snapshots are undecryptable

**Established by measurement, not inference.**

| # | Fact | Evidence |
|---|------|----------|
| 1 | `pve-prod-hv01` was a **single-node cluster** ("Single-node cluster; no HA"), so `/etc/pve/priv/storage/pbs01.enc` was replicated by pmxcfs to **no other node** | `docs/servers/pve-prod-hv01.md` §Role Description |
| 2 | `pve-prod-hv02` and `pve-prod-hv03` both report `/etc/pve/priv/storage/` **absent**, and a filesystem-wide `find … -name '*.enc'` on each returns nothing | probes 2026-12-06 |
| 3 | **No escrow copy exists on the custodian workstation.** The only `.enc` files found are gsutil test fixtures and Perl XML encodings; `.staging/wt-enc/` contains only `scripts/` | `find / -xdev -name '*.enc'` 2026-12-06 |
| 4 | The documented escrow channel (ADR-003 **Vaultwarden**) was measured **non-serving** on 2026-11-19 and again 2026-12-01 — no container, nothing on `:8090`/`:8443`, no `/home/jol/secrets`. The 2026-08-26 single-custodian acceptance in the custody plan §2 was explicitly **not inherited** by `pbs01.enc` | `docs/servers/pve-prod-hv02.md` 2026-12-01 row |
| 5 | The `host/pve-prod-hv01` backup group would contain the key but is itself encrypted with that same key — **circular, therefore unusable** | structural |
| 6 | A restore without the key is **refused**, not degraded: `rc=255`, `no encryption key file found` | 2026-10-31 negative-encryption drill, `docs/servers/mcp-prod-lt01.md` |

**Consequence.** All 38 snapshots — `ns/jol-hv01/vm/{100,101,102}` (9 each),
`ns/jol-hv01/host/pve-prod-hv01` (9) and `ns/jol-llm/host/llm-prod-lt01` (11) — are
**permanently undecryptable**. This **falsifies the "sole surviving copy" framing** used
in the host docs and in CHANGELOG #183: those snapshots are a statement of *custody*, not
of *recoverability*. **No scratch-VMID restore drill, no export, and no evidence
preservation can ever be performed against them.**

### D-2 — 2026-12-06: `vm/102` (`her-prod-lt01`) — Art. 17 vs Art. 5(1)(e)

The group may hold GDPR **Art. 9** special-category data whose source was already erased
(per the 2026-11 teardown-datacheck). Combined with D-1, the data is now cryptographically
inaccessible to everyone including the controller. Three positions are available:

| Position | Basis | Assessment |
|----------|-------|------------|
| **A** — treat as erased | The data is unintelligible, so Art. 17 is satisfied in effect | **NOT defensible as a determination.** Erasure requires a documented, deliberate act with a destruction record; an accidental key loss is an availability incident. The controller cannot demonstrate the key is gone — there is no escrow inventory, no key-custody log and no second custodian. EDPB reasoning treats "unintelligible" as a *breach-risk* argument, not an erasure mechanism. If the key ever surfaces — inside the unreadable `host/pve-prod-hv01` group, or on the removed NVMe/HDD whose NIST SP 800-88 disposition is still an **OPEN** gate — the position collapses |
| **B** — delete under Art. 5(1)(e) | Storage limitation requires deletion or anonymisation of data no longer needed; unreadable ciphertext serves no purpose and is not anonymised data | **RECOMMENDED DEFAULT.** It is the only position that does not depend on an unprovable claim, and it removes a standing Art. 9 liability |
| **C** — retain pending key recovery | The removed hv01 media is unrecovered; the key may exist on it | **Defensible only as a short, time-boxed hold**, and it inverts the burden: if the key is ever recovered the data becomes readable again and Art. 17 applies in full. Must carry an expiry date, not an open-ended hold |

**⚠ ART. 33 / ART. 34 ASSESSMENT IS OWED AND IS NOT MINE TO MAKE.** Loss of an encryption
key is not, by itself, a personal-data breach: confidentiality is intact where the cipher
is robust (PBS client-side encryption is AES-256-GCM with an autogen 32-byte key, `kdf:null`)
and there is no evidence the key was copied. It **is** an availability incident. Whether it
rises to a notifiable breach depends on whether the loss creates a risk to data subjects'
rights — and because the source was already erased, the residual risk is plausibly low.
**That judgement must be made and signed by the DPO, not asserted by the platform.**

**⚠ A PRIOR QUESTION BLOCKS ALL THREE POSITIONS.** The Register above contains **zero real
entries** — only the example row. So either no erasure request was ever received (and there
is nothing to reconcile against `vm/102`), or requests were received and never logged (a far
worse finding). **This cannot be resolved from the repository** and requires the DPO. Note
that `docs/runbooks/jol-pilot-acceptance-gate.md` gate 0.7 requires "erasure register live",
so an empty register is itself an unmet acceptance gate.

**Status: DETERMINATION OWED — DPO signature required. No backup group was deleted, pruned
or modified in this pass.**

### D-3 — 2026-12-06: `vm/101` (`mcp-prod-lt01`) — SOC 2 CC7.2 evidence loss

`ns/jol-hv01/vm/101` held the **only** copy of `/var/log/jol-mcp/audit.jsonl`, the ADR-004
"every invocation logged" evidence for the MCP tool registry. Per D-1 it is unrecoverable.
This is an **evidence-availability gap under CC7.2**, and period-of-record impact must be
assessed for any attestation covering 2026-08 → 2026-11. It is **not** a confidentiality
breach. `audit.jsonl` also carries a `caller` field that may identify operators, so an
Art. 5(1)(e) question exists for it too — but the controlling issue is control evidence,
not erasure.

### D-4 — 2026-12-21: hv01 / llm full-wipe disposition EXECUTED (operator = sole owner & DPO)

The operator directed complete destruction of `pve-prod-hv01` and `llm-prod-lt01` — source,
the pbs01 custodian's retained copies, **and the physical drives removed** ("it will never
exist again"). Confirmed read-only on pbs01: `ns/jol-hv01/*` and `ns/jol-llm/*` are **absent**;
only `jol-hv02`, `jolarca-hv02`, `jolarca-hv03` remain on `pbs-store`.

- **D-2 resolved:** position **B (delete under Art. 5(1)(e) storage limitation)** was executed
  by the data controller/owner; the open Art. 17 request is now moot (data destroyed).
- **D-3 consequence made permanent:** the SOC 2 **CC7.2** MCP `audit.jsonl` (sole copy in
  `vm/101`) and the **Art. 9** data (`vm/102`) were already undecryptable (D-1); with the drives
  gone they are unrecoverable. Any attestation covering the **2026-08 → 2026-11** MCP period must
  treat that control evidence as a permanent availability gap, not a restorable record.
- Supersedes the **#183** backup-retention hold **for hv01/llm only**. The active planes are
  governed by their own custody (#263 / #264). The pbs01 watchdog `FROZEN_GROUPS` was
  retired-empty the same day citing this disposition, so it no longer false-alerts on intentional
  erasure (regression-tested by `test-pbs01-gate5b.sh` T9).

## Verification (auditor-facing)

- [ ] Every row has a matching application audit entry (timestamp, actor,
      outcome) in the app-tier audit log
- [ ] No row older than 30 days without an execution timestamp or a
      documented Art. 17(3) refusal with legal-counsel sign-off
- [ ] After any PBS restore drill/go-live restore: replay checkbox
      evidenced in the restore log (`evidence/restore-test-*`)

## Change History

| Date | Change | Evidence |
|------|--------|----------|
| 2026-08-23 | Register created (Step 4 D3); policy linked from backup plan | this document |
| 2026-08-23 | Ratified-spec reconciliation: `deleted_at` logical-deletion mechanism + scheduled hard-purge; legal-counsel sign-off required for Art. 17(3) refusals | Step 4 ratified task spec |
| 2026-12-06 | **D-1/D-2/D-3 added — the pbs01 archive key is lost, so all 38 retained snapshots in `ns/jol-hv01` and `ns/jol-llm` are permanently undecryptable, which falsifies the "sole surviving copy" framing in CHANGELOG #183 and the host docs.** Recorded with the six measurements that establish it (single-node cluster, absent `priv/storage` on hv02/hv03, no escrow copy on the custodian, non-serving Vaultwarden, circular host-backup, refused restore). `vm/102` Art. 17 vs Art. 5(1)(e) determination set out as three positions with **B (delete under storage limitation) recommended**, plus an explicit statement that the Art. 33/34 assessment belongs to the DPO. Also recorded: the Register holds **zero real entries**, so a prior question blocks all three positions, and `jol-pilot-acceptance-gate.md` gate 0.7 ("erasure register live") is unmet. `vm/101` CC7.2 evidence loss recorded separately. **No backup group was deleted, pruned or modified** | this document; `docs/servers/{pve-prod-hv01,rag,mcp,her,llm}-prod-lt01.md`; probes 2026-12-06; `docs/servers/pve-prod-hv02.md` 2026-12-01 row; 2026-10-31 negative-encryption drill |
| 2026-12-21 | **D-4 added — hv01/llm full-wipe disposition EXECUTED by the operator (sole owner/DPO):** source, the pbs01 custodian copies (`ns/jol-hv01/vm/{100,101,102}`, `host/pve-prod-hv01`, `ns/jol-llm`) and the physical drives were all destroyed; pbs01 read-back confirms those namespaces are now absent (only `jol-hv02`/`jolarca-hv02`/`jolarca-hv03` remain). D-2 resolved as authorized erasure under Art. 5(1)(e) (position B); D-3 recorded as a **permanent** CC7.2/Art.9 evidence-availability loss (already-undecryptable copies now physically gone). Supersedes the #183 retention hold for hv01/llm only. pbs01 watchdog `FROZEN_GROUPS` retired-empty the same day with this citation (gate 5b) so it stops false-alerting on intentional erasure; regression case T9 added. | operator disposition 2026-12-21; pbs01 `ls /backup-pool/pbs-store/ns/`; `scripts/maintenance/pbs01-health-check.sh` gate 5b; `scripts/maintenance/tests/test-pbs01-gate5b.sh`; issues #183/#189 |
