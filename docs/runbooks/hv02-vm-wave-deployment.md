# hv02 VM wave deployment (STEP 4) — deploy one trio, measure, then expand

| | |
| --- | --- |
| Node | `pve-prod-hv02` (standalone, `pve-manager/9.3.1/4cbab754`, kernel 7.0.14-31-pve) |
| Scope | Host/storage allocation for planned guests. **Guest definitions do not live here** (AGENTS.md §1 rule 1; ADR-0005 §2) |
| Status | **HELD** — no wave may create a VM until the Wave −1 prerequisites pass |
| Owner decisions (2026-12-01T13:56Z, this session) | (1) alerting before the trio; (2) **church-tier only on hv02**; (3) **`ca-vault` = HashiCorp Vault**; (4) adopt the **ADR-0003 naming grammar before minting any guest** |
| Ground truth | `docs/servers/pve-prod-hv02.md`, evidence `docs/compliance/evidence/hv02-storage-baseline-20261201.txt` §21 (probes 1–5, 13:50:39Z–13:55:09Z) |
| Recovery half | `docs/runbooks/hv02-backup-restore-drill.md` (Phases A–D) — a wave is not "deployed" until its backup + restore are proven |

---

## 1. Measured capacity — the table does not fit as proposed

| Quantity | Measured | Source |
| --- | --- | --- |
| Thin pool `pve/data` capacity | **816.21 GiB** (13 372 736 × 64 KiB chunks), data **0.00 %**, metadata **0.23 %** (5063/2183168 blocks, 8.33 GiB meta LV) | probe 3 §A, probe 4 §E (`dmsetup status pve-data`) |
| VG `pve` free (headroom to grow the pool) | **16.00 GiB** of 952.87 GiB, 1 PV | probe 1 §E |
| Pool behaviour when full | `lv_when_full = queue`, dm target `queue_if_no_space` → **guests freeze, they do not error** | probe 4 §A/§E |
| LVM auto-extend | `thin_pool_autoextend_threshold` **unset** → default **100** = **disabled**; `dmeventd` running, `seg_monitor = monitored` | probe 3 §B, probe 4 §A |
| `local` (pve-root, ext4, `content: backup`) | 89 280 221 184 B free = **83.15 GiB** | probe 1 §E, probe 5 §B |
| RAM | **78.45 GiB** usable (MemTotal 82 261 644 kB), swap 8 G unused | probe 1 §F |
| CPU | **32** (16C/32T) Ryzen 9 3950X, 1 NUMA node, `/dev/kvm` present, `svm` set | probe 1 §F, probe 2 |
| Guests present | **0** (`qm list` empty, `/cluster/resources --type vm` = `[]`, `nextid` = 100, no vm300, no vm9000) | probe 1 §A |

Budget rule (fleet convention, ≤ 0.80 thin-pool commitment — the same ceiling
`hv01-health-check.sh` gate 1 alerts at):

```
816.21 GiB × 0.80 = 652.97 GiB allocatable
Proposed 14-VM table        = 640.00 GiB
Margin left for pilot + template + existing volumes + snapshots = 12.97 GiB (1.99 % of the 652.97 GiB
budget; the 1.59 % figure quoted in the earlier records is the same margin over the 816.21 GiB pool)
```

STEP 2B's own pilot allowance was ~20 GiB, the `20260725` cloud image is 0.58 GiB
plus its VM-9000 converted disk, and thin provisioning must stay below 100 % to
survive guest-side growth. **Verdict: the four-controller table exceeds the
measured safe budget and is REJECTED for hv02 as written.** Even consuming all
16.00 GiB of VG free (pool → ~832.21 GiB, budget 665.77 GiB) leaves the plan
~10 GiB short before any snapshot overhead, and there is no second PV to extend
into.

Cross-check against the owning architecture (ADR-0002 §2, `custos-arcae-control`)
rather than the table's numbers:

| Class | ADR-0002 minimum | STEP 4 table | Verdict |
| --- | --- | --- | --- |
| `{project}-mcp-server` | 2 vCPU, 4 GB RAM, **20 GB** disk | 24 GiB | OK |
| `{project}-rag-server` | 4–8 vCPU, 16–64 GB RAM, **200 GB+ SSD** | 80 GiB | **below the architecture minimum** — pilot-only, and 3 × 200 GiB = 600 GiB cannot coexist with the rest on one 816 GiB pool |
| `{project}-hermes-server` | 2–4 vCPU, 4–8 GB RAM, **50 GB** disk | 40 GiB | **below the architecture minimum** (all four `*-hermes` rows) |
| `ca-*` central five | not sized in the ADR | 208 GiB total | no approved sizing record exists — ⚠ UNVERIFIED |
| `jol-monitor-*` fleet | **mandated by ADR-0002 §2/§7** (scheduler + workers + TimescaleDB, 30-day raw / 1-year aggregate / 3-year alert retention) | **absent from the table entirely** | unbudgeted VMs, unbudgeted disk, unbudgeted VMIDs — the largest unknown in the plan |

