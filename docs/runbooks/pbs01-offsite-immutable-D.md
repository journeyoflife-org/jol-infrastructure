# Control D (D-1) — Off-site immutable backup via a second pull-based PBS

**Incident:** closes the residual of **#303** (the deleted namespaces were unrecoverable *because* pbs01 was the only appliance). Part of `docs/runbooks/pbs01-recurrence-hardening.md` Control D. Related **#178** (off-site / key-custody ceremony), **#301** (per-controller datastore isolation — must not be recreated at the DR site).

## Why D-1 and the exact property it adds
`protected` (Control B) and prune-gating (Control C) are **API-layer** controls — a `root` filesystem `mv`/`rm` on pbs01 (the actual #303 vector) bypasses them. The only control that survives is a copy **on a different box, under credentials pbs01's root cannot use, that pbs01 cannot reach to delete.** D-1 achieves that with a **second PBS instance that PULLS** from pbs01 (PBS sync is pull-based): compromise or errant deletion on pbs01 has **no path** to the off-site copy.

## Non-negotiables (grounded in prior fleet incidents)
1. **Different physical box AND different premises.** The current `pbs-secure-backup` scaffold default `OFFSITE_ENDPOINT http://10.10.10.30:9000` is the **SAME host as pbs01** → a fake off-site that fails 3-2-1. Do NOT use it. (Object Lock is set only at empty-bucket creation; relocating means recreating, never editing.)
2. **NEW archive encryption key + a NAMED SECOND CUSTODIAN + escrow verified SERVING before the first sync.** The old church key was lost (single custodian, non-serving escrow → 38 permanently-undecryptable snapshots, #189). Any off-site must avoid repeating this: write & seal the key paper FIRST, confirm the escrow channel serves, then create the datastore.
3. **One-way / separate-credential boundary:** pbs02 pulls using a **read-only** principal on pbs01; pbs01 has **no admin/SSH path to pbs02**; pbs02 admin creds are independent.
4. **`remove-vanished = false` on every sync-job** — a deletion on pbs01 MUST NOT propagate to pbs02. This single flag is what turns the #303 vector into a non-event for the DR copy.
5. **Per-controller isolation on pbs02 too (#301):** mirror namespaces + separate keys/principals per tenant; do not re-introduce a datastore-root commingled grant at the DR site.

## Proposed naming / architecture
- Off-site node **`pbs02`** (site B), PBS 4.2.x, own ZFS pool `offsite-pool`, datastore **`pbs-offsite`**.
- Namespaces mirrored: `jol-hv02`, `jolarca-hv02`, `jolarca-hv03`, `custos-hv02` (populated when it has data).
- pbs01-side **read-only** sync principal: `sync-puller@pbs` + token `pbs02-pull` (Datastore.Audit only; **no Backup/Modify/Prune on the source** beyond what a pull needs — verify a pull works with read-only, else grant minimal).
- Network: allow pbs02 → pbs01:8007 (out from pbs02); deny pbs01 → pbs02 management (inbound-only on pbs02).

## Phases (secrets/physical steps are HUMAN; agent-safe steps marked)
### Phase 1 — provision pbs02 [HUMAN: physical install, off-site]
Install PBS 4.2.x on the second box at site B; create `pbs-offsite` datastore on its own pool; set distinct root/admin creds; enforce inbound-only reachability. Do not register pbs01 as able to reach pbs02.

### Phase 2 — read-only pull principal on pbs01 [agent-safe create; token mint HUMAN]
```
# RUNS ON pbs01 (agent-safe: name-referenced, no secret)
proxmox-backup-manager user create sync-puller@pbs
# grant audit only (read of the source namespaces) — no delete/modify
proxmox-backup-manager acl update /datastore/pbs-store DatastoreAudit --auth-id "sync-puller@pbs"
# per-source-namespace read (adjust per ns):
proxmox-backup-manager acl update /datastore/pbs-store/jol-hv02     DatastoreAudit --auth-id "sync-puller@pbs"
# TOKEN MINT = HUMAN, stdout is the secret → 0600 sink, never chat/argv:
# umask 077; proxmox-backup-manager user generate-token sync-puller@pbs pbs02-pull --expire 0 > /root/pbs02-pull.raw; chmod 600 /root/pbs02-pull.raw
```

### Phase 3 — pbs02 datastore with a NEW key + escrow-FIRST [HUMAN: key ceremony]
```
# RUNS ON pbs02 — ONLY after the new key is written to sealed paper with a named second custodian AND the escrow channel is verified SERVING.
proxmox-backup-manager datastore create pbs-offsite /offsite-pool/pbs-offsite --encryption-key <NEW-key-typed-at-prompt, never argv>
```

### Phase 4 — remote + per-namespace PULL sync-jobs [agent-safe config; token value HUMAN-relayed]
```
# RUNS ON pbs02
proxmox-backup-manager remote create pbs01-source --host 10.10.10.30 --auth-id "sync-puller@pbs!pbs02-pull" --password <from-0600-file> --fingerprint <pbs01 TLS fp>
# ONE job per tenant namespace; remove-vanished MUST be false:
proxmox-backup-manager sync-job create sync-jol-hv02   --store pbs-offsite --remote pbs01-source --ns jol-hv02     --schedule "daily" --remove-vanished false
proxmox-backup-manager sync-job create sync-jolarca-hv02 --store pbs-offsite --remote pbs01-source --ns jolarca-hv02 --schedule "daily" --remove-vanished false
proxmox-backup-manager sync-job create sync-jolarca-hv03 --store pbs-offsite --remote pbs01-source --ns jolarca-hv03 --schedule "daily" --remove-vanished false
# custos-hv02 job added once it has data
```
Verify: `sync-job list` shows the jobs; run one; `proxmox-backup-manager datastore-content list pbs-offsite --ns jol-hv02` (or list via GUI) shows copied groups.

### Phase 5 — immutability hardening on pbs02 [agent-safe / human mix]
- **NO prune-job** on pbs02 for the retention window (last-resort copy — do not mirror the 7d/4w/6m aggressive keep; keep longer + monthly/yearly).
- `protected` the synced snapshots (reuse `scripts/pbs01-remediation/07-protect-all.sh` logic against pbs02).
- ZFS safety net: periodic `zfs snapshot -o readonly=on pbs-offsite@dr-<date>` + `zfs hold -t offsite-lock pbs-offsite@dr-<date>` so even pbs02 admin can't destroy the held snapshot (near-WORM). True WORM if the underlying target enforces retention.

### Phase 6 — PROVE (recoverable ≠ proven-protected) [HUMAN + agent-observed]
1. **Restore drill FROM pbs02** of one group per tenant to a scratch VMID; verify content.
2. **Negative-encryption gate**: move pbs02's new key aside → restore MUST be refused.
3. **Delete-during-retention DENIED**: attempt `snapshot forget`/destroy on a protected/held off-site snapshot → refused. This is the direct test that the #303 vector is closed.
4. Promote outputs to `docs/compliance/evidence/pbs02-offsite-*` with a signed record.

## RPO / retention
Nightly sync after the pbs01 vzdump windows (04:00/04:10 on hv02, 00:30Z on hv03). Off-site retention ≥ the compliance period (recommend monthly/yearly, no short daily churn). Target RPO ≤ 24 h; document achieved tier (off-host vs off-site) explicitly — off-site closes the site-loss gap.

## Isolation (#301) & cost
Per-tenant subpath + separate key + separate sync principal per controller on pbs02; do not point all tenants at one admin or recreate the datastore-root Audit union at DR. Live footprint today is tiny (~11 MB deduped) — bandwidth/capacity are non-issues; the binding costs are the second box/site and the key-custody ceremony.

## Operator decisions still required (cannot be agent-chosen)
- The **physical site / box** for pbs02 (EU, Art. 9 + PCI-appropriate).
- The **named second custodian** for the new key.
- **Retention period** and RPO commitment.
- Whether D-1 also becomes the destination for the workstation tfstate/estate off-site tier (#185).

## Rollback / failure modes
Revoke `sync-puller@pbs` token on pbs01 to sever the pull; pbs02 is independent, nothing on pbs01 changes. If a sync fails, `sync-job list`/task log on pbs02 shows it; source is unaffected (read-only). Never enable `remove-vanished` — re-enabling it re-opens the deletion-propagation path.
