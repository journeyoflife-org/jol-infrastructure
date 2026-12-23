# pbs01 Remediation Plan (2026-12-09)

> **Closure rule (added 2026-12-09T14:30Z)**: **P0 cannot be declared closed until ALL of:**
> (a) the **2026-12-10T00:30:0xZ scheduled** nightly is captured OK on hv03 (`CAPTURE_RUN2.md`);
> (b) `CHG-pbs01-acl-narrow-llm` is verified with its own post-change backup; and
> (c) `06` protect is applied and read back. Run 1 (2026-12-09T00:30:05Z, PRE-CHANGE), a
> content-list, or a forced backup each close NONE of these.

## P0 gate status (live)
| Rail | Gate | State | Evidence / owner |
|------|------|-------|------------------|
| P0-rail1 | post-narrow **scheduled** nightly OK | **OWED** — awaiting 2026-12-10T00:30Z | [[TBD]]; `evidence/CAPTURE_RUN2.md` |
| P0-rail2 | ACL narrow applied correctly | **DONE** 2026-12-09T14:27:57Z | `p0-01-diff.txt` (one line, token preserved); DO NOT re-touch |
| P0-rail3 | `06` protect applied | **BLOCKED** — needs human `proxmox-backup-client login` on pbs01 | owner: human; `runbooks/06-PROTECT-PREREQ.md` |
| P0-rail4 | llm half narrowed + verified | **CLOSED (moot) 2026-12-23** — `jol-llm-backup@pbs` + its whole-store `DatastorePowerUser` removed on llm host retirement; no `llm` line in acl.cfg, no `llm` user (re-measured). Narrow must NOT be run | evidence #301; live `/etc/proxmox-backup/acl.cfg` |

## Interim token-path proof (NOT rail1)
Listing `jolarca-pbs01` content **as the token** returned both archives after the narrow
(`p0-pushproof.txt`) — proves the token can still read, NOT that the scheduler+token push chain
works. Strong corroboration only.

> Owner column `[[TBD]]` where a human must assign. Target dates are proposed, not committed.
> Every mutating line maps to a script in `scripts/pbs01-remediation/` and a ticket in `changes/`.
> Sequencing rule: **no GO until the human signs the relevant ticket**; scripts are DRY_RUN by default.

## P0 — this week (highest risk-reduction per unit of change)

| # | Action | Finding | Script / Ticket | Owner | Target | Judgement |
|---|--------|---------|-----------------|-------|--------|-----------|
| P0.1 | Enable MFA on `root@pam` + `backup-jolarca@pbs`; rotate `hv03-push` | H-4 | manual `CHG-pbs01-h4-mfa` | [[TBD]] | 2026-12-12 | **Must precede** N-2 protect — protection is moot while admin is single-factor |
| P0.2 | Snapshot `protect` on keep-weekly/monthly `vm/210` groups (exclude `green-try`) | N-2 | `06-protect-snapshots.sh` / `CHG-pbs01-protect-snapshots` | [[TBD]] | 2026-12-12 | Defense-in-depth only; true immutability = #178 off-site |
| P0.3 | Safe ACL narrow (parents + church client only; **do NOT strip the token's datastore audit**) | N-3 | `01-acl-narrow.sh` / `CHG-pbs01-acl-narrow` | [[TBD]] | 2026-12-14 | **Fails closed**: re-grants + aborts if the push test breaks |
| P0.4 | File the datastore/appliance **split decision** (the only real N-3/NEW-1 close) | NEW-1 | `DPIA_STUB.md` | [[DPO]] | 2026-12-31 | Architectural; blocked on DPIA determination |

## P1 — within 2 weeks

| # | Action | Finding | Script / Ticket | Owner | Target |
|---|--------|---------|-----------------|-------|--------|
| P1.1 | Disable `rpcbind` on PBS | N-1 | `03-disable-rpcbind.sh` / `CHG-pbs01-rpcbind` | [[TBD]] | 2026-12-16 |
| P1.2 | Manual `verify pbs-store` now (evidence before Jan 1) | H-2 | `05-manual-verify.sh` / `CHG-pbs01-manual-verify` | [[TBD]] | 2026-12-15 |
| P1.3 | Revoke `pve-backup@pbs` PowerUser on dead `jol-hv01` + whole-store audit (access only, never data) | H-5 | `02-revoke-stale-hv01.sh` / `CHG-pbs01-revoke-stale-hv01` | [[TBD]] | 2026-12-18 |
| P1.4 | Firewall-bind sshd/8007/9100 off VLAN 70 (REVIEW ARTIFACT — never auto-applied) | N-1 | `04-firewall-bind-vlan70.sh` (print-only) | [[TBD]] | 2026-12-20 |
| P1.5 | Prometheus scrape target + journald cap + SIEM ship + 4 alert rules | C-2 | (out of this scaffold) | [[TBD]] | 2026-12-22 |

## P2 — before SOC 2 / ISO readiness statement

| # | Action | Finding | Owner | Target |
|---|--------|---------|-------|--------|
| P2.1 | Sign Risk Acceptance (C-3/C-4) + physical/OOB evidence + dated refresh plan | C-3,C-4 | [[TBD]] | 2027-01-15 |
| P2.2 | Off-site second copy w/ object lock; weekly sync-job | H-3,#178 | [[TBD]] | 2027-01-31 |
| P2.3 | GDPR erasure procedure + Art. 30 RoPA, DPO-signed | H-6 | [[DPO]] | 2027-01-31 |
| P2.4 | `jol-hv01` disposal decision (retention vs deletion record) | H-5 | [[TBD]] | 2027-01-31 |

## Explicitly OUT of scope for automation (human-only)
- Deleting anything under `ns/jol-hv01/` (27 inert snapshots) — disposal is a human/DPO call.
- Any touch of `/etc/pve/priv/storage/*` on hv03 (serving-proven key).
- root@pam password (MFA is additive; no password change scripted).
- The `04` firewall ruleset is generated for **review**, never applied by the agent.

## Verification gate that governs P0.3
`01-acl-narrow.sh` MUST, in the same run: snapshot `acl.cfg`, apply the safe subset, then run a
**real `proxmox-backup-client backup` test push** as `hv03-push`; on any failure it re-grants the
original ACLs and exits non-zero. Closure requires the **next scheduled nightly** (`2026-12-10T00:30Z`)
to report OK — an ACL read-back alone is NOT success.