RAM gate: `78.45 × 0.80 = 62.76 GiB` allocatable. A church trio at ADR minimums
(4 + 16 + 4) = 24 GiB fits; at the ADR *maximum* RAG (64 GiB) the trio alone
reaches 72 GiB and **fails**. The `qwen3:30b` CPU-only inference reservation
(20–24 GiB, recorded for this fleet) must be counted against the same 62.76 GiB
if inference lands on this node — with 2400 MT/s binned DIMMs it is
bandwidth-bound anyway (host doc, Risk Acceptance).

### 1.1 Per-VM allocation ledger (rebuilt — what the 640 GiB table omitted)

The rejected table counted only each guest's `scsi0` virtual size. A thin pool
fails on **actual consumed chunks**, and the pool that freezes is charged by
objects the old table never listed: the template every guest clones from, the
pilot that must still exist while it is converted, the restore-drill scratch
that coexists with live guests, and one `qm snapshot` per change (§0.3). Each row
below is provisioned **virtual** (thin) vs **modelled actual write** at +12 months
— the actual column is an estimate to be replaced by the §4 measurement, never a
commitment. `queue_if_no_space` means the wrong number here freezes the fleet,
so both views are carried.

| Object | VMID | vCPU | RAM GiB | Provisioned (thin, virtual) | Modelled actual @+12 mo | Pre-change snapshot set-aside | Peak IOPS (modelled) | On `pve/data`? | Note |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| `tpl-ubuntu2404-<REV>` | 9000 | — | — | 8 GiB | ~1 GiB | 0 (never snapshotted) | build-time only | yes (once) | base image is 3.5 GiB virtual, ~0.58 GiB real; cloned guests CoW-share its chunks |
| `…-jol-prod-mcp01` | 301 | 2 | 4 | 24 GiB | ~6 GiB | 5 GiB | ~150 (stdio, net-light) | yes | ADR-0002 §2 minimum met (20 GB) |
| `…-jol-prod-rag01` | 302 | 4 | **24 (pilot cap)** | 80 GiB | **40–120 GiB (dominant writer)** | 15 GiB | ~1.5–3 k (Qdrant+MinIO) | yes | **pilot-only**: ADR production = 200 GiB+, unreachable on this pool; 64 GiB RAM breaks the 62.76 gate |
| `…-jol-prod-hermes01` | 303 | 2 | 4 | 40 GiB | ~10 GiB | 8 GiB | ~300 | yes | **40 < ADR-0002 §2 50 GB minimum** — owner takes 40 or 50 (§2 Wave 1) |
| `…-pilot01` (transition) | 300 | 2 | 4 | 24 GiB | destroyed / converted **before** wave 1 | — | — | yes (transient) | 300 is either `qm convert`→9000 or destroyed; it must not persist beside the trio |
| restore-drill scratch | **399** | 4 | 24 | up to 80 GiB (clone of largest = rag) | restored actual ≈ 40 GiB | 0 (throwaway) | restore ~5 GB/s | yes (transient) | STEP 2B drill coexists with the live trio — this is the pilot/restore overlap the old table ignored |
| `qwen3:30b` inference | — | — | 20–24 | — | — | — | **bandwidth-bound, not IOPS** | n/a | decision (2)/(host doc): inference is NOT placed on hv02 now; reservation shown so it is never silently added to the 62.76 GiB |

Ledger arithmetic (thin **provisioned** commitment, the number the 80 % ceiling
compares against):

```
Steady trio + template                 = 8 + 24 + 80 + 40            = 152 GiB  → 23.3 % of the 652.97 GiB budget
  + pilot 300 still present (transition)= + 24                        = 176 GiB  → 27.0 %
  + rag restore-drill 399 running      = + 80                        = 256 GiB  → 39.2 %   (worst transient coexistence)
  + one pre-change snapshot set-aside  = + 28 (5+15+8)               = 284 GiB  → 43.5 %
Modelled ACTUAL consumed at first boot (fresh CoW clones, pre-growth)  ≈ 25 GiB   → ~3.1 % of the 816.21 GiB pool
Metadata at zero devices               = 5063 / 2 183 168 blocks = 0.23 % — MUST be re-measured after 3 guests (§4.2);
                                        metadata-full forces pool ERROR mode (read-only, needs thin_repair), worse than data-full.
```

**Why the old 640 GiB table was not just tight but wrong:** it listed 640 GiB of
`scsi0` alone, with the template, pilot, drill-scratch and per-change snapshots all
*unaccounted*. Loading those on top (they are not optional — §0.3 mandates the
snapshot, §2B mandates the scratch) puts the four-controller rollout at **≥ 700 GiB
provisioned**, i.e. past the 652.97 GiB budget *and* past 100 % of the 816.21 GiB
pool once growth starts, on a node where a full pool **freezes every guest at once**.

### 1.2 Per-wave cumulative ledger

