# pve-prod-hv02 — per-tenant storage & network layout (reinstall target)

**Status**: DRAFT design — the storage/network target below is **not applied**, but a **partial synthetic
provisioning HAS happened on the live host**: #214 cloned stopped vv-*/ca-* guests (VMIDs 304–309) off
church template 9000 on the single unencrypted `vmdata`, sharing VLAN 40 (recorded + gated in
`changes/CHG-hv02-coresidency-214.md`). Host-level allocation only: **tenant guest definitions do NOT
live in `jol-infrastructure`** (AGENTS.md §1 rule 1; ADR-0005 §2). `ca-*`, `vv-*`, `ja-*` config belongs
in `custos-arcae-control`, `viavitae-*`, `jolarca-*` respectively. This document carves out the host's
*pools, VLANs, namespaces and keys* for each boundary — the state the co-residency must reach before
any guest runs real data.

**Governing constraint**: four unaffiliated data controllers are being co-located on one
non-ECC / no-BMC / no-UPS consumer host. That is only tolerable as a **time-boxed** staging with
the compensating controls below and the signed risk acceptance in
[`../compliance/risk-acceptance-hv02-staging-template.md`](../compliance/risk-acceptance-hv02-staging-template.md).
The recommended steady state remains one tenant per trust boundary; **JolArca (PCI) should not be
placed on hv02 at all** — move it to the R640 (prox01) as soon as it exists.

---

## 1. VM inventory (the plan under review)

| Tenant | VMs | Disk (GiB) | RAM (GiB) | On hv02? |
|---|---|---:|---:|---|
| Journey of Life (church) | jol-mcp, jol-rag, jol-hermes | 144 | 14 | **yes** |
| Custos Arcae | ca-rag, ca-mcp, ca-hermes (built); ca-monitoring, ca-vault, ca-registry (not built) | 208 | 16 | **STOPPED synthetic clones 307–309 exist under #214** — measurement only; real data blocked until C-1..C-4 + governance (see `changes/CHG-hv02-coresidency-214.md`) |
| ViaVitae | vv-rag, vv-mcp, vv-hermes | 144 | 14 | **STOPPED synthetic clones 304–306 exist under #214** — **no DPIA/controller/classification → real data still blocked**; shared VLAN 40, no backup |
| JolArca (PCI) | ja-mcp, ja-rag, jolarca-hermes | 144 | 14 | **no** — CDE tenant; place on prox01/R640 |
| **Total** | **14** | **640** | **58** | |

Capacity note (measured 2026-12-01, may change post-reinstall): the current LVM-thin pool is
**816.21 GiB** with a **652.97 GiB** 80 % planning ceiling and only **16 GiB** VG free on a single
PV, `queue_if_no_space` → a full pool freezes every guest. The reinstall moves to ZFS with
**per-tenant quotas**, which turns "shared over-commit freezes everyone" into "one tenant hits its
quota and only it is affected." That is the main reason to do it before workloads land.

## 2. Storage pools (ZFS reinstall)

