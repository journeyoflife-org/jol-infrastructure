# pbs01 — Corrected Audit Findings (2026-12-09)

> **Authority**: severities below are the **second-reviewer corrected** set and are
> authoritative. The first-pass auditor graded C-1 and N-3 from an unvalidated
> vantage (see "Premise corrections"). Verbatim table from the reviewer note is
> preserved, with an added **evidence** column pointing at raw reads in `./evidence/`.
>
> **Target**: Proxmox Backup Server `pbs01` (10.10.10.30 / pbs01.jol.lan), PBS 4.2.0.
> **Also reachable**: `ssh pbs01` (workstation alias).

## Corrected scorecard

| ID | Finding | Grade | Status | Evidence |
|----|---------|-------|--------|----------|
| C-1 | VLAN-85 down (nic2 `10.85.85.10` DOWN) | **MEDIUM** | Documented risk-accept path; nic2 DOWN is **by design** | `evidence/*-pbs01.txt` (ip -br addr); `docs/network/vlan-audit-2026-08-29.md` F4 |
| C-3 | EOL hw / BMC 2.33 / legacy BIOS | **CRITICAL** | ProLiant SE1220 (HP P4500 G2 LeftHand); BIOS `R02`; no OOB net | operator pbs01 console dump (dmidecode, ipmitool) |
| C-4 | Physical / OOB unverifiable | **CRITICAL** | rack / cage / access control not evidenced | none — open |
| H-1 | Key custody | **CLOSED** (jolarca-pbs01) | `-rw------- root www-data 256`, sha `f404ace6…`, serving-proven; **OPEN** for church tree (key lost — separate incident) | `evidence/h1-key-custody-20261209T141500Z-hv03.txt` |
| H-2 | Restore test | **CLOSED** (restore) / **OWED** (verify) | 2 drills 2026-12-08 on file; verify job never ran (first sched Jan 1) | `evidence/h2h4n3-h5-...-pbs01.txt` (verify task list empty); `docs/compliance/evidence/hv03-paper-key-serving-proof-20261208.txt` |
| H-3 | No off-site copy | **HIGH** | `sync-job list` + `remote list` empty; in plan via `hv02-offsite-pbs-onboarding.md` + #178 | operator pbs01 console dump |
| H-4 | No MFA | **HIGH** | `user tfa list root@pam` AND `backup-jolarca@pbs` both **empty** = single-factor | `evidence/h2h4n3-h5-...-pbs01.txt` |
| H-5 | hv01 "onboarding" | **WRONG → RETIREMENT** | 27 inert undecryptable snapshots (`ns/jol-hv01/vm/{100,101,102}`), newest 2026-11-04; pending disposal | `evidence/h2h4n3-h5-...-pbs01.txt`; `docs/servers/pve-prod-hv01.md:24` |
| H-6 | GDPR erasure | **HIGH** | no RoPA, no erasure procedure, not DPO-signed | none — open |
| N-1 | Services bound `*` on VLAN 70 | **MEDIUM** | sshd/8007/9100/rpcbind on `0.0.0.0`; nic1 `10.70.70.10` (iSCSI) | operator pbs01 console dump (`ss -tlnp`) |
| N-2 | Snapshots `protected:false` | **HIGH** | immutability absent; defeatable by single-factor root until H-4 closed | operator pbs01 console dump (`protected: false`) |
| N-3 | Cross-tree ACL | **HIGH** | **segregation defect, not least-privilege** — see below | `evidence/h2h4n3-h5-...-pbs01.txt` (acl.cfg) |
| NEW-1 | Tree commingling | **CRITICAL** | marketplace + church share one PBS; propagated `DatastoreAudit` lets the marketplace token enumerate church snapshots → ISO A.8.13 / GDPR Art. 9 | `evidence/h2h4n3-h5-...-pbs01.txt` (acl.cfg L1) |
| NEW-2 | Composite SPOF | **CRITICAL** | single appliance + no off-site + no immutability + one key already lost + single-factor admin | cross-ref H-3/H-4/N-2/H-1 |
| M-4 | GC monitoring | **CLOSED** | last run 2026-12-05 04:30 OK, next 2026-12-12 | operator pbs01 console dump (gc status) |
| M-6 | Size / dedup | **CLOSED** | 76.9 GB disk vs 2.65 TB logical ≈ **34× dedup** | operator pbs01 console dump (`datastore show pbs-store`) |

## Premise corrections (why two first-pass severities were wrong)

1. **C-1 is not a breach.** `docs/network/vlan-audit-2026-08-29.md` records VLAN 85/90
   as **"planned segments, not yet routed"** (gateways `10.85.85.1`/`10.90.90.1` dead,
   no router SVI; finding **F4**: *"add VLAN 85/90 SVIs when the backup/DR segments are
   cabled"*). pbs01 operating on VLAN 10 (mgmt/infra) is the designed state and `nic2`
   being DOWN is expected. Re-graded CRITICAL → MEDIUM (risk-accept or finish segment).
2. **N-3 was under-graded.** `acl.cfg` L1 grants `DatastoreAudit` on `/datastore/pbs-store`
   to `backup-jolarca@pbs,backup-jolarca@pbs!hv03-push,pve-backup@pbs` with **propagate**.
   A marketplace credential therefore enumerates the church (GDPR Art. 9) namespaces and
   vice-versa — an ISO 27001 **A.8.13** segregation defect (cf. `incident-20261022-pbs-token-secret-exposure.md`),
   not a LOW nit. Re-graded LOW → HIGH.

   > **Reviewer note (2026-12-09)**: N-3 has **two halves**. First half (marketplace token +
   > parent + church client whole-store `DatastoreAudit`) narrow **applied 14:27Z** — token
   > grant deliberately retained (see load-bearing caveat). Second half (llm identity
   > `DatastorePowerUser` on the whole store → Backup+Prune on `jol-hv01` AND `jolarca-hv03`)
   > tracked under `changes/CHG-pbs01-acl-narrow-llm.md`, **not applied**. Run 1
   > (`2026-12-09T00:30:05Z OK`) is **PRE-CHANGE** and cannot close the post-narrow gate; only
   > the `2026-12-10T00:30Z` scheduled run proves the post-change push path end-to-end.
   > N-3 stays **OPEN (mitigated, not closed)** until both halves are applied+verified.
>
> **Reviewer note (2026-12-23)**: the llm second half is now **moot by retirement** — `jol-llm-backup@pbs` (+ `!llm-token`) and its whole-store `DatastorePowerUser` no longer exist on pbs01 (re-measured: no `llm` line in `acl.cfg`; `user list` shows no llm identity; host `llm-prod-lt01` retired 2026-12-06). The write (Backup+Prune) commingling half is therefore eliminated **without an ACL change**. **N-3 residual = read/list only** (three-tenant datastore-root `DatastoreAudit` union, widened by Custos #290), which the push-token primitive prevents narrowing; the close stays the **datastore/appliance split** (P0.4 / **#301**).

## Load-bearing caveat governing the fix (read before scripting ACL changes)

A PBS push token **cannot** operate without `Datastore.Audit` on the **whole datastore** —
that is how `jolarca-pbs01` was registered on hv03 (measured 2026-12-08). There is no
namespace-scoped "datastore visible" primitive. Therefore on a **shared datastore** the
`hv03-push` token necessarily sees sibling namespaces. **Consequence: N-3/NEW-1 cannot be
closed by an ACL narrow without breaking the green nightly.** The real remediation is a
**datastore or appliance split** (marketplace tree on its own datastore/PBS). `01-acl-narrow.sh`
does only the safe subset and **fails closed with rollback** if the push is disturbed.
