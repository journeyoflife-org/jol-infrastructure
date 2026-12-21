# hv02 ViaVitae + Custos PBS backup planes — build & guardrails

Status: **DRAFT — NOT EXECUTED.** Provisions two more key-isolated, namespace-scoped backup targets on
`pve-prod-hv02` so guests **304–306 (ViaVitae)** and **307–311 (Custos-Arcae)** stop being
"born unprotected" (CHG-hv02-coresidency-214 D-1). Mirrors the **proven** marketplace procedure
[`jolarca-hv02-pbs-plane.md`](jolarca-hv02-pbs-plane.md) (issue #263) verbatim so the same three
defects are not re-tripped.

> **This provisions planes only.** It places no guest, backs up no real data, and is **not** an
> approval of co-residency. Custos segregation (VLAN-43) and the signed risk acceptances remain owed.

## Names per tenant (authority: `docs/architecture/hv02-tenant-placement-layout.md` §namespace matrix)

| Field | ViaVitae | Custos-Arcae |
|-------|----------|--------------|
| pbs01 principal | `hv02-vv@pbs` | `hv02-ca@pbs` |
| token id | `hv02-push` → `hv02-vv@pbs!hv02-push` | `hv02-push` → `hv02-ca@pbs!hv02-push` |
| namespace | `ns/viavitae-hv02` | `ns/ca-hv02` |
| PVE storage id | `viavitae-pbs01` | `ca-pbs01` |
| archive key file | `viavitae-hv02.key` | `ca-hv02.key` |
| vzdump job / VMIDs | `viavitae-hv02-nightly` / `304,305,306` | `ca-hv02-nightly` / `307,308,309,310,311` |
| custody register home | `viavitae-infrastructure` `security/key-custody.md` | `custos-arcae-control` (its own repo) |

Shared ground truth (same appliance as the church + marketplace planes): datastore `pbs-store` @
`10.10.10.30:8007`; TLS pin `4B:93:A9:7E:0B:9A:89:EE:1A:9F:64:2C:40:E1:8F:3A:4A:91:92:D4:29:ED:F5:A6:1B:1D:B3:26:E6:4C:54:92`; PVE node name **`pve-prod-hv02`** (never the `hv02` alias).

## Non-negotiables (carried from the marketplace build)

- **Escrow BEFORE the first backup** — the archive key on sealed paper + its negative-encryption gate
  passed before any snapshot is trusted.
- **No secret in argv / history / chat / transcript** — token minted to a `0600` file via file-relay;
  storage create runs with **stdout suppressed**.
- **Narrow ACL by principal NAME**, scoped to the namespace — never `DatastorePowerUser` on the whole
  `pbs-store` (the H-1 commingling defect).
- **NEVER read `storage.cfg` / `pvesh get /storage/<id>`** on a node with a pbs storage — the client-side
  key is inline there. Verify via `pvesm status` / `ls -l /etc/pve/priv/storage/<id>.{enc,pw}` /
  `pvesh get /storage` (the LIST omits keys).

## Part A — pbs01 (RUNS ON: `ssh pbs01` from the workstation; BatchMode proven)

Do this block **once per tenant** (`VV|CA` = `viavitae|ca`, principal = `hv02-vv@pbs` / `hv02-ca@pbs`):

```bash
proxmox-backup-manager user create hv02-vv@pbs            # --enable defaults true; NO --enabled
umask 077
proxmox-backup-manager user generate-token hv02-vv@pbs hv02-push --expire 0 \
  | sed -e 's/^Result: //' | sed -n 's/.*"value"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' \
  > /root/hv02-vv.token                                   # 37 B; value never printed
proxmox-backup-manager user list-tokens hv02-vv@pbs       # confirm by fingerprint, not value
install -d -o backup -g backup -m 750 /backup-pool/pbs-store/ns/viavitae-hv02
```

### A4 — union ACL (two separate calls; the comma list is rejected)

```bash
proxmox-backup-manager acl update /datastore/pbs-store             DatastoreAudit     --auth-id "hv02-vv@pbs!hv02-push"
proxmox-backup-manager acl update /datastore/pbs-store             DatastoreAudit     --auth-id "hv02-vv@pbs"
proxmox-backup-manager acl update /datastore/pbs-store/viavitae-hv02 DatastorePowerUser --auth-id "hv02-vv@pbs!hv02-push"
proxmox-backup-manager acl update /datastore/pbs-store/viavitae-hv02 DatastorePowerUser --auth-id "hv02-vv@pbs"
grep -i hv02-vv /etc/proxmox-backup/acl.cfg     # one union line per path; NO other-namespace rows
```

Prove the credential **from hv02** (secrets via env, never printed):
```bash
PBS_PASSWORD="$(cat /root/hv02-vv.token)" PBS_FINGERPRINT="$FP" \
  proxmox-backup-client list --repository "hv02-vv@pbs!hv02-push@10.10.10.30:pbs-store"
# rc=0 + EMPTY = success; "missing Datastore.Audit" = A4 not merged yet
```

## Part B — hv02 storage (RUNS ON: `ssh hv02 'bash -s'`; file-relay, stdout suppressed)

Relay the token pbs01→hv02 with `scp -3` (source `.token` shredded after). Then, per tenant:

```bash
umask 077
proxmox-backup-client key create /root/viavitae-hv02.key --kdf none >/dev/null 2>&1
pvesh create /storage --storage viavitae-pbs01 --type pbs \
  --server 10.10.10.30 --datastore pbs-store \
  --username "hv02-vv@pbs!hv02-push" --password "$(cat /root/hv02-vv.token)" \
  --namespace viavitae-hv02 --fingerprint "$FP" --content backup \
  --encryption-key "$(cat /root/viavitae-hv02.key)" \
  --nodes pve-prod-hv02 >/dev/null 2>&1          # REAL node name; suppress (echoes nested key)
pvesm status | grep viavitae-pbs01               # expect: pbs active … 2.1 TiB
```

## Part C — escrow (PHYSICAL, operator) then shred

Transcribe the 44-char base64 `data` + fingerprint of each `<ns>.key` to sealed paper, add a
**key-custody register row in that tenant's OWN repo** (`viavitae-infrastructure` /
`custos-arcae-control` — NOT jol-infrastructure, AGENTS §0.2), then shred the loose copies (the
operational `.enc` persists, so backups are unaffected):
```bash
shred -u /root/viavitae-hv02.key /root/hv02-vv.token
```