| zpool / device | Purpose | Tenant separation | Redundancy | Notes |
|---|---|---|---|---|
| `rpool` = **2×124 GB SSD mirror** | Proxmox OS, `/etc/pve` | n/a | **mirror** | option (a); closes ext4 deviation |
| `vmdata` = **1 TB M.2 NVMe** | live VM disks (zvols) | per-tenant **datasets**: `vmdata/jol`, `vmdata/ca`, (`vmdata/jolarca`, `vmdata/viavitae` only if ever approved) | ⚠ **single vdev, no mirror** | accept only because PBS off-host + dated R640 migration; add a 2nd 1 TB to mirror |
| `hddcold` = **1 TB Seagate `/dev/sda`** | VZDump dir storage + ISO/template | n/a | none | `content backup` **only**, `is_mountpoint yes`, node-scoped; **copy 1 same chassis, NOT 3-2-1** |
| `/dev/sdb` Toshiba | — | — | — | **untouched**, disposition pending (#173 open item) |
| pbs01 (off-host) | primary recovery | per-tenant namespaces (below) | RAIDZ2 | the real recovery path |

**Dataset → PVE storage mapping** (isolation via quota + `refreservation`, not just naming): create a
PVE `zfs` storage per boundary scoped to its dataset (`--subvol vmdata/<tenant>`), so `qm create`
for a tenant can only target that storage and one tenant's full dataset cannot starve another.
Set `zfs_arc_max` (≤ 8 GiB on 80 GB; ≤ 4 GiB if RAM drops to 64 GB) — ARC is taken from guest RAM.

## 3. Network / VLAN matrix

Today the trunk and `bridge-vids` carry **only 30,40**. Per-tenant isolation is impossible until an
**ADR-004 amendment** adds the pairs below to **both** `vmbr1 bridge-vids` **and** N2048 `Gi1/0/8
switchport trunk allowed vlan`, plus MikroTik SVIs + inter-VLAN deny + a per-tenant WAN-deny rule
(closes the current G-10 open-egress finding). Until that change lands, do not attach a tenant to a
tag that is not on the trunk.

| Boundary | LLM VLAN | Service VLAN | vmbr1 tag | status |
|---|---|---|---|---|
| Journey of Life (church) | 30 | **40** | 40 | exists today; shares `10.40.40.0/24` with hv01 guests — coordinate DHCP/DNS fleet-wide |
| Custos Arcae | 33 | 43 | 43 | needs ADR-004 amendment + trunk re-scope |
| ViaVitae | 32 | 42 | 42 | needs amendment; **blocked pending governance regardless** |
| JolArca (PCI) | 31 | 41 | 41 | needs amendment; **recommended on prox01, not here** |

All four still share **one 1 GbE uplink (Gi1/0/48)** and one management root of trust (`/etc/pve`) —
that shared L2/failure domain is exactly what the risk acceptance has to name.

## 4. Backup namespace + key + retention matrix

Every boundary gets its **own PBS namespace, its own client-side encryption key, and exactly one
namespace-scoped pruner** (either `--prune-backups` on the vzdump job — PVE injects `--ns` — or a
namespace-scoped pbs01 prune job; **never both, never neither**). One datastore prune job with no
`ns` does **not** recurse into namespaces (proven on pbs01).

| Boundary | PBS namespace | Backup principal | Encryption key | Retention | SOPS/age recipient |
|---|---|---|---|---|---|
| church | `ns/jol-hv02` | `hv02-jol@pbs!tok` | `jol-hv02.enc` | daily 7 / weekly 4 / monthly 6 | `jol-infrastructure` age (single recipient) |
| Custos Arcae | `ns/ca-hv02` | `hv02-ca@pbs!tok` | `ca-hv02.enc` | owner-defined | **`custos-arcae-control`** recipient — not jol |
| ViaVitae | `ns/viavitae-hv02` | … | … | owner-defined | **`viavitae-infra`** recipient |
| JolArca | (on prox01) | … | … | owner-defined | **`jolarca-infrastructure`** recipient |

Non-negotiables: **one `.sops.yaml` per tenant repo scoped to its own recipient** — a shared
keyring / cross-tree recipient is a segregation incident (ADR-003 amendment rule 1). Each namespace
key is escrowed with an **independent custodian before the first backup** (client-side encryption is
mandatory; a backup with an un-escrowed key is unreadable by design).

## 5. Governance gates that this layout does NOT satisfy on its own

- **ViaVitae**: no data classification / controller determination / DPIA / Art. 28 DPA. As of
  2026-12-19 its guests (304–306) exist on hv02 **only as stopped, synthetic measurement clones**
  under #214 (`changes/CHG-hv02-coresidency-214.md`); they **cannot carry real data** and the
  compensating controls C-1..C-4 are not met until an ADR-004 amendment, per-tenant PBS custody
  (#178) and the governance artifacts land. This is a time-boxed allowance, not co-residency approval.
- **JolArca**: PCI CDE — even isolated VLANs on a shared hypervisor put segmentation-validation
  scope on the host; place on the R640 (ECC, iDRAC9, PLP) instead of hv02.
- **`ca-*`**: guest definitions are a `custos-arcae` decision (`ca-vault` = HashiCorp Vault CE per
  their ADR-0002, which conflicts with jol ADR-003 Vaultwarden — resolve there, not here). A
  **JoL pilot restore never authorizes a Custos Arcae Vault deployment.**
- **Egress / air-gap (G-10)**: Hermes and RAG guests must have no direct WAN path; enforce at the
  MikroTik or in-guest before any such guest is created (`pve-firewall` is deliberately off).
- **3-2-1**: still 2 copies / 1 site until an off-site/EU replication target exists — a reinstall
  does not change that.

## 6. Recommended order after reinstall

1. Rehydrate config per the pre-flight; rebuild template (#175) — nothing else clones without it.
2. `#178` PBS onboarding + per-tenant namespaces/keys/custody (Phase 5).
3. **ADR-004 amendment** → bridge-vids + trunk tags + MikroTik SVIs + per-tenant egress deny.
4. Isolated test network + a proven tagged guest datapath + ingress/egress receipt (G-5/G-10).
5. Watchdog installed + registered + outward-delivery receipt (G-6).
6. Church trio first (8 VMs cap), measure real growth/metadata/I/O, then expand **only** under the
   signed, time-boxed risk acceptance — and move JolArca off before it loads.
