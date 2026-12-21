# hv02 tenant-guest provisioning — DRAFT runbook (joint 4 of the tenant wave)

- **Status**: **DRAFT — DO NOT RUN.** Every block below is executable **only after** the §0 gates pass. No command here has been run against the node.
- **Purpose**: provision the 5 new guests that complete the 14-VM target (2 Custos + 3 JolArca), correctly named/VLAN'd/protected, off the ratified templates.
- **Host**: pve-prod-hv02 (10.60.60.21). **Source templates**: `9000` (`tpl-ubuntu2404-20261017`, no guest agent) / `9003` (`…-20261017-agent`, has agent). Existing guest sizing reference: mcp 2c/4G/20G, rag 4–6c/8–20G/60–80G, hermes 2c/4G/20G.
- **Refs**: `changes/CHG-hv02-tenant-wave-5vm-20261221.md` (gates), `changes/CHG-hv02-adr004-tenant-vlan.md` (VLAN 41), `changes/CHG-hv02-coresidency-214.md` (D-4 identity), `docs/architecture/hv02-tenant-placement-layout.md`.

## 0. Hard preconditions (ALL must be true before the first `qm clone`)

1. #174 amended: a **marketplace block** and a **Custos block** exist on hv02 (NOT church 300–313); fresh `qm list` census from prox01 (10.60.60.10) + hv01 captured into #174 proving the chosen IDs are fleet-unique.
2. JolArca: signed `jol-compliance` risk acceptance + ADR-011 reconciled + a `jolarca-hv02` vzdump job present.
3. Custos: **VLAN 43 carved** (CHG-hv02-adr004-style joints 1–3 for vid 43: host `bridge-vids`, N2048 `Gi1/0/8` trunk, RB5009 SVI `10.43.43.1/24` + inter-VLAN deny + WAN deny) **and** a `ca-hv02` PBS namespace + key + vzdump job. If 43 is not carved, Custos guests cannot be placed segregated → stop.
4. `vault01` custody decision recorded (off-hv02, or a signed self-reference acceptance).
5. §0.3 per guest: `qm snapshot` is not applicable to a template, but take `/etc/pve` preserve + `.bak` of any file edited; append the guest to its backup job **in the same change**.

## 1. Pre-flight read (RUNS ON: workstation → `ssh hv02`, READ-ONLY)

```bash
ssh hv02 'set +e
  pvesh get /nodes/pve-prod-hv02/qemu --output-format json | jq -r ".[]|\"\(.vmid) \(.name)\""   # VMID collision check
  bridge vlan show dev nic1 | tr -s " "                                                            # confirm target vid present (41 for ja; 43 must appear for ca)
  ip netns 2>/dev/null; for v in 310 311 <ja-ids>; do qm status $v >/dev/null 2>&1 && echo "$v EXISTS"; done
'
```

Free-IP check (RUNS ON: **mikrotik**, before assigning any address):

```routeros
# on RB5009 — verify the candidate address has no ARP entry / lease in the tenant VLAN
/ip arp print where address=10.41.41.<x>
/ip dhcp-server lease print where address=10.41.41.<x>
```

## 2. JolArca trio (VLAN 41) — clone → re-sysprep identity → tag

RUNS ON: **pve-prod-hv02 (root)**. `<ID>` = the #174-amended marketplace VMID (NOT 312–314). Sizing/`ip=<addr>` filled by operator.

```bash
# per guest (example: MCP). Repeat for rag (bigger disk) and hermes.
qm clone 9000 <ID> --name lt-vilnius-01-ja-prod-mcp01 --full --storage vmdata
# STRIP inherited church identity (D-4) — tenant-owned user + key, never jol-admin:
qm set <ID> --ciuser ja-admin --sshkeys /root/jolarca-admin.pub
# place on the marketplace VLAN with an explicit tag (omitting tag => native VLAN 1 => black-hole):
qm set <ID> --net0 virtio,bridge=vmbr1,tag=41
qm set <ID> --ipconfig0 ip=10.41.41.<x>/24,gw=10.41.41.1
qm set <ID> --onboot 0        # keep stopped until real-data authorisation
```

Then **append `<ID>` to the `jolarca-hv02` vzdump job in the same change** (else born unprotected):

```bash
# RUNS ON: pve-prod-hv02 — read-modify-write the job vmid list
pvesh get /cluster/backup/jolarca-hv02-nightly --output-format json   # confirm current vmid set
# edit jobs.cfg (leading-TAB option lines) or pvesh set to add <ID>
```

## 3. Custos `vault01` (310) + `t01` (311) — requires VLAN 43 carved first

RUNS ON: **pve-prod-hv02 (root)**. Names already use the correct `ca-prod` prefix.

```bash
qm clone 9000 310 --name lt-vilnius-01-ca-prod-vault01 --full --storage vmdata
qm set 310 --ciuser ca-admin --sshkeys /root/custos-admin.pub         # strip jol-admin (D-4)
qm set 310 --net0 virtio,bridge=vmbr1,tag=43                          # requires §0.3 VLAN-43 carve
qm set 310 --ipconfig0 ip=10.43.43.<x>/24,gw=10.43.43.1

qm clone 9000 311 --name lt-vilnius-01-ca-prod-t01 --full --storage vmdata
qm set 311 --ciuser ca-admin --sshkeys /root/custos-admin.pub
qm set 311 --net0 virtio,bridge=vmbr1,tag=43
qm set 311 --ipconfig0 ip=10.43.43.<y>/24,gw=10.43.43.1
```

⚠ **310 (vault01)** — before creating, resolve the §0.4 custody self-reference; do not boot a Vault that guards keys on the same node those keys protect without a signed acceptance. **311 (t01)** role is undefined in any register — the operator must state what `t01` is (terraform runner? tenant-01?) before sizing/assigning an IP.

## 4. Verification (RUNS ON: pve-prod-hv02, after §0 passes)

```bash
for v in <new-ids>; do
  echo "== $v =="; qm config $v | grep -E "^(name|net0|ipconfig0|ciuser|scsi0)"
  # name must match the controller prefix; net0 tag must be the tenant VLAN, never 40 for ja
done
pvesh get /cluster/backup --output-format json | jq -r ".[]|\"\(.id) vmid=\(.vmid)\""  # every new id in a job
```

- **Negative gate (identity)**: `qm config <ID> | grep jol-admin` MUST be empty on every non-church guest.
- **Do not start** (`onboot 0`, no `qm start`) any guest carrying a real-data intent until #178 encryption/namespace/key and the signed acceptance are done; synthetic-only clones may boot for shape testing with `net0` deleted first.
- The ratified image has **no qemu-guest-agent** on template 9000 — use 9003 if you need the agent, or verify offline via `pvesm path` → `losetup -fP` → `debugfs`.

## 5. Rollback

`qm stop <ID>; qm destroy <ID> --purge` (removes `vmdata:vm-<ID>-disk-0` + `<ID>-cloudinit`); remove `<ID>` from its backup job; delete any reserved router ARP/lease. Safe only while guests are empty.