## Part D — vzdump jobs (stagger off the existing 04:00 church / 04:10 marketplace slots)

```bash
# RUNS ON: ssh hv02
cp -p /etc/pve/jobs.cfg /root/jobs.cfg.bak.$(date +%Y%m%dT%H%M%SZ)
pvesh create /cluster/backup --id viavitae-hv02-nightly --storage viavitae-pbs01 \
  --vmid 304,305,306 --schedule '04:20' --mode snapshot --enabled 1 \
  --prune-backups keep-daily=7,keep-weekly=4,keep-monthly=6 --repeat-missed 1
pvesh create /cluster/backup --id ca-hv02-nightly --storage ca-pbs01 \
  --vmid 307,308,309,310,311 --schedule '04:30' --mode snapshot --enabled 1 \
  --prune-backups keep-daily=7,keep-weekly=4,keep-monthly=6 --repeat-missed 1
```
**Append each new guest VMID to its tenant job in the SAME change as its clone** (else born-unprotected).
**Never dump another tenant's VMIDs into a namespace** — AGENTS §0.2 / ISO A.8.13 commingling.

## Part E — restore drill + negative-encryption gate (per plane)

Same procedure proven for the marketplace trio (2026-12-21T23:51Z): `qmrestore <volid> 399 --storage
vmdata --unique 1 --start 0` for each VMID (volid verbatim from `pvesm list <storage> --content backup`
— namespace is a storage option, never in the volid), destroy `--purge`, then move the `.enc` aside and
confirm the restore is **REFUSED** ("no encryption key file found"). Judge refusal by error text, not rc.

## Caveats specific to these tenants

- **Custos 310 = `ca-prod-vault01`** — a Vault control guest. Backing it up is fine, but the custody
  self-reference (the Vault guarding keys on the same node it protects) is unresolved; do not load real
  secrets into it until that + VLAN-43 + signed acceptance close.
- **Custos 307–311 are on VLAN 40** (VLAN-43 not carved) — backup is orthogonal to L2 segregation; both
  gates are owed independently.
- **Appliance/off-site**: all four planes share the single pbs01 box (2 copies / 1 site) — same-site DR
  gap (#178) unchanged.
- **vmdata `encryption=off`** on hv02 — a separate ZFS decision, distinct from these archive keys.

## Still-open after this runbook is executed
Signed risk acceptances (RSK-017 marketplace; ViaVitae DPIA/controller; Custos acceptance), ADR-011
reconciliation, #174 VMID amendment (314 outside 300–313), tenant SSH pubkeys (D-4), VLAN-43 carve,
machine-id/hostname proof on first boot, and the church trio's scheduled 04:00 OK runs.
