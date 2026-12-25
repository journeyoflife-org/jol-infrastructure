# prox01

| Field              | Value                                      |
|--------------------|--------------------------------------------|
| **Hostname**       | prox01                                     |
| **Role**           | hypervisor (compute node)                  |
| **Environment**    | prod                                       |
| **Status**         | **In provisioning** (started 2026-08-06)   |
| **VLAN**           | 60 (Proxmox management), 10 (iDRAC OOB)    |
| **Static IP**      | 10.60.60.10                                |
| **OOB Management** | iDRAC9 — 10.10.10.11 (Gi1/0/40, VLAN 10)   |
| **OS**             | Proxmox VE 9.2 (Debian 13 Trixie)          |
| **Owner**          | jol-admin                                  |
| **Purpose**        | R640 cluster Node 1 — compute for AI service VMs |
| **SSH Policy**     | key-only                                   |
| **Backup Enabled** | yes (PBS — pbs01, nightly encrypted)       |
| **Monitoring**     | planned (node-exporter, netdata)           |

## Role Description

First node of the Dell R640 Proxmox cluster (prox01–prox03). Provisioning
runbook: `docs/runbooks/proxmox-r640-provisioning.md`.

## Hardware

| Component     | Specification                             |
|---------------|-------------------------------------------|
| Platform      | Dell PowerEdge R640                        |
| Service Tag   | JBJ1BW2                                    |
| CPU           | 2× Intel Xeon Gold 6138 @ 2.00 GHz (Skylake-SP, Model 85 Stepping 4), 20 cores per socket = 40 cores total; thread count pending `lscpu` (HT state) — recorded from `racadm hwinventory` 2026-08-30 |
| RAM           | 96 GB — 12× 8 GB DDR4-2400 single-rank, multi-bit ECC; 12 of 24 slots used (12 free) — recorded from `racadm hwinventory` 2026-08-30 |
| Boot Disks    | 2× HP 480 GB SAS SSD → ZFS mirror (`rpool`) |
| Data Disks    | 6× HPE 1.92 TB SATA SSD → ZFS data pool (post-install) |
| Storage Ctrl  | PERC H730P Mini — 8× single-disk RAID-0 VDs (Write Through / No Read Ahead); ZFS mirror on top; HBA330 swap still recommended long-term |
| PSU           | 2× hot-swap (Slot 1+2, fw 00.1B.53)        |
| iDRAC         | iDRAC9 **Enterprise** (license verified via iDRAC session 2026-08-30) |

### Firmware (recorded 2026-08-06, iDRAC Firmware Update page)

| Component | Version |
|-----------|---------|
| BIOS | 2.27.0 |
| iDRAC9 / Lifecycle Controller | 7.00.00.184 |
| PERC H730P Mini | 25.5.9.0001 |
| Backplane 1 | 4.35 |
| System CPLD | 1.0.2 |
| PSU (Slot 1+2) | 00.1B.53 |
| Intel X520/I350 rNDC NICs | 22.5.7 |

## Network

| Interface | IP / Role            | VLAN | Switch Port | Status |
|-----------|----------------------|------|-------------|--------|
| vmbr0 ← nic1 (I350 1G copper, MAC 24:6e:96:cb:ff:cd) | 10.60.60.10/24, gw 10.60.60.1 | 60 | Gi1/0/11 | In provisioning |
| nic0 (I350 1G copper, MAC 24:6e:96:cb:ff:cc) | no IP — spare/failover, bond candidate | 60 | Gi1/0/10 | Cabled, not addressed |
| nic2/nic3 (X520 10G SFP+) | unused — **no fiber on site** | — | — | Dark |
| iSCSI NIC  | 10.70.70.20 (planned) | 70 | Gi1/0/23 | Deferred (decision D6) |
| iDRAC9     | 10.10.10.11/24       | 10   | Gi1/0/40    | Reachable |

- DNS: internal resolver via MikroTik inter-VLAN routing
- Web UI: https://10.60.60.10:8006 (management VLANs only)
- Never assign 10.60.60.10 to Gi1/0/10 as well — same IP on two switch
  ports causes MAC-flapping and port-security violations. Configure a bond
  first (see runbook Phase 5).

