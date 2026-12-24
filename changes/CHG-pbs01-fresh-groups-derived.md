# Change Record — FRESH_GROUPS derived from archived presence

**Change ID**: JOL-PBS01-FRESHDERIVE-20261224-01
**Date**: 2026-12-24
**Host**: pbs01 (Proxmox Backup Server custodian)
**Component**: `scripts/maintenance/pbs01-health-check.sh`, gate 5 / 5c / new 5d
**Depends on**: JOL PR #312 / `changes/CHG-pbs01-fresh-groups-jolarca-hv02.md`
**Author**: automation session on the owner's instruction
**Review**: requires a non-author approval (four-eyes, `change-record-dual-account-four-eyes-20260916.md`)

---

## 1. Problem

PR #312 closed a ~68-hour unanswered CRITICAL by adding three groups to a hand-maintained list.
That fixed an instance, not the class. The list is one `FRESH_GROUPS="ns/... ns/..."` line that a
human must remember to edit **every time a guest is added to a vzdump job**, and nothing reconciles
it against reality. Its own inline comment instructed the operator to *"Re-derive the list from
`ls /backup-pool/pbs-store/ns/<ns>/vm/` when a plane gains/loses guests"* — an instruction that was
not followed for `jolarca-hv02`, which is precisely how the alert was born.

The failure is silent by construction: an omitted group raises an alert **once**, and then stays
omitted with no further signal if the alert is not triaged.

## 2. Decision

**Derive membership automatically; keep the verdict manual and unchanged.**

`FRESH_GROUPS` defaults to `derive_fresh_groups()`, which enumerates archived groups under the
**declared producer namespaces** (`PRODUCER_NAMESPACES`, 3 stable entries) instead of naming each
guest. The hand-maintained surface shrinks from **one row per guest (14 and growing)** to
**one row per producer plane (3)**.

## 3. Why presence and not recency, and not the job set

This is the whole design and both edges had to be refused:

| Rejected source | Why |
| --- | --- |
**Snapshot recency** | Gate 5 asserts "newest snapshot < `RPO_MAX_HOURS`". Deriving membership from that same age test makes a producer that *stopped* writing simply leave `FRESH_GROUPS`, and the gate goes quiet. Circular: the assertion would delete its own subject. **Presence is the trigger; arrival time stays the verdict.**
**The live vzdump job set** | The literal request's ideal source, and **unreachable from this host**. Measured 2026-12-24: `ssh root@hv01…hv02 /etc/pve/jobs.cfg` returns **rc=255**; `/etc/proxmox-backup/remote.cfg` **absent**; `/etc/proxmox-backup/sync_job` **absent**. The dataflow is push-only, node → pbs01. Reading `jobs.cfg` needs a new credential plus a node-side publisher — a different change class, and one that would hand pbs01 inbound access to Proxmox hosts it is not supposed to reach.

Archived presence under a declared namespace is therefore the strongest intent signal obtainable
**on this host, with existing access**, while leaving gate 5 meaningful.

## 4. The regression this introduces, and its mitigation

Derivation has an inverse failure: if a plane's jobs are removed **and** retention later prunes its
last snapshot, the group vanishes from the store, drops out of the derived list, and **nothing
fires**. The old static list would have kept alerting `backup group X is absent`.

Mitigated by **gate 5d**: every namespace in `PRODUCER_NAMESPACES` must still have at least one
archived group, else CRITICAL. Asserting per *plane* rather than per *guest* is what makes it
maintenance-free — a plane is created and destroyed rarely, guests constantly.

Secondary enrichment: each derived group's `owner` file is checked against `token.shadow`; a group
attributed to a principal with no live credential is a **WARN**, because archived data legitimately
outlives a revoked token.

## 5. Verification executed 2026-12-24

**Equivalence against the real datastore** (the acceptance condition):

```
hand-maintained groups on origin/main : 14
groups derived from /backup-pool/pbs-store: 14
diff -u hand derived                  : (no output) → IDENTICAL
only-in-hand (coverage LOST)          : 0
only-in-derived (spurious additions)  : 0
```

**Full patched script run on pbs01** (`LOG_DIR=/tmp/pbs-proof-log`, nothing deployed, temp files removed):

```
rc=0   CRITICAL records=0   HEALTH CHECK COMPLETE=1
gate 5: FRESH_GROUPS derived from /backup-pool/pbs-store over namespaces [jol-hv02 jolarca-hv02 jolarca-hv03]
gate 5d: namespace jol-hv02 -> 3 archived group(s) under assertion
gate 5d: namespace jolarca-hv02 -> 3 archived group(s) under assertion
gate 5d: namespace jolarca-hv03 -> 8 archived group(s) under assertion
token attribution warnings: 0
```

**Fixtures**: `test-pbs01-gate5b.sh` **ALL FIXTURE CHECKS PASSED** (T1-T10, no regression);
new `test-pbs01-fresh-derivation.sh` **ALL DERIVATION FIXTURE CHECKS PASSED** (D1-D7), including the
positive control D3b proving the erasure filter changes the outcome rather than the tree being empty.
`bash -n` clean.

## 6. Behaviour change to expect

- A guest added to a vzdump job is monitored **from its first snapshot onward**, with no edit here.
- A guest added to a job whose **first backup has not yet landed** is *not* covered — presence-based
  derivation cannot see what has not arrived. Declare it in `FRESH_EXTRA_GROUPS` until it lands; the
  entry is temporary and self-clearing, unlike the old permanent list.
- A **new tenant namespace** is not silently adopted. It appears in no producer list, so gate 5c
  raises `present … but appears in NEITHER …`, which is the intended triage prompt: add the namespace
  to `PRODUCER_NAMESPACES`, or retire the group via the erasure log.
- Gate 5c keeps its exact wording and meaning; it simply can no longer be defeated by forgetting a
  per-guest row.

## 7. Rollback

```bash
# RUNS ON pbs01 — restore the pre-change watchdog (== state before PR #312 for gate 5)
ssh pbs01 'cp -a /root/jol-pbs01-health-check.sh.bak.20261224T204728Z \
              /usr/local/bin/jol-pbs01-health-check.sh && chmod 0750 /usr/local/bin/jol-pbs01-health-check.sh'
```
Or, without redeploying, set `FRESH_DERIVE=0` and supply `FRESH_GROUPS` explicitly — the derived
path is fully bypassed and the prior static semantics return.

## 8. Not in scope

- Node-side publication of `/etc/pve/jobs.cfg`, and any credential that would let pbs01 reach a
  Proxmox host. Both cross ADR-0005 §2 tenant-isolation boundaries and need their own record.
- `RPO_MAX_HOURS` tuning, prune/verify schedules, retention policy, and the `ns/jolarca-hv03` sync
  outage recorded in `CHG-20261221-pbs01-jolarca-hv03-sync-outage.md`.
- Deploying to pbs01: that is a separate, post-merge step with its own read-back.