| Wave | Objects added to `pve/data` | Cumulative provisioned | % of 652.97 budget | Cumulative RAM (of 62.76) | Cumulative vCPU (of 32) | Verdict |
| --- | --- | --- | --- | --- | --- | --- |
| −1 prerequisites | template 9000 only (G-3) | 8 GiB | 1.2 % | 0 | 0 | gate to build the template; no workload |
| 0 alerting | none (G-6 watchdog, no guest) | 8 GiB | 1.2 % | 0 | 0 | PASS — no allocation |
| 1 church trio | 301 + 302 + 303 (+ 300 transition, + 399 drill transient) | **152 steady** / 284 worst-transient | **23.3 %** / 43.5 % | 32 GiB steady (51 %) | 8 (25 %) | **PASS at steady state**; drill transient must be re-measured live, rag capped at 80 GiB (pilot) |
| 2+ (vv-*/ja-*/ca-*/`jol-monitor-*`) | **not approved for hv02** | > 652.97 combined | **> 100 %** | > 62.76 (FAIL) | — | **HELD** — decision (2) + ADR-0005 §2 (their config lives in their own repos) + the `jol-monitor-*` fleet is unbudgeted in the old table |

### 1.3 CPU / RAM / peak-I/O budget (the axes the disk table ignored)

- **RAM** — trio steady = 32 GiB of 62.76 allocatable (51 %). At ADR-0002 *maximum*
  RAG (64 GiB) the trio alone = 72 GiB → **fails**; this is why 302 is capped at 24.
  The `qwen3:30b` reservation (20–24 GiB) is **excluded** by decision — if it were
  added here it consumes the same 62.76 GiB and, at 2400 MT/s binned DIMMs,
  bandwidth-caps throughput before RAM capacity binds (host doc Risk Acceptance).
- **CPU** — trio = 8 vCPU of 32 threads (16C/32T, single NUMA). Oversubscription
  headroom is fine; the constraint is the shared **memory bandwidth** and the
  single NVMe, not the core count. No ECC, no HA (standalone).
- **Peak I/O — the binding, unmeasured axis.** Every guest disk, the template, all
  snapshots, and the nightly `vzdump` / a `qmrestore` drill contend on **one NVMe**
  (`nvme0n1`) behind **one 1 GbE uplink** (`nic0`/Gi1/0/8, host doc §Network). The
  only recorded number is a single-thread idle direct read of the pool
  (`151 MB/s`, ~27 µs/4 KiB) — **not a workload figure**. `fio`/`iostat`/`blktrace`/
  `perf`/`sar` are all absent (probe 3 §E), so per-guest IOPS and the host-side queue
  contribution during a backup or restore are **⚠ UNMEASURED**. A restore-drill of
  the rag guest, or a nightly vzdump of ~40 GiB written, will degrade every live
  guest on that disk while it runs — this is a first-order reason the RAG-200 GiB
  tier and the monitoring fleet do not belong on this node, independent of capacity.

### 1.4 Deployment options (compare before choosing) — and the expansion boundary

| Option | What it is | Fits today? | Cost / change surface | Verdict for hv02 |
| --- | --- | --- | --- | --- |
| **A — smaller staged deployment** | Place only the church trio (152 GiB provisioned, 23 % budget) on the existing 816 GiB pool; cap rag at the 80 GiB pilot; defer everything else. | **Yes** — passes every §3 gate at steady state, no storage change | Zero hardware, zero new pool | **ADOPT for wave 1.** Re-measure growth (§4) before any further wave. Cannot host ADR-minimum RAG (200 GiB+) or the `jol-monitor-*` fleet — those need B or C. |
| **B — new SSD capacity as a SEPARATE pool** | Add a second NVMe as its **own** LVM VG / thin pool / PVE `lvmthin` storage object, and place specific disks there. | Only after the hardware lands | New device, new pool, new alert rules, new placement map, cost → ADR-0002 approval-gate #5 (human approval) | **A separate design and a separate change**, raised on its own issue. NOT a wave-1 prerequisite. |
| **C — move the heavy/other-tenant workloads to another host** | Place ADR-minimum RAG, the `jol-monitor-*` fleet, and `vv-*`/`ja-*` on prox01 (R640: ECC, iDRAC, PLP) or a new node. | Depends on host capacity re-run | Host-side change on the target, not hv02 | **ADOPT for anything beyond the trio** — consistent with decision (2) and ADR-0005 §2 (their config lives in their own repos). |