## Storage

| Pool   | Type       | Disks | Usable (approx.) | Status |
|--------|------------|-------|------------------|--------|
| rpool  | ZFS mirror | 2× 480 GB SAS | ~430 GiB | Installed with PVE |
| data   | ZFS raidz2 (planned) | 6× 1.92 TB SATA | ~7.3 TiB | Post-install |

- Boot pool: `ashift=12`, `compress=zstd`, `checksum=on`
- Data drives: HP/HPE-branded in Dell backplane — functionally fine,
  reported as non-certified (cosmetic)

## SSH Policy

- Password authentication **disabled**
- Key-only access via centrally managed SSH keys
- Root login: prohibit-password (key-only)
- Idle session timeout: 15 minutes
- fail2ban: 3 attempts = 24h ban

## Security Controls

- Firewall: default deny incoming, allow 22/tcp, 8006/tcp (mgmt VLANs only)
- auditd: enabled for syscall auditing
- chrony: NTP synchronisation (SOC2 CC7.2)
- fail2ban: SSH brute-force protection
- iDRAC hardening: telnet disabled, TLS ≥ 1.2, NTP enabled,
  root password rotated on provisioning (see runbook Phase 4)
- iDRAC config backup stored **outside the repo** (secrets manager)

## OOB Management (iDRAC9)

- RACADM over SSH is the permanent management path (from admin01):
  `ssh root@10.10.10.11 racadm <command>` — no OMSA on the PVE host.
- Known issue resolved at provisioning: Storage → Controllers tab missing;
  fixed per Dell KB 000388426
  (`set system.storage.LimitExternalHBATopology Enabled`).

## Backup Policy

- VM backups via Proxmox Backup Server (pbs01)
- Schedule: nightly 02:00 UTC
- Encryption: client-side (PBS)
- RPO: 24 h | RTO: 4 h
- Note: ZFS mirror is redundancy, **not** a backup

## Maintenance Notes

- Firmware versions (iDRAC / BIOS / storage controller) must be recorded
  here after each update — see runbook recommendation #4
- Kernel updates require reboot — schedule with maintenance window
- PVE package updates via no-subscription repository
- All changes tracked via ticket and recorded in change log

## Risk Acceptance

| Risk | Mitigation |
|------|-----------|
| HP/HPE drives in Dell backplane (non-certified) | Monitor SMART via `smartd`; fan behaviour workaround in runbook Phase 2 |
| PERC RAID controller lacks true HBA mode (if present) | Single-disk RAID-0 VDs, Write-Through; HBA330 swap recommended |
| ZFS mirror boot = single-node resilience only | PBS nightly backups; prox02/prox03 cluster planned |
| iDRAC on management VLAN | VLAN 10 segmented; key/strong-auth; TLS 1.2+ only |

## Virtual Machines — PLANNED, NOT PROVISIONED

Measured `qm list` 2026-12-25: **zero workload guests**; the node holds only
template **9010 `tpl-ubuntu2404`**. The 18-guest fleet below (VMIDs 1001–1018)
is **planned** and must NOT be recorded as live anywhere until `qm list` shows
each guest. Two naming defects in the plan, to correct at provisioning time:
`…-jol-prod-api0` lacks the two-digit `<NN>` instance suffix required by
ADR-0003 §1, and `…-jol-stg-app01` uses env token `stg`, which is not in the
closed list {`prod`,`stage`,`lab`} — it must be `stage`. The 1001–1018 block is
unratified and needs a #174-style ratification before first use.

