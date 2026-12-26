# Guest register — lt-vilnius-01 (live + planned)

**Measured 2026-12-25 by `qm list` on each node.** This file is the cross-node
*index* of VM/LXC guests. It is deliberately read-only with respect to
authority: the per-node narrative (`pve-prod-hv02.md`, `pve-prod-hv03.md`,
`prox01.md`) and each project's own inventory remain the system of record for
guest configuration; this register exists so a reader can see the whole fleet
in one place and spot drift. Physical hosts are NOT listed here — they belong
to `custos-arcae-control` `inventories/production/lt-vilnius-01/` (hub layer 2),
per ADR-0005's layer map and that repo's SCOPE.md out-of-scope rule for runtime
workloads.

## Live guests — pve-prod-hv02 (10.60.60.21)

15 running guests + 3 templates.

| VMID | Name | Controller | VLAN | State | Backup job |
|------|------|------------|------|-------|-----------|
| 301 | `lt-vilnius-01-jol-prod-mcp01` | JOL (church) | 40 | running | `jol-hv02-nightly` |
| 302 | `lt-vilnius-01-jol-prod-rag01` | JOL (church) | 40 | running | `jol-hv02-nightly` |
| 303 | `lt-vilnius-01-jol-prod-hermes01` | JOL (church) | 40 | running | `jol-hv02-nightly` |
| 304 | `lt-vilnius-01-vv-prod-rag01` | ViaVitae | 40 | running | **NONE — unbacked** |
| 305 | `lt-vilnius-01-vv-prod-mcp01` | ViaVitae | 40 | running | **NONE — unbacked** |
| 306 | `lt-vilnius-01-vv-prod-hermes01` | ViaVitae | 40 | running | **NONE — unbacked** |
| 307 | `lt-vilnius-01-ca-prod-rag01` | Custos-Arcae | 40 | running | `custos-hv02-nightly` |
| 308 | `lt-vilnius-01-ca-prod-mcp01` | Custos-Arcae | 40 | running | `custos-hv02-nightly` |
| 309 | `lt-vilnius-01-ca-prod-hermes01` | Custos-Arcae | 40 | running | `custos-hv02-nightly` |
| 310 | `lt-vilnius-01-ca-prod-vault01` | Custos-Arcae | 40 | running | `custos-hv02-nightly` |
| 311 | `lt-vilnius-01-ca-prod-tools01` | Custos-Arcae | 40 | running | `custos-hv02-nightly` |
| 312 | `lt-vilnius-01-ja-prod-mcp01` | JolArca | 41 | running | `jolarca-hv02-nightly` |
| 313 | `lt-vilnius-01-ja-prod-rag01` | JolArca | 41 | running | `jolarca-hv02-nightly` |
| 314 | `lt-vilnius-01-ja-prod-hermes01` | JolArca | 41 | running | `jolarca-hv02-nightly` |
| 316 | `lt-vilnius-01-ca-lab-yougile01` | Journey of Life (lab) | 40 | running | `jol-lab-hv02-nightly` |
| 9000 | `tpl-ubuntu2404-20261017` | template | — | template | — |
| 9003 | `tpl-ubuntu2404-20261017-agent` | template | — | template | — |
| 9004 | `tpl-ubuntu2404-20261017-9004` | template (agent + jol-gw-fix) | — | template | — |

Backup jobs re-read live from `/etc/pve/jobs.cfg` on 2026-12-26: `jol-hv02-nightly`
04:00 `301,302,303`; `jolarca-hv02-nightly` 04:10 `312,313,314`; `custos-hv02-nightly`
04:30 `307,308,309,310,311`; `jol-lab-hv02-nightly` 04:50 `316` — all enabled, `mode
snapshot`, prune `keep-daily=7,keep-weekly=4,keep-monthly=6`. This supersedes the
2026-12-25 "nine guests with no recovery path" reading: **307–311 and 316 now have
both a job and landed snapshots** (`custos-hv02` 5 groups, `jol-hv02/vm/316`
`2026-12-26T02:50:03Z`, verified by snapshot directory name). **Remaining unprotected:
ViaVitae 304–306** — `custos-pbs01`/`vv-pbs01` stanzas and the `custos-hv02` grants
exist and authenticate, but the `vv-hv02` namespace is absent on pbs01, so a push
fails with `namespace not found` and no `vv-hv02-nightly` job was created (see
`changes/CHG-hv02-yougile-install.md` §1 for the measurement method).

