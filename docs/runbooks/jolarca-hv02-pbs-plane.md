# jolarca-hv02 marketplace PBS backup plane — build & guardrails

Status: **Executed & active 2026-12-20/21** (issue #263). Records the *working* procedure and the
three defects that cost time, so the church plane (#178) and any future tenant reuse it directly.

Scope: a **key-isolated, namespace-scoped** backup target for the JolArca tenant proposed on
`pve-prod-hv02`. This provisions the plane only — it places no guest and backs up no data. It is a
**precondition** for RSK-017's controls, never an approval of co-residency.

## Ground truth values

| Field | Value |
|-------|-------|
| pbs01 principal | `backup-jolarcahv02@pbs` (enabled, no expiry, no password) |
| token id | `hv02-push` → auth-id `backup-jolarcahv02@pbs!hv02-push` |
| namespace | `ns/jolarca-hv02` (dir `/backup-pool/pbs-store/ns/jolarca-hv02`) |
| datastore / server | `pbs-store` @ `10.10.10.30:8007` |
| TLS pin (public) | `4B:93:A9:7E:0B:9A:89:EE:1A:9F:64:2C:40:E1:8F:3A:4A:91:92:D4:29:ED:F5:A6:1B:1D:B3:26:E6:4C:54:92` |
| PVE storage id | `jolarca-pbs01`, **`nodes pve-prod-hv02`** (the real node name, NOT `hv02`) |

## Non-negotiables

- **Escrow BEFORE the first backup.** The archive key must be on sealed paper and its
  negative-encryption gate passed before any snapshot is trusted.
- **No secret in argv / history / chat / transcript.** The token is minted to a `0600` file via
  file-relay; the storage create runs with **stdout suppressed**.
- **Narrow ACL by principal NAME**, scoped to the namespace — never `DatastorePowerUser` propagated
  on the whole `pbs-store` (the H-1 commingling defect).
- **NEVER read `storage.cfg` / `pvesh get /storage/<id>` on a node with a pbs storage** — the
  client-side encryption key is stored **inline** in `storage.cfg` and such a read leaks it. Verify
  only via `pvesm status`, `ls -l /etc/pve/priv/storage/<id>.{enc,pw}`, or the non-secret
  `/nodes/<node>/storage/<id>/status`. (`pvesh get /storage` — the LIST — is safe: it omits keys.)

## Part A — pbs01 (RUNS ON: `ssh pbs01` from the workstation; BatchMode proven rc=0)

```bash
proxmox-backup-manager user create backup-jolarcahv02@pbs            # --enable defaults true; NO --enabled
umask 077
proxmox-backup-manager user generate-token backup-jolarcahv02@pbs hv02-push --expire 0 \
  | sed -e 's/^Result: //' | sed -n 's/.*"value"[[:space:]]*:[[:space:]]*"\([^"]*\)".*/\1/p' \
  > /root/hv02-push.token                                            # 37 B; value never printed
proxmox-backup-manager user list-tokens backup-jolarcahv02@pbs       # confirm (fingerprint, not value)
install -d -o backup -g backup -m 750 /backup-pool/pbs-store/ns/jolarca-hv02
```

### A4 — ACL: the union trap (this cost the most)

Granting only the **token** auth-id authenticates but returns
`permission check failed - missing Datastore.Audit|Datastore.Backup`. The `--auth-id "user,user!token"`
**comma list is rejected** (`no such API token` — single principal only). The working move is **two
separate `acl update` calls**; the second **merges** the user into the token's line → union row
`user@pbs,user@pbs!token`:

```bash
proxmox-backup-manager acl update /datastore/pbs-store            DatastoreAudit     --auth-id "backup-jolarcahv02@pbs!hv02-push"
proxmox-backup-manager acl update /datastore/pbs-store            DatastoreAudit     --auth-id "backup-jolarcahv02@pbs"
proxmox-backup-manager acl update /datastore/pbs-store/jolarca-hv02 DatastorePowerUser --auth-id "backup-jolarcahv02@pbs!hv02-push"
proxmox-backup-manager acl update /datastore/pbs-store/jolarca-hv02 DatastorePowerUser --auth-id "backup-jolarcahv02@pbs"
grep -i jolarcahv02 /etc/proxmox-backup/acl.cfg          # one union line per path; no other-ns rows
```

Prove the credential end-to-end **from hv02** (secrets via env, never printed):
```bash
PBS_PASSWORD="$(cat /root/hv02-push.token)" PBS_FINGERPRINT="$FP" \
  proxmox-backup-client list --repository "backup-jolarcahv02@pbs!hv02-push@10.10.10.30:pbs-store"
# rc=0 and EMPTY output = success (no snapshots yet); "missing Datastore.Audit" = A4 not merged yet
```

## Part B — hv02 storage (RUNS ON: `ssh hv02 'bash -s'`; file-relay, stdout suppressed)

The earlier "must use the GUI" conclusion was **wrong**. The storage read `disabled / active 0` purely
because `--nodes` was set to the SSH alias **`hv02`** instead of the PVE node name **`pve-prod-hv02`**;
scoped to a nonexistent node it was never activated. With the correct name it goes **active** on create:

```bash
umask 077
proxmox-backup-client key create /root/jolarca-hv02.key --kdf none >/dev/null 2>&1
pvesh create /storage --storage jolarca-pbs01 --type pbs \
  --server 10.10.10.30 --datastore pbs-store \
  --username "backup-jolarcahv02@pbs!hv02-push" --password "$(cat /root/hv02-push.token)" \
  --namespace jolarca-hv02 --fingerprint "$FP" --content backup \
  --encryption-key "$(cat /root/jolarca-hv02.key)" \
  --nodes pve-prod-hv02 >/dev/null 2>&1                          # suppress: echoes nested key
pvesm status | grep jolarca-pbs01                                # expect: pbs active … 2.1 TiB
```

Note `--enabled` is **not** a settable `pvesh set`/`pvesm set` option and `pvesm add pbs … --encryption-key`
errors `rc=2`; neither matters once `--nodes` uses the real name.

## Part C — escrow (PHYSICAL, operator) then shred

Transcribe the 44-char base64 `data` field + fingerprint of `/root/jolarca-hv02.key` to sealed paper,
add a **key-custody register row** (see below), then shred the loose copies — the operational `.enc`
remains, so current backups are unaffected:
```bash
shred -u /root/jolarca-hv02.key /root/hv02-push.token
```

## Part D — vzdump job (**DEFERRED — no `ja-prod-*` VMIDs yet**)

```bash
pvesh create /cluster/backup --id jolarca-hv02-nightly --storage jolarca-pbs01 \
  --schedule '02:45' --vmid <ja-trio> --mode snapshot \
  --prune-backups keep-daily=7,keep-weekly=4,keep-monthly=6 --repeat-missed 1
```
**Append each new guest VMID to the job in the SAME change as its clone** (else born-unprotected).
Never dump church 301–303 into `ns/jolarca-hv02` — AGENTS §0.2 commingling.

## Part E — restore drill (**DEFERRED to first real archive**)

`qmrestore` to a ratified scratch VMID, delete every `net*` before boot, verify boot + a synthetic
file, then the **negative-encryption gate** (`.enc` aside → restore REFUSED). The ratified image ships
no guest agent → archives are **crash-consistent**; do not assume fs-freeze.

## Custody register (DONE — landed in jolarca-infrastructure#78)

The single-paper-copy posture for a pre-launch JolArca tenant is carried as a **key-custody register
row** in `jolarca-infrastructure` `security/key-custody.md` (added **2026-12-21** via PR **#78**,
squash-merged to `origin/main 57afd02`), naming the single-custodian risk + its upgrade trigger/expiry
(first real data, second tenant VM, hardware fault, SLA) — the #185-style clause, mirroring the
`jolarca-hv03` row. **Routing correction:** the *key-custody register* lives in `jolarca-infrastructure`
(operational), while the co-residency **risk acceptance RSK-017** lives in `jolarca-compliance` — both
marketplace-tree (AGENTS §0.2), different repos. Earlier drafts of this runbook mis-named the former as
`jolarca-compliance`.

## Still-open gap this does NOT close

- **Appliance split / off-site**: marketplace backups share the pbs01 box with church namespaces
  (2 copies / 1 site). Physical second-site remains open (#178 same-site DR).
- **vmdata pool encryption** on hv02 is `off` — a separate ZFS dataset decision (create-time only,
  do not provision unencrypted); distinct from this archive key.