| VMID | Planned name | Note |
|------|--------------|------|
| 1001 | `lt-vilnius-01-jol-prod-edge01` | planned |
| 1002 | `lt-vilnius-01-jol-prod-app01` | planned |
| 1003 | `lt-vilnius-01-jol-prod-api01` | plan said `api0` — `<NN>` suffix defect |
| 1004 | `lt-vilnius-01-jol-prod-worker01` | planned |
| 1005 | `lt-vilnius-01-jol-prod-db-pg01` | planned |
| 1006 | `lt-vilnius-01-jol-prod-cache01` | planned |
| 1007 | `lt-vilnius-01-jol-prod-bitrix2401` | planned |
| 1008 | `lt-vilnius-01-jol-prod-bitrixdb01` | planned |
| 1009 | `lt-vilnius-01-jol-prod-files01` | planned |
| 1010 | `lt-vilnius-01-jol-prod-identity01` | planned |
| 1011 | `lt-vilnius-01-jol-prod-ops01` | planned |
| 1012 | `lt-vilnius-01-jol-prod-logs01` | planned |
| 1013 | `lt-vilnius-01-jol-prod-audit01` | planned |
| 1014 | `lt-vilnius-01-jol-prod-admin01` | planned |
| 1015 | `lt-vilnius-01-jol-prod-runner01` | planned |
| 1016 | `lt-vilnius-01-jol-stage-app01` | plan said `stg` — invalid env token |
| 1017 | `lt-vilnius-01-jol-prod-search01` | planned |
| 1018 | `lt-vilnius-01-jol-prod-backup01` | planned |

## Provisioning Log

- **2026-08-06**: provisioning started. iDRAC9 reachable at 10.10.10.11;
  Storage → Controllers tab missing (Dell KB 000388426 workaround queued).
  Credential hygiene action raised: pre-existing iDRAC password treated as
  compromised and scheduled for rotation (runbook Phase 4).
- **2026-08-06**: storage controller restored — PERC H730P Mini detected
  after BIOS defaults / flea-power drain; 8× single-disk RAID-0 VDs created
  (Write Through / No Read Ahead). iDRAC SSH host keys regenerated by the
  firmware update: stale ECDSA entry removed from admin01 known_hosts, new
  ED25519 fingerprint verified on-site (service tag JBJ1BW2) and accepted.
- **2026-08-23**: Phase 0 reachability probe from admin01 — iDRAC
  (10.10.10.11, VLAN 10) reachable; ALL VLAN 60/40 targets (10.60.60.1
  gateway, 10.60.60.10, 10.60.60.20, 10.40.40.10) return "No route to
  host": MikroTik RB5009 inter-VLAN path DOWN — consistent with the
  documented SPOF G6 / INC-20260814 pattern. Hardware inventory (D1)
  BLOCKED until edge restoration; racadm additionally requires an
  interactive iDRAC session (no secrets in automation). Evidence:
  `docs/compliance/evidence/execution/p0/prox01-reachability-probe-20260823-2026.txt`.
- **2026-08-30**: D1 hardware inventory attempt #2 — edge restored
  (vlan-audit-2026-08-29 F1): prox01 ICMP 0 % loss, PVE web UI (8006/TLS)
  serving, sshd completes KEX (OpenSSH_10.0p2 Debian-7+deb13u4, host key
  matches known_hosts) but **all key auth denied** (root + jol-admin, from
  workstation and via hv01) — fleet keys not yet authorized on this new
  host (provisioning gap, not a host fault). CPU/RAM/VM list remain
  ⚠ UNVERIFIED — manual check required via console/iDRAC virtual console;
  commands recorded in the evidence file. COMPLIANCE FLAG F-D1: sshd
  advertises `publickey,password` — contradicts the key-only SSH policy
  above; verify + remediate from the console. Evidence:
  `docs/compliance/evidence/execution/p0/prox01-hw-inventory-attempt-20260830-0223.txt`.
- **2026-08-30**: D1 hardware inventory **RECORDED** from iDRAC9 Enterprise
  session (`racadm hwinventory`, operator console): 2× Intel Xeon Gold 6138
  @ 2.00 GHz (20 cores/socket, 40 cores total; thread count pending
  `lscpu`), 96 GB DDR4-2400 ECC (12× 8 GB, 12/24 slots used). Flag F-D1
  (sshd password authentication) reported FIXED + VERIFIED in the same
  session; remote re-verification pending — fleet SSH keys still denied
  from the workstation (probe rc=255), authorized-key authorization owed.
  Capacity baseline re-computed with real numbers (0.50 RAM ratio — PASS);
  remaining D1 gates: `data` pool creation, ARC cap recording, `lscpu`.
