# mcp-prod-lt01

> **⚠ DELETED 2026-12-06 — VMID 101 no longer exists.** This VM ran on
> pve-prod-hv01, which was deleted; the source is destroyed. **Nothing on this
> page is a current configuration source.** Its `inventory/prod/hosts.yml` entry
> and `inventory/prod/host_vars/mcp-prod-lt01.yml` were removed 2026-12-06.
> **Backups are RETAINED on pbs01** — `ns/jol-hv01/vm/101`, 9 snapshots, newest
> `2026-11-10T00:00:05Z` (verified read-only 2026-12-06).
> ⚠ **COMPLIANCE — `ns/jol-hv01/vm/101` holds the ONLY surviving copy of the
> SOC 2 CC7.2 MCP tool-invocation trail** (`/var/log/jol-mcp/audit.jsonl`, the
> ADR-004 "every invocation logged" evidence). There is no independent immutable
> store and no off-site replica. Treat this group as the system of record for that
> control until an export or scratch-VMID restore drill preserves the trail
> elsewhere; deleting it would destroy the audit evidence irreversibly.
>
> 🛑 **CORRECTION 2026-12-06 — THAT EXPORT IS IMPOSSIBLE, AND THE TRAIL IS ALREADY
> LOST, NOT MERELY AT RISK.** The PBS client-side encryption key `pbs01.enc` existed only
> on pve-prod-hv01, which was a **single-node cluster** and is now deleted; no copy exists
> on hv02, on hv03, anywhere on the custodian workstation, or in any escrow channel. The
> 2026-10-31 negative test proved a restore is **refused** without that key (`rc=255`,
> `no encryption key file found`), so the scratch-VMID drill proposed above can **never**
> read this group. **The SOC 2 CC7.2 MCP tool-invocation trail is therefore unrecoverable.**
> Required handling: raise it as a CC7.2 **evidence-availability gap** and assess the
> period-of-record impact for any attestation covering 2026-08 → 2026-11. It is **not** a
> data-confidentiality breach — the ciphertext was never readable without the key, and
> there is no evidence the key was copied — but that distinction must be made by the DPO
> and the SOC 2 engagement lead, not assumed here. Full reasoning and the retention
> determination: `docs/compliance/erasure-log.md`.

| Field              | Value                                      |
|--------------------|--------------------------------------------|
| **Hostname**       | mcp-prod-lt01                              |
| **Role**           | mcp                                        |
| **Environment**    | prod                                       |
| **VLAN**           | 40                                         |
| **Static IP**      | 10.40.40.11                                |
| **OS**             | Ubuntu 24.04 LTS (VM)                      |
| **Owner**          | jol-admin                                  |
| **Purpose**        | Model Context Protocol server, tool registry, agent integrations |
| **SSH Policy**     | key-only                                   |
| **Backup Enabled** | **yes (re-verified 2026-11-01)** — nightly `vzdump` on pve-prod-hv01 → pbs01 ns `jol-hv01`; VMID 101 newest snapshot `2026-11-01T00:00:04Z` (10 consecutive OK local nights) |
| **Monitoring**     | yes (node-exporter)                        |
| **VMID**           | 101                                        |
| **Hypervisor**     | pve-prod-hv01                              |

## Role Description

Model Context Protocol server providing tool registry, agent integrations,
and MCP endpoint services for the Hermes agent and RAG pipelines.

## Resources

| Resource | Allocation |
|----------|-----------|
| vCPU     | 2         |
| RAM      | 8 GB      |
| Disk     | 50 GB (NVMe thin) |

## Network

- VLAN 40 — AI Services segment (10.40.40.0/24)
- Gateway: 10.40.40.1 (Proxmox NAT bridge)
- Ollama access: 10.30.30.10:11434 (VLAN 30, routed)
- Ingress restricted to internal service mesh and bastion only

## SSH Policy

- Password authentication **disabled**
- Key-only access via centrally managed SSH keys
- Root login disabled; administrative access via `jol-admin` + sudo
- Idle session timeout: 15 minutes

## Firewall Ports