## Live guests — pve-prod-hv03 (10.60.60.22)

8 running guests + 2 templates. ⚠ **Naming deviation:** live hostnames are
SHORT and do not follow ADR-0003's VM grammar
`<site-id>-<owner>-<env>-<service><NN>`. Renaming is a change-plan event.

| VMID | Live name | Controller | VLAN | State | Backup job | ADR-0003 target |
|------|-----------|------------|------|-------|-----------|-----------------|
| 210 | `market01` | JolArca | 50 | running | `jolarca-hv03-nightly` | `lt-vilnius-01-ja-prod-market01` |
| 211 | `arka-edge01` | JolArca | 50 | running | `jolarca-hv03-nightly` | `lt-vilnius-01-ja-prod-edge01` |
| 212 | `arka-app01` | JolArca | 50 | running | `jolarca-hv03-nightly` | `lt-vilnius-01-ja-prod-app01` |
| 213 | `arka-db01` | JolArca | 50 | running | `jolarca-hv03-nightly` | `lt-vilnius-01-ja-prod-db01` |
| 214 | `arka-worker01` | JolArca | 50 | running | `jolarca-hv03-nightly` | `lt-vilnius-01-ja-prod-worker01` |
| 215 | `arka-ops01` | JolArca | 50 | running | `jolarca-hv03-nightly` | `lt-vilnius-01-ja-prod-ops01` |
| 216 | `arka-audit01` | JolArca | 50 | running | `jolarca-hv03-nightly` | `lt-vilnius-01-ja-prod-audit01` |
| 217 | `arka-admin01` | JolArca | 50 | running | `jolarca-hv03-nightly` | `lt-vilnius-01-ja-prod-admin01` |
| 9001 | `tpl-ubuntu2404-20261017` | template | — | template | — | — |
| 9002 | `tpl-ubuntu2404-v2` | template | — | template | — | — |

`jolarca-hv03-nightly` vmid read live = `210,211,212,213,214,215,216,217` —
**all eight covered.**

## Live guests — prox01 (10.60.60.10)

**Zero workload guests.** Only template `9010 tpl-ubuntu2404`. The 18-guest
fleet (VMIDs 1001–1018) is **PLANNED, NOT PROVISIONED** — see `prox01.md`
§Virtual Machines. Do not record any of it as live until `qm list` shows it.

## Naming and VMID-block findings (2026-12-25)

1. **hv03 short names** (above) violate ADR-0003 §1 VM grammar.
2. **VMID 316** (`ca-lab-yougile01`) is outside the ratified hv02 block
   300–313 (issue #174); a placement/VMID-block amendment is owed.
3. **Planned prox01 names** carry two defects to fix at provisioning time:
   `…-jol-prod-api0` lacks the two-digit `<NN>` suffix (should be `api01`), and
   `…-jol-stg-app01` uses env token `stg`, not in the closed list
   {`prod`,`stage`,`lab`} (should be `stage`).
4. **VMID 1001–1018** is a new, unratified block on prox01; it needs the same
   #174-style ratification before use, because `pvesh /cluster/nextid` on a
   standalone node cannot see other nodes' ids.

## Control host (not a guest)

`terraform.jol.lan` = `10.60.60.33`, VLAN 60, N2048 Gi1/0/9 — the Terraform /
OpenTofu + Ansible control host, documented in `terraform-jol-lan.md`. It is a
physical/VM control host, not a tenant guest, and is intentionally absent from
the guest tables above.

> **Note (2026-12-26):** VM 316 (YouGile) controller corrected to **Journey of Life** per Accepted ADR-0013 §3; the live name is still `ca-lab-yougile01` pending the rename (#323) and its planned backup namespace is `jol-hv02` (#322). Rows 307–311 remain Custos-Arcae (the ca-prod trio), unaffected by that reclassification.

> **Note (2026-12-26, install record):** VM 316 now runs **YouGile 41.4.8** (boxed server) at `https://yougile.jol.lan` — DNS registered on the RB5009, nginx TLS proxy, app loopback-only behind a ufw deny on 8001. Measured state, caveats (no licence, no SMTP, `/admin` reachable) and rollback in `changes/CHG-hv02-yougile-install.md`.