> ⚠ **Storage-expansion boundary (explicit).** Expansion is **options B or C, each its
> own design and change** — sizing, placement, alert rules and rollback written *before*
> any device is touched. **Do NOT `pvcreate`/`vgextend` a new disk into the existing `pve`
> VG and `lvextend` `pve/data` as a capacity shortcut.** It hides the new medium behind
> the same failure domain (one `queue_if_no_space` pool that freezes all guests together),
> does not raise the 8.33 GiB **metadata** LV that drives the worse error-mode, gives no
> separate placement/backup namespace, and would consume a 16.00 GiB VG with no second PV
> anyway. New capacity arrives as a **distinct pool/storage object**, never bolted onto the
> one the plan is trying to relieve. Cost-bearing capacity expansion is also an ADR-0002
> §4 always-require-approval item (#5).

---

## 2. Waves

### Wave −1 — prerequisites (all OPEN; nothing in this plan is executable before they close)

| # | Prerequisite | State | Owner verb |
| --- | --- | --- | --- |
| P-1 | Guest template VMID **9000** | **ABSENT** — only `noble-server-cloudimg-amd64.img` (624 105 472 B, dated Jul 25) exists; issue **#175** not executed; `20261017` image not fetched | human runs `hv02-pilot-vm-and-template.md` |
| P-2 | ADR-0003 naming grammar **Accepted** | **Proposed** | owner decision in `custos-arcae-control` |
| P-3 | ADR-0002 (architecture) / ADR-0005 (ownership map) **Accepted** | both **Proposed**; ADR-0005 explicitly "depends on ADR-0002 reaching Accepted" | owner decision |
| P-4 | `ca-*` SCOPE.md carve-out committed | **not present** in `SCOPE.md` (ADR-0005 §3 companion edit outstanding; `custos-arcae-control` branch `docs/scope-and-adr-governance` has 23 uncommitted SCOPE.md lines) | hub owner |
| P-5 | Per-tenant VLAN pairs (31/41, 32/42) | needs an **ADR-004 amendment** + `/etc/network/interfaces` `bridge-vids` change + N2048 trunk change — `bridge-vids` is `30 40` today | network owner |
| P-6 | PBS off-host target on hv02 | **ABSENT** — `storage.cfg` is only `dir: local` + `lvmthin: local-lvm`, no `pbs:` stanza, `/etc/pve/priv/storage` absent, `/cluster/backup` = `[]`, `/etc/pve/jobs.cfg` does not exist | STEP 2A Phases 2–5 |
| P-7 | VMID **399** drill-target ratification | amendment **requested** on #174 at 13:39Z, not ratified | owner |
| P-8 | A **re-run capacity plan against 78.45 GiB** | **DONE (this pass)** — §1.1 per-VM ledger (template, pilot, restore scratch, snapshots, modelled growth, actual pool data/metadata), §1.2 per-wave cumulative ledger, §1.3 CPU/RAM/peak-I/O budget, §1.4 deployment options + expansion boundary all rebuilt | owner to *accept* the plan + pick option A/B/C |

### Wave 0 — make the pool observable (alerting gate, no new guest)

STEP 4 requires alerts for thin-pool **data**, **metadata**, **growth** and
**backup failure** before any expansion. Measured reality: the node has **no
monitoring or alerting of any kind** —

* `prometheus-node-exporter` unit **not-found**, nothing listening on :9100;
* `PVE/API2/Notification.pm` **absent**, and `/cluster/notification{,/events,/matchers,/templates}`,
  `/cluster/email`, `/cluster/alerts`, `/cluster/notifications/endpoint`, `/cluster/scheduling`
  all return **"no such resource"** — the PVE-native notification plane is not installed, not merely unconfigured;
* `/etc/pve` contains **no** notification or alert file, `datacenter.cfg` holds only `keyboard: en-us`,
  `/cluster/options` = `allowed-tags, description, keyboard, mac_prefix` (no vzdump/email/notify defaults);
* `storage/local-lvm/status` returns `total/used/avail` **only — no percent field**, so any monitor must compute the ratio;
* node `rrddata` carries no thin-pool percent; `/nodes/…/storage/local-lvm/check` → "no such resource".

**0a (recommended, executable, tenant-neutral):** port the fleet's proven
three-layer watchdog to hv02. `scripts/maintenance/hv01-health-check.sh` already
implements exactly the four alert classes STEP 4 asks for (gate 1 thin-pool
data/metadata at 80 %, gate 9 jobs.cfg-vs-scheduler drift, gate 10 last vzdump
outcome via the **node-scoped** tasks endpoint, gate 13 outward-transport proof),
and `fleet-health-pull.sh` (layer 3, workstation systemd user timer
`OnCalendar=*:0/15`) pulls them. **`hv02` appeared in no script in this repo** —
the node was outside the alerting surface entirely.

**Delivered and functionally tested 2026-12-01T14:06Z** —
`scripts/maintenance/hv02-health-check.sh` (10 gates, read-only, wrong-node
guard, env-overridable `LOG_DIR`/`STATE_DIR` so it can be tested without writing
to `/var`). Run against the live node with the script piped over SSH:

| Alert class | Result |
| --- | --- |
| thin-pool **data** | reads `0.00 %`; fires with a forced threshold — `CRITICAL: Thin pool DATA at 0.00% - guests FREEZE at 100% (lv_when_full=queue, no autoextend)` |
| thin-pool **metadata** | reads `0.23 %`; fires — `pool enters error mode (read-only), needs thin_repair` |
| **growth** | first run records "baseline not yet established"; a seeded 2-day-prior sample computed `-81.620 GiB/day` and correctly took the no-projection branch instead of dividing by a negative slope. A **positive** time-to-full breach cannot be produced on a 0 %-used pool, so the days-to-full expression was verified as pure arithmetic instead (15 % @4.5 GiB/d → 154 d; 30 % @9 → 63 d; 45 % @13.5 → 33 d) |
| **backup failure** | fires twice, correctly: `No active PBS datastore`, `No vzdump task recorded ... backups not running`; gate 9 stayed silent at `jobs.cfg sections=0 scheduler entries=0` — no drift false positive on a node with no jobs file |
| posture assertion | records `lv_when_full=queue autoextend_threshold=100 (default; set-in-current=0)` — the fact that **no auto-rescue exists** is now visible in every run's log |
| healthy-node silence | SMART `PASSED`, NVMe spare 100 %, root 7 %, NTP Normal, guests none → **no** alerts; total `alerts=3`, all three genuine open prerequisites |
| repo gate | `shellcheck -x -S style` → **rc=0, zero findings** (matches `hv01-health-check.sh`, also clean) |

**0a-fixture — the alert rules are validated offline, not only fired on the node.**
Firing on a live 0 %-used pool proves the gate *can* light up; it does not prove the
gate *cannot silently pass* (this repo's recurring defect class — hv01 gate 10's dead
branch, gate 13's bounce-count bug). So the four alert rules are locked down by a
negative-control fixture, `scripts/maintenance/tests/test-hv02-alert-rules.sh`, which
**extracts the gate text from `hv02-health-check.sh` and sources it (never copies it)**
and asserts the verdicts the gates owe. It runs under `make test-gates` in CI. As
delivered 2026-12-01 it is **16/16 green**, including the controls a naive gate would
fail: DATA 85 % → freeze-warn fires, METADATA 88 % → error-mode fires, `lvs` returning
nothing → "unverifiable" (not healthy), the threshold is strict `>` (80 silent, 81
fires), a shrinking/restoring pool → takes the no-projection branch instead of dividing
by a negative slope, a fast real slope under 7 days → time-to-full fires, empty vzdump
list → "backups not running", a `status:ERROR` task → fires, a clean task → stays
silent, and a **failed** `pvesh` query → UNVERIFIED (never read as a backup finding).
(`shellcheck` is absent on this workstation, so `bash -n` + the CI hook are the local
gate — the same "CI is the enforcement point" caveat the Makefile records for trivy.)

**0a-outward-delivery — the authorized operator, not the agent, proves delivery.**
Generating an alert is not the gate; **receiving** one is. Before any capacity
expansion (options B/C in §1.4), the operator must demonstrate an outward,
verified-receipt path for the three classes STEP 4 names — **pool data**, **pool
metadata**, **backup failure** — and record it, using the gate-10 transport-proof
mechanism already in `hv02-health-check.sh` (`PROOF_FILE=/var/lib/jol-hv02/alert-transport-proof`,
stale after `TRANSPORT_PROOF_MAX_AGE_DAYS=7`):

1. install to `/usr/local/bin/jol-hv02-health-check.sh`, add the
   `hv02|…` line to `fleet-health-pull.sh` `TARGETS`, and let the daily run +
   the 15-minute pull timer go live;
2. force one breach per class on the node (override `THIN_ALERT_PCT`, or a seeded
   `STATE_DIR` baseline for growth; the empty-vzdump branch fires today) and
   confirm the alert **reaches the operator's mailbox/Telegram through the outward
   transport**, not just `ALERTS.log`;
3. write the `PROOF_FILE` from that verified receipt (the gate then reads green
   instead of CRITICAL); a proof that only the node can see is not delivery.

Only when all three classes have a dated, operator-confirmed outward receipt is G-6
PASS and expansion unblocked. **Still owed before G-6 → PASS: install, `TARGETS`
line, scheduled run, and the outward-delivery proof above** (generating an alert is
not the gate, receiving one is).


**0b (the chosen option, as written: deploy `ca-monitoring` first) — BLOCKED,
and it blocks wave 1 too.** Recorded honestly rather than substituted silently:

1. `ca-monitoring` is **not church-tier**. Decision (2) reserves hv02 for the
   church-tier trio, and the host doc's Purpose row says so; placing a central
   management-plane guest here re-opens the segregation gate just closed.
2. `ca-*` has **no system of record**. ADR-0005 §3 Problem 1 names this "Gap 1";
   §4 says the hub "asserts no guest authority" until the carve-out (P-4) is
   committed, and §2 forbids recording `ca-*` in `jol-infrastructure`. There is
   nowhere legal to put its guest definition today.
3. It consumes 48 GiB of a budget that has 12.97 GiB spare, before a workload exists.
4. Prometheus/Grafana/Alertmanager/Loki on the same thin pool it monitors, on
   the same single NVMe, on a single non-clustered node, is a monitoring stack
   that dies with its subject (SOC 2 CC7.2 — the same self-referential blindness
   `hv01-health-check.sh` header note A fixed).

→ Proceed with **0a for wave 1**, and keep `ca-monitoring` as a `custos-arcae`
management-plane decision on a `…-ca-mgmt-…` host (ADR-0003 §1 reserves the
`mgmt` purpose token for exactly this). This satisfies the alert gate without
waiting on P-4.

### Wave 1 — the church-tier trio (the only trio deployable on hv02)

Names per the ADR-0003 grammar `<site-id>-<owner>-<env>-<service><NN>`
(decision 4); VMIDs inside the block ratified by #174 (300 pilot, 301–313 reserved).

| VMID | Name (ADR-0003) | Table name | vCPU | RAM | Disk (local-lvm **only**) | Network | Backup assignment |
| --- | --- | --- | --- | --- | --- | --- | --- |
| 300 | `lt-vilnius-01-jol-prod-pilot01` | (STEP 3 pilot) | 2 | 4 GiB | 24 GiB thin | vmbr1 tag 40, `10.40.40.30/24` | converted or destroyed before wave 1 (host doc §Placement) |
| 301 | `lt-vilnius-01-jol-prod-mcp01` | `jol-mcp-server` | 2 | 4 GiB | 24 GiB | vmbr1 tag 40, `10.40.40.31/24` ⚠ PROPOSED | nightly vzdump 04:00 → `pbs01 ns/jol-hv02`, `--prune-backups keep-daily=7,keep-weekly=4,keep-monthly=6` on the job |
| 302 | `lt-vilnius-01-jol-prod-rag01` | `jol-rag-server` | 4 | **24 GiB pilot cap** (ADR allows 16–64; 64 breaks the 62.76 GiB RAM gate) | 80 GiB pilot (ADR production = **200 GiB+**, do not silently promote) | vmbr1 tag 40, `10.40.40.32/24` ⚠ PROPOSED | as above |
| 303 | `lt-vilnius-01-jol-prod-hermes01` | `jol-hermes-server` | 2 | 4 GiB | **40 GiB is below the ADR's 50 GB minimum — owner must confirm 40 or take 50** | vmbr1 tag 40, `10.40.40.33/24` ⚠ PROPOSED | as above |
| 9000 | `tpl-ubuntu2404-<REV>` | — | — | ~8 GiB | template, excluded from `vm` scope | none | not backed up as a VM; the image + build record is the artifact (#175) |

Totals reconcile to the §1.1 ledger: **152 GiB provisioned steady** (template 8 +
mcp01 24 + rag01 80 + hermes01 40) = **23.3 %** of the 652.97 GiB budget, **32 GiB**
of 62.76 GiB RAM (51 %), **8 vCPU** of 32 — with the pilot-300 transition (+24 → 176)
and the rag-399 drill (+80 → 256, worst transient 43.5 %) carried as *transient*, not
steady state. The old "128–138 GiB" figure counted only `scsi0` and ignored the
template, per-change snapshot set-aside and drill overlap; it is superseded by §1.1.
This is the only configuration in the whole table that passes every gate without an
override — and only at the **pilot** caps shown (rag 80 GiB, not the ADR's 200 GiB+
production tier).

> **Trio selection is with its owner, not the agent.** The three church-tier services
> (mcp / rag / hermes) are the *only* trio placeable on hv02 under decision (2); which
> three guests actually form wave 1 is ratified jointly with the workload owner. Their
> guest definitions, ViaVitae (`vv-*`) and JolArca (`ja-*`) configuration stay in the
> **owning project repositories** — never templated into `jol-infrastructure`
> (AGENTS.md §1 rule 1; ADR-0005 §2 hard rule). This runbook holds only host/storage
> allocation.

Unresolved before `qm create` is legal: the pilot's **convert-or-destroy**
decision (300 + 301–313 = 14 ids; the trio + pilot fits, but the monitoring fleet
has no ids), and the ⚠ L2 adjacency fact that hv02's guests would sit in
**`10.40.40.0/24` alongside hv01's live production guests** (`10.40.40.10` rag,
`10.40.40.11` mcp) on the same routed segment — static DHCP/DNS allocation must
be coordinated fleet-wide, and the `.jol.lan` records are still outstanding.

### Wave 2+ — HELD

`vv-*`, `ja-*`, `ca-*` rows are **not approved for hv02** by decision (2) plus
the host doc's gated placement row. `ja-*` additionally fails PCI/Art. 9
co-residency (§0.2, ISO 27001 A.8.13) without the signed, dated, time-bounded
risk acceptance naming a revert trigger. `vv-*` is blocked independently: the
tenant has no data classification, controller determination, DPIA, Art. 28 DPA
or path convention, and co-residency with the church trio is barred while that
stands. Deploy further groups **only** after §3's wave gates pass and a capacity
plan exists per target host.

---

## 3. Wave gates — run before each wave, record output

| Gate | Command (read-only) | Pass condition | Measured today |
| --- | --- | --- | --- |
| G-1 pool headroom | `lvs --noheadings -o data_percent,metadata_percent pve/data` | committed ≤ 80 % of 816.21 GiB **after** this wave's allocations | 0.00 / 0.23 — **PASS** for wave 1, **FAIL** for the 640 GiB table |
| G-2 VG headroom | `vgs --noheadings -o vg_free pve` | enough to satisfy the pool growth the alerts assume | **16.00 g** — **FAIL** (autoextend disabled; a 10 % extend would need 81.6 GiB) |
| G-3 template | `qm config 9000` | exists, is a template, `<REV>` matches the record | **FAIL** — no VMID 9000 |
| G-4 volumes on local-lvm | `qm config <id> \| grep -c 'storage=local-lvm'` | every disk line local-lvm, **zero** `local`/`ceph`/other | n/a (0 guests) |
| G-5 guest datapath | in-guest `ping -c3 10.40.40.1` + `getent hosts <peer>` | tagged round trip proven **from the guest** | ⚠ **UNVERIFIED** — never proven; the old host-side `vtest40` test was invalid and was deleted 12:04:03Z |
| G-6 alert gate | `bash scripts/maintenance/tests/test-hv02-alert-rules.sh` (fixture) + `jol-hv02-health-check.sh` on-node + a forced breach per class | the four alert classes **fire and cannot silently pass** (fixture), then a real alert for pool **data**, **metadata** and **backup failure** is **delivered to the operator** (proof file written) | **PARTIAL** — rules fixture-proven **16/16** offline (§2 Wave 0a-fixture) and all four classes fire on the node (wave 0a); install + `TARGETS` + scheduled run + the operator outward-delivery receipt (Wave 0a-outward-delivery) still owed → this receipt is the **pre-expansion** condition |
| G-7 backup assignment | `pvesh get /cluster/backup`, `pvesm status`, `/etc/pve/priv/storage/<pbs>.enc` | job registered, datastore online, encryption key present | **FAIL** — P-6 |
| G-8 restore | drill to the ratified scratch VMID with **all** `net*` lines deleted before first boot | boots, agent answers, known file recovered, RTO ≤ 4 h | **FAIL** — never run for these guests |
| G-9 isolation | `bridge vlan show dev nic0`, `ip -br addr` | this wave's tenants share no segment they must not share; hypervisor holds **no** address in 30/40 | 30,40 only (+ kernel-default PVID 1) — **PASS** for a single-tier wave, **FAIL** for multi-tenant |
| G-10 egress / air-gap | in-guest `curl -m5 https://api.openai.com` + `getent hosts` on an external name, from **each** new guest | Hermes and RAG guests must have **no** direct WAN path (the ratified Hermes posture is air-gapped: no third-party LLM API, no agent-cloud features, EU/local egress only) | ⚠ **FAIL as designed** — the host doc proves hv02 has outbound IPv4 WAN egress with **no host-side filter**, and the MikroTik inter-VLAN deny from VLAN 40 has **never been tested**. `pve-firewall` is deliberately disabled (#170), so nothing on the node can enforce this. The egress block must be proven at the MikroTik or inside the guest **before** `lt-vilnius-01-jol-prod-hermes01` is created |

Stop conditions: node identity mismatch; any guest volume not on `local-lvm`;
pool data > 80 %; a write error or `queue_if_no_space` in `dmesg`; an unexpected
`qm list` row; a duplicate VMID or IP against the other nodes.

---

## 4. Post-wave-1 measurement (before any expansion)

1. **Real growth**: `lvs -o data_percent` delta vs the 152 GiB provisioned (§1.1 steady ledger) = the thin-provisioning
   ratio, and the **7-day slope** per guest (df inside, `du -x` per mount) — the number that decides
   whether RAG can ever reach the ADR's 200 GiB here. Nothing has written to this pool yet, so every
   growth figure in existence for hv02 is currently a guess.
2. **Metadata cost per guest**: `lvs -o metadata_percent` after 3 guests vs after N, plus a snapshot each,
   to get bytes-of-metadata per thin device — 8.33 GiB of meta LV looked free at 0.23 % and must be
   re-measured, not assumed, because metadata-full forces pool **error mode**, worse than data-full.
3. **Latency**: `fio`/`iostat`/`blktrace`/`perf`/`sar` are **all absent** from the node (probe 3 §E).
   The only baseline available is a bounded direct read of `/dev/nvme0n1`:
   `40960000 bytes in 0.270518 s = 151 MB/s` (~27 µs/4 KiB read, single-thread, sequential, **idle pool**).
   That is not a workload measurement. Either install `fio`/`sysstat` under §0.3 or run fio **inside** the
   guests and record the host-side queue contribution separately.
4. **Snapshots**: `qm snapshot` before every change (AGENTS.md §0.3) — count them, measure their data cost
   in `lvs`, and cap their age; on a pool with 16 GiB VG headroom, unbounded snapshots are the fastest
   route to a frozen fleet.
5. **Backup sizes and duration**: first `vzdump` per guest (size, dedup ratio, wall time vs the 4 h RTO),
   then confirm the **namespace-scoped** pruner actually prunes after ≥ 8 consecutive nights — never by
   reading a config field (STEP 2B finding: a datastore prune job with no `ns` does not recurse).
6. **CPU/RAM headroom**: `pvesh get /nodes/pve-prod-hv02/status --output-format json` daily max over 7 days,
   against 62.76 GiB / 32 threads, including steal and the 2400 MT/s inference ceiling.
7. **Retention review before deploying `ca-monitoring`/`ca-registry` equivalents**: Loki retention,
   container-registry garbage collection, and the `jol-monitor-db` TimescaleDB tiers
   (30 d / 1 y / 3 y) each need a GiB number **before** they are placed; the probe-interval decision for
   400 000 sites moves that figure by an order of magnitude, so it is a capacity gate, not a config detail.
8. **Isolated restore proven for the trio first**: the trio is not "accepted" until the
   `hv02-backup-restore-drill.md` Phases A–D have run for **these** VMIDs (isolated scratch
   restore, `net*` deleted before boot, known file recovered, RTO ≤ 4 h). The old 640 GiB table
   treated a guest as done at `qm create`; §0.3 and G-8 treat it as done at a **restored** guest.

> **Wave acceptance rule.** Another wave is **not** accepted until items 1–8 above are
> re-measured **after the trio is live** and §1.2 is recomputed against the measured
> consumption — the 152 GiB steady figure is a *model*, not a measurement. Every growth
> and metadata number for hv02 is currently a guess (nothing has written to the pool yet).
> Re-measure, then re-run the §1.4 option choice: if the trio's actual slope already
> approaches the 652.97 GiB budget, the next wave moves to option B or C, never to a PV
> bolted onto `pve/data`.

---

## 5. Rollback

| Object | Verb |
| --- | --- |
| A guest from this wave | `qm stop <id>` → `qm destroy <id> --purge` (purgess `local-lvm` images), then `lvs` re-read to confirm the pool returned to the pre-wave number |
| A stuck/queued guest | do **not** `lvextend` into a 16 GiB VG as a rescue; move the guest disk (`qm move`) after a verified PBS copy |
| Wrong-tenant placement | `qm stop`, snapshot, migrate to the owning host; record as a segregation incident (§0.2) |
| Alerts | remove the `TARGETS` line and the installed `/usr/local/bin/jol-hv02-health-check.sh`; no state to unwind |
| Nothing in this plan | touches boot loader, existing LVM layout, the management network or host SSH |

## 6. Governance trail

Impacts: SOC 2 CC6.1/CC7.1/CC7.2/CC8.1/A1.2; ISO 27001 A.5.19/A.8.13/A.8.15/A.8.16/A.8.22/A.8.24;
GDPR Art. 5(1)(c)/(e), Art. 9, Art. 32(1)(c); ADR-0002 §2/§6/§7, ADR-0003 §1/§4, ADR-0005 §2/§3/§4 (all **Proposed**).

> **`ca-vault` correction**: ADR-0002 line 116 defines `ca-vault` as **HashiCorp Vault CE**
> ("3-node Raft HA when cluster size permits"), not the internal CA. STEP 2B drilled the
> **internal CA** on the operator's answer and raised **issue #176**. Those findings are valid for the CA,
> but they **do not** discharge the Vault recovery gate: shamir/unseal-key custody, raft snapshot restore
> and a boot-from-sealed-state test have never been run, and 3-node Raft HA is impossible on a single
> non-clustered node. **The `ca-vault` half of STEP 2B is RE-OPENED as UNVERIFIED.**
> Probed 2026-12-01T14:11:21Z: Vault is **absent** on this node (no binary, no unit, no listener on
> 8200/8201, `/etc/vault.d` and `/var/lib/vault` absent) and `pvecm status` reports no cluster. Clarified on
> #176 by comment; this whole STEP 4 assessment is tracked as **issue #177 / CR-20261201-03**.

## Change History

| Timestamp (UTC) | Change | Evidence |
| --- | --- | --- |
| 2026-12-01T13:56Z | Created from the STEP 4 instruction; five read-only probes 13:50:39Z–13:55:09Z; four owner decisions recorded; 640 GiB table rejected on measurement; wave 0 re-scoped to the existing fleet watchdog after `ca-monitoring` failed placement and the no-self-monitoring rule | evidence §21 |
| 2026-12-01T14:07Z | Wave 0a executed as preparation: `scripts/maintenance/hv02-health-check.sh` authored (10 gates) and functionally tested against the live node three times — 3 genuine alerts on an empty node, zero false positives, both pool classes fire under a forced threshold, growth branch verified, `shellcheck -S style` clean. G-6 moved FAIL → PARTIAL. Nothing installed on the node; test writes went to `/tmp/hv02wd` only | evidence §21 |
| 2026-12-01T14:14Z | §0.3 change record opened as **issue #177 (CR-20261201-03)** at 14:13:04Z, labels `infrastructure` + `change-request`; scope-clarifying comment posted on **#176** at 14:11:57Z recording that `ca-vault` is HashiCorp Vault CE (ADR-0002 line 116) so CA-D1…CA-D7 do not discharge the Vault recovery gate, backed by a read-only Vault probe at 14:11:21Z (`command -v vault` ABSENT, no unit, no :8200/:8201 listener, `/etc/vault.d` + `/var/lib/vault` absent, `pvecm status` reports no cluster); CHANGELOG row added at 14:13:51Z. Validators: `check-changelog-table.py` **PASS** (121 data rows, 0 NEW violations), `check-record-stamps.py` **PASS**, `rowcount-check.py` on the host doc and this runbook **rc=0**. Still zero production mutation | evidence §21 S-11; issues #173 #174 #175 #176 #177 |
| 2026-12-01T17:44:23Z | **Capacity plan rebuilt + alerting proven offline (PROMPT 5, #177).** §1.1 per-VM ledger and §1.2 per-wave ledger added — the rejected 640 GiB table is superseded: church trio **152 GiB provisioned steady (23.3 % of the 652.97 GiB budget), 284 GiB worst-transient (43.5 %)** counting the template, pilot-300 transition, rag-399 restore overlap and per-change snapshots it had omitted; §1.3 CPU/RAM/single-NVMe peak-I/O budget; §1.4 options A/B/C compared with an explicit storage-expansion boundary (no pvcreate/vgextend/lvextend into the existing `pve` VG). New negative-control fixture `scripts/maintenance/tests/test-hv02-alert-rules.sh` extracts+sources gates 1/2/5 (never copies), **16/16 green**. Wave 1 totals reconciled to §1.1 and the trio-selection-with-owner + vv-*/ja-* config-in-owning-repo rule recorded. §4 gains item 8 (isolated restore for these VMIDs) and a wave-acceptance re-measure rule; G-6 + a new Wave 0a-outward-delivery section make operator-proven outward delivery for pool data/metadata and backup failure the pre-expansion condition. Zero production mutation | this issue #177; evidence §21 |