| Port | Service        | Access       | Status |
|------|----------------|--------------|--------|
| 22   | SSH            | bastion only | UFW: allow from 10.40.40.0/24 and 10.60.60.0/24 |
| 3000 | MCP API        | internal     | not yet open — servers currently run MCP-over-stdio (no listener) |
| 9100 | node-exporter  | monitoring   | UFW: allow from 10.40.40.0/24 (node_exporter 1.8.2 installed 2026-08-12, bound to 10.40.40.11) |

UFW: default deny incoming, allow outgoing, enabled at boot (2026-08-03).

## Backup Policy

**Working baseline (verified 2026-10-31T20:36Z — read-only probes in
`docs/compliance/evidence/hv01-backup-baseline-20261031.txt`)**

- Off-host VM backup **IS in force**: hypervisor job `hv01-nightly-pbs` (`schedule 02:00`
  Europe/Vilnius, `vmid 100,101,102`, `mode snapshot`, `compress zstd`, `prune-backups
  keep-daily=7,keep-weekly=4,keep-monthly=6`, `repeat-missed 1`) → datastore `pbs01` (active),
  namespace `jol-hv01`.
- **10** consecutive scheduled OK runs (local nights 2026-10-23 → **2026-11-01**, re-measured
  2026-11-01T15:21Z from the hypervisor's task epochs); VMID 101 holds **8** groups, newest
  `2026-11-01T00:00:04Z` ⇒ **RPO 24 h met** (age 15.4 h at probe time, `verification.state=ok`).
- The bare repo `/opt/jol/git/jol-mcp-servers.git` and `/etc/jol-mcp/mcp.env` are **no longer
  single copies** — both are inside the VMID 101 disk image that is now replicated off-host and
  client-side encrypted.
- **Restore drill PASSED for THIS VMID on 2026-10-31T22:41Z** (issue #135): `qmrestore` of
  `pbs01:backup/vm/101/2026-10-31T00:00:10Z` → scratch VMID 199, 53,687,091,200 bytes in 10.3 s at
  4.97 GB/s with **91 % zeroes** (dedup + decryption with the stored key both proven by a real
  write), `net0` deleted **before** the first boot (the clone still carries `10.40.40.11` while this
  VM is live), guest agent responsive at 80 s, `get-fsinfo` returned real block devices and
  `qm guest exec 199 -- /bin/hostname` answered **`mcp-prod-lt01`** — the identity check that proves
  the correct disk came back, not merely a booting kernel. Then `destroy --purge`: `vm199_lv_count=0`,
  thin pool unchanged at 5.93 %, live tenant `qm status 101` → running throughout.
- **The same window proved the encryption is real**: with `/etc/pve/priv/storage/pbs01.enc` moved
  aside, the identical restore was **refused** (`rc=255`, `encryption configured … but no encryption
  key file found!`) — the fleet's first pass of the gate carried as `□` since 2026-08-01. Every
  earlier “decrypted successfully” claim depended on that key being mandatory; now it is measured.
  The key was restored and re-proven by a second successful restore minutes later (`rc=0`).
- **Offline filesystem check of this VM's own restored image: EXECUTED 2026-10-31T23:04Z**
  (issue #137) — `e2fsck -fn` over loop-mapped partitions of the scratch restore, image never
  booted: `/boot` clean (rc=0); `/` rc=**4**, i.e. 24 orphan-list inodes + one zero-dtime deleted
  inode + negative block/inode bitmap differences with the superblock still `state: clean`, and no
  severe marker at all. vzdump logged `freeze`/`thaw`, so it is a quiesced copy carrying pending
  deletion bookkeeping that ext4 clears at mount — which is what the successful boots demonstrated.
  Recorded as an accepted residual, not as "clean". Relevance here: this guest holds
  `/var/log/jol-mcp/audit.jsonl` (ADR-004 trail) and the only copy-on-host of the MCP deploy repo.
- **That leg was re-run 2026-11-01T16:11Z on `vm/101/2026-11-01T00:00:04Z`, because the first one had
  never opened the EFI partition** (issue #137, evidence §12b/§12c): the record claimed `fsck.vfat`
  was absent on the hypervisor, which was false, and checking for real returns **rc=1 on the ESP** —
  FAT dirty bit set ("was not properly unmounted") + a boot-sector/backup difference at offset 65.
  `/` again rc=4 (38 orphan-list inodes + one zero-dtime, 0 severe markers), `/boot` rc=0 clean.
  Accepted as a named residual: FAT has no journal, so the agent freeze leaves that marker in every
  nightly image; clearing it would be a repair, and a proof exercise does not repair what it judges.
  `audit.jsonl` therefore sits on a volume whose *content* integrity is measured (0 severe markers)
  and whose *unmount cleanliness* is knowingly not — the log's recoverability is not in question.
- Still open: the 3-2-1 "one off-site" leg (pbs01 `remote list` → empty, verified 2026-10-31);
  `/var/log/jol-mcp/audit.jsonl` inherits the same single-site exposure.

RPO: 24 h (met) | RTO: 4 h — restore path measured at **~10 s of data movement** for this VMID
(plus boot/agent ~80 s) on 2026-11-01; the 4 h figure is now a wide upper bound, not an estimate.

**History**: on 2026-10-21 this page claimed a nightly PBS backup that did not exist; the
same-day inspection found no datastore on the hypervisor and a `jobs.cfg` section the scheduler
parser rejected. Recorded then, closed 2026-10-22 by `docs/runbooks/hv01-storage-backup-reconfiguration.md`.

## Monitoring Expectations

- Node-level metrics: CPU, memory, disk, network via node-exporter
- Alerting: host unreachable > 2 min, disk > 90 %
- Log shipping to centralised logging stack

## Deployment — jol-mcp-servers (manual, per repository strategy)

- App path: `/opt/jol-mcp-servers` (owned by service account `mcp-svc`, nologin)
- Bare git repo: `/opt/jol/git/jol-mcp-servers.git` with `post-receive` hook that
  checks out `main` into the app path, fixes ownership, and restarts services
- Sync procedure from workstation: `git push mcp-prod main`
  (remote `mcp-prod` in `/opt/jol/repos/jol-mcp-servers`, uses SSH ProxyJump alias)
- Python venv: `/opt/jol-mcp-servers/.venv` (uv, Python 3.12; wheels mirrored
  in `/opt/jol-mcp-servers/.wheels`, `uv` binary at `/usr/local/bin/uv`).
  Note (2026-08-12): the VM currently HAS internet egress (apt/github reachable),
  but the offline-wheel pattern is retained as the documented dependency path
- Pinned SDK: `mcp==1.29.0` (repo imports `mcp.server.fastmcp`, removed in mcp 2.x)
- systemd units: `jol-git-server`, `jol-jira-server`, `jol-compliance-server`,
  `jol-docs-server` (enabled at boot, stdio transport kept alive under systemd)
- Hardening drop-in on all 4 units:
  `/etc/systemd/system/jol-*-server.service.d/10-jol-hardening.conf`
  (PrivateTmp, PrivateDevices, ProtectKernel*, ProtectControlGroups,
  RestrictSUIDSGID, LockPersonality, SystemCallArchitectures=native, UMask=0027)
- Config: `/etc/jol-mcp/mcp.env` (`JOL_MCP_*` env vars, auditd-watched);
  audit log LIVE at `/var/log/jol-mcp/audit.jsonl` (OCSF JSON Lines via
  `shared/audit/integration.register_audited_tools` — every tool invocation
  logged; dir `mcp-svc:mcp-svc` 0750; rotated by `/etc/logrotate.d/jol-mcp`,
  daily, 14× compressed)
- No Jira/Bitrix credentials configured — external integrations unconfigured until
  secrets handling is decided
- Deployment/reconcile procedure: `docs/runbooks/mcp-prod-lt01-deployment.md`

## Fleet Hardening (applied 2026-08-12 via `harden-ai-hosts.yml`)

- CIS Ubuntu 24.04 Level 1 subset via Ansible role `common`
- auditd rules (immutable, `-e 2`): identity, sudoers, sshd, ufw, secrets incl.
  `-w /etc/jol-mcp/mcp.env -p wa -k jol_secrets` — changing audit rules
  requires reboot + change record
- AIDE baseline with nightly integrity check (04:15 UTC)
- fail2ban (sshd jail, banaction=ufw, 3 strikes / 1 h ban)
- chrony time sync; unattended-upgrades for security patches
- node_exporter 1.8.2 (sandboxed fleet-standard unit, binds 10.40.40.11:9100)

## Change History

| Date       | Change | Evidence |
|------------|--------|----------|
| 2026-08-03 | Initial MCP deployment (4 stdio units, post-receive deploy) | unit mtimes |
| 2026-08-12 | Change request #29; snapshot `pre-mcp-fix-20260812-2213` before reconcile | GitHub issue #29; qm listsnapshot 101 |
| 2026-08-12 | First-time fleet hardening (harden-ai-hosts.yml --limit mcp-prod-lt01): auditd/AIDE/fail2ban/chrony/node_exporter/qemu-guest-agent; host_vars added | /tmp/harden-mcp-run{,2,3,4}-*.log |
| 2026-08-12 | Audit runtime fix: `/var/log/jol-mcp` perms (mcp-svc 0750), logrotate (14d), units restarted; smoke test 4/4 PASS, audit.jsonl live | /tmp/mcp_smoke.py run 2026-08-12 |
| 2026-08-12 | systemd hardening drop-ins on all 4 MCP units, rolling restart; exposure 6.3 MEDIUM | systemd-analyze security |
| 2026-08-18 | **M3 remediation** (P2 gate finding 2026-08-17): snapshot `pre-m3-fix-20260818-0014`; `/etc/jol-mcp/mcp.env` backed up (`.bak.20260818-0014`, 640 root:mcp-svc preserved) + `JOL_MCP_GIT_REPO_ROOT=/opt/jol/repos` added; inspectable work-tree clone provisioned at `/opt/jol/repos/jol-mcp-servers` (from `/opt/jol/git/jol-mcp-servers.git`, HEAD c226602, owned `mcp-svc:mcp-svc` — git safe.directory requires owner == invoking user); `jol-git-server` restarted; end-to-end MCP `tools/call git_status` → "Working tree clean" + audit.jsonl `Success`; re-gate 14/14 PASS (guest-exec-mcp-prod-lt01-20260818 log, jol-compliance audit-evidence) | qm guest exec session 2026-08-18 |
| 2026-10-22 | VMID 101 included in the new hypervisor backup job `hv01-nightly-pbs` (first manual `vzdump` OK, 54 GB group in ns `jol-hv01`) | `docs/compliance/evidence/pbs01-admin-ssh-20261022.txt` §17 |
| 2026-10-31 | **Backup baseline re-verified read-only; "Backup Enabled: NO (2026-10-21)" corrected to YES.** 9 consecutive scheduled OK nightlies, newest vm/101 group `2026-10-31T00:00:10Z`; vm/101 restore drill still NOT performed (the 2026-10-22 drill used vm/102) | `docs/compliance/evidence/hv01-backup-baseline-20261031.txt` |
| 2026-10-31 22:41Z | **vm/101 restore drill PASSED (issue #135)** — `vm/101/2026-10-31T00:00:10Z` → scratch VMID 199, `net0` removed before boot, agent at 80 s, guest hostname confirmed as `mcp-prod-lt01`, destroyed clean with 0 LV residue; and the **negative-encryption test passed** for the first time in the fleet (key file aside → restore refused with `no encryption key file found`, rc=255; key restored and re-proven by a second successful restore). The bare repo, `mcp.env` and `audit.jsonl` are therefore now known-recoverable, not assumed | `docs/compliance/evidence/hv01-backup-baseline-20261031.txt` §10 |
| 2026-10-31 23:04Z | **Offline `e2fsck` leg executed on this VMID's restored image (issue #137)** — `/boot` rc=0 clean; `/` rc=**4** (24 orphan-list inodes, one zero-dtime deleted inode, negative block/inode bitmap differences) with superblock `state: clean` and **no** severe marker; vzdump logged `freeze`+`thaw`, so it is a quiesced copy holding pending-deletion bookkeeping that ext4 clears at mount — accepted as a named residual, not retitled clean. Teardown verified by post-state (0 LV, 0 loop mappings, pool back to 5.93 %) after run 1 of the harness leaked both | `docs/compliance/evidence/hv01-backup-baseline-20261031.txt` §11 |

## Maintenance Notes

- Kernel patching during approved maintenance windows only
- Reboot required for kernel updates — schedule with AI team
- All changes tracked via ticket and recorded in change log
- MCP deployment config stays manual (no Ansible role) until extraction trigger
