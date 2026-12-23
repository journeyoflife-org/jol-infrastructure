# terraform.jol.lan

Ground-truth host record for the church (JOL) infrastructure-as-code control plane.
The filename uses the FQDN form because every repo citation (ADR-010, ADR-011,
`docs/network/dell-n2048-port-table.md`, `docs/compliance/sops-age-key-custody-plan.md`)
refers to this host as `terraform.jol.lan`; the bare static hostname is `terraform`.

> **Scope (ADR-010 / ADR-011 Option A).** This host is the **church (JOL) control plane
> only.** It must not hold, read, or apply any other controller's state. Sibling planes
> `terraform.jolarca.*`, `terraform.viavitae.*`, `terraform.custosarcae.*` are ADR-011
> design targets and are **not** asserted here. This host is a control plane, not a managed
> target, so it is deliberately **absent** from `inventory/prod/hosts.yml`.

## Identity

| Field | Value |
|-------|-------|
| Static hostname | `terraform` (verified 2026-12-23 console read-back) |
| FQDN | `terraform.jol.lan` — DNS-resolving to 10.60.60.33 |
| Role | church (JOL) Terraform/OpenTofu + Ansible control host |
| Environment | prod |
| VLAN | 60 (management) |
| Static IP | 10.60.60.33/24 |
| Gateway / DNS | 10.60.60.1 (MikroTik RB5009); search domain `jol.lan` |
| OS | Ubuntu 24.04.5 LTS (VERSION_ID 24.04), full-disk LUKS — verified 2026-12-23 via /etc/os-release read-back |
| Hardware | ASUS K53SJ laptop |
| Asset ID | `B6N0AS06949922A` (DMI `system-serial-number`; operator console `sudo dmidecode -s system-serial-number`, measured 2026-12-23) |
| Owner | jol-admin (sole owner) |
| SSH policy | key-only, user `jol` |
| State backend | local — `terraform/environments/prod/backend.tf` (ADR-010) |
| Ansible inventory | absent by design (control host, not a managed target) |

## Hardware

| Component | Specification |
|-----------|---------------|
| Platform | ASUS K53SJ laptop |
| Wired NIC | `enp3s0` — Realtek RTL8111/8168, MAC `f4:6d:04:57:51:71` |
| Wireless | **physically removed** (was Qualcomm Atheros `wlp3s0`); verified no wireless interface, single default route via `enp3s0` |
| Boot disk | Samsung SSD 850 (`/dev/sda`); `sda2` /boot ext4, `sda3` LUKS then LVM |
| Root | `/` = 100 GB (ADR-010) |

NIC name erratum: first recorded here as `enp4s0`; corrected to `enp3s0` 2026-12-19 from
live `ip -br link` plus netplan (PR #256, commit 87d8866). Do not "fix" other hosts'
`enp4s0` — it is correct for their own chassis.

## Network

| NIC | Kernel name | IP | VLAN | Gateway | Status |
|-----|-------------|----|------|---------|--------|
| wired | `enp3s0` | 10.60.60.33/24 | 60 (Mgmt) | 10.60.60.1 | Active |

- Switch port: N2048 **Gi1/0/9**, access VLAN 60, description `TERRAFORM-K53SJ-mgmt-VLAN60` (renamed 2026-12-24 from `TERRAFORM-X509-mgmt-VLAN60` — description-only, issue #298; post-save read-back evidence `.staging/n2048-rename-readback-20261224.txt`),
  promoted spare to Active 2026-12-16 (issue #253), no port-security. Binding is by MAC
  `…57:51:71` plus access VLAN 60.
- DNS: `terraform.jol.lan` resolves to `10.60.60.33` (MikroTik static A record) — verified
  2026-12-23 via `getent hosts terraform.jol.lan`.
- `/etc/hosts`: `127.0.1.1 terraform` — short name only, no FQDN entry (see Deviations).

## Disk encryption (LUKS)

- Full-disk LUKS: `/dev/sda3` = `crypto_LUKS` then LVM (ADR-010 L38).
- Header UUID `aa657af9-717d-4166-b2aa-3b401324a9e0`; **single Slot 0** (Slots 1 and 2 killed
  2026-12-18 via `luksKillSlot`, Slot 0 re-proven `cryptsetup open --test-passphrase` rc=0).
- Header image `luks-header-terraform-20261218-final.img`, sha256 `0b8ca6ce3141a5f4…`,
  byte-identical in dual custody: church DR-JOL stick `custody/` plus workstation `~/custody/`.
- Passphrase: sealed paper envelope, on-site safe (Vaultwarden non-serving per #195).
- Custody register row: `docs/compliance/sops-age-key-custody-plan.md` §3b — **CLOSED 2026-12-18**.
- ⚠ Segregation caveat retained: the church stick also holds `JOL-S1.share` (a
  custos-arcae-plane header on church medium) — a D6 rotation trigger under the segregation rule.

## SSH policy

- User `jol`, key-only. Drop-in `/etc/ssh/sshd_config.d/90-jol.conf`:
  `PasswordAuthentication no`, `PubkeyAuthentication yes`, `PermitRootLogin prohibit-password`.
- Host key (post-reinstall, ED25519): `SHA256:OSoYpijrl1eAk8JQruCmX0thLIUqCKBc/pwo6LGb4jM`
  (recorded at `docs/network/dell-n2048-port-table.md` L190).
- Reachable by IP `ssh jol@10.60.60.33` (proven) and by name `terraform.jol.lan` (DNS resolves).

## Toolchain (control-host services)

Verified 2026-12-16 by a `command -v` census (session record — no repo toolchain doc exists):

| Tool | Version | Note |
|------|---------|------|
| OpenTofu | v1.13.11 | the IaC CLI actually installed |
| ansible-core | 2.16.3 | full `ansible` metapackage NOT installed; collections need `ansible-galaxy` |
| age | 1.1.1 | SOPS recipient |
| restic | 0.16.4 | off-host state backup |
| sops | 3.9.4 | hash-authentic |
| git / shellcheck / yaml | present | |
| postgresql-client | **absent** | correct — ADR-010 local backend, no Postgres |

Timezone: `Europe/Vilnius`.

## Control-plane scope

- **ADR-010** (`docs/adr/ADR-010-terraform-state-local-control-host.md`): LOCAL state backend
  on this host. prox01 VMIDs 205 (`tfstate-prod-01`) and 207 (`tf-runner-prod-01`) destroyed
  under issue #253; `tf_runner` and `tf_state_db` inventory groups removed 2026-12-17; role
  `terraform_state_db` DEPRECATED. `terraform/environments/prod/backend.tf` uses `backend "local"`.
- **ADR-011** (`docs/adr/ADR-011-per-controller-control-planes.md`): Option A, four
  per-controller planes. The name `terraform` is the ratified prefix pattern
  `terraform.<controller>.*` — it is **not** a claim that HashiCorp Terraform is installed
  (ADR-010 L47 writes "Terraform/OpenTofu CLI").
- **Decision (2026-12-23): KEEP `terraform`.** Renaming was evaluated and rejected: the short
  name is the ADR-011 segregation-by-name convention shared by all four planes; blast radius
  measured at 0 executable references (all automation addresses `jol@10.60.60.33` by IP) and
  12 prose/comment files.

## Off-host state backup

- `scripts/maintenance/church-tfstate-backup.sh` rsync-pulls from `jol@10.60.60.33` into an
  encrypted restic repo on the workstation backup disk (`/mnt/backup/church-tfstate`, repo
  `be4564cd3e`). Serving-proven 2026-12-19 (`restic check` clean, RESTORE-VERIFY byte-matches);
  timer `church-tfstate-backup.timer`, retention `--keep-within 100d`.
- Custody: the restic repo passphrase sits in the same sealed on-site-safe envelope as the
  LUKS passphrase (`docs/compliance/sops-age-key-custody-plan.md` §3b).
- ⚠ **Site-loss RPO/RTO still OPEN** — off-host only (same site), no off-site copy yet.

## Deviations and owed (§0.4)

| Item | Status |
|------|--------|
| `/etc/hosts` short-name only (`127.0.1.1 terraform`, no FQDN) | DEVIATION from hv02/hv03 convention; cosmetic — host serves no TLS and is reached by IP; left as-is (2026-12-23) |
| OS release string | VERIFIED 2026-12-23 — `/etc/os-release` read-back over SSH `jol@10.60.60.33`: `PRETTY_NAME="Ubuntu 24.04.5 LTS"`, `VERSION_ID="24.04"` |
| `hostname -f` output | VERIFIED 2026-12-23 — prints `terraform` (short name) as predicted, because `/etc/hosts` maps `127.0.1.1` to the bare name; the FQDN `terraform.jol.lan` is reached via DNS, not local hosts-file resolution; harmless |
| `ansible` metapackage | absent — collections require `ansible-galaxy` (known, acceptable) |
| `docs/servers/` ground-truth entry | WAS MISSING — this file closes that §0.3 gap (2026-12-23) |

## Change History

| Date | Change | Evidence |
|------|--------|----------|
| 2026-12-15 | Onboarded to VLAN 60 via N2048 Gi1/0/9 (issue #253); server name `terraform`, key-only SSH | `docs/network/dell-n2048-port-table.md` Gi1/0/9 Notes |
| 2026-12-16 | Gi1/0/9 promoted spare to Active; toolchain baseline verified (OpenTofu v1.13.11) | port table L14; `command -v` census |
| 2026-12-17 | ADR-010 and ADR-011 accepted; prox01 VMIDs 205/207 destroyed; `tf_runner` and `tf_state_db` groups removed | `docs/adr/ADR-010…`, `ADR-011…`, issue #253 |
| 2026-12-18 | Full-disk LUKS reinstall; 3 keyslots reduced to single Slot 0; header escrow CLOSED (§3b) | `docs/compliance/sops-age-key-custody-plan.md` §3b L59/L179; ADR-010 L120 |
| 2026-12-19 | NIC erratum `enp4s0` to `enp3s0`; Wi-Fi physical removal recorded (PR #256, commit 87d8866); off-host restic backup serving-proven | port table L195; custody plan §3b L60 |
| 2026-12-23 | Hostname `terraform` plus DNS resolution verified by console read-back; KEEP-`terraform` decision recorded; this ground-truth doc created (closes missing-doc §0.3 gap) | console read-back (this session); this file |
| 2026-12-23 | Erratum: closed the two §0.4 UNVERIFIED facts — OS release confirmed Ubuntu 24.04.5 LTS; `hostname -f` confirmed to print the short name `terraform` (hosts-file consequence; FQDN via DNS) | SSH read-back `jol@10.60.60.33` (this session) |
| 2026-12-23 | Added chassis `Asset ID` row (`B6N0AS06949922A`, DMI system-serial-number) and corrected model X509 → K53SJ (DMI product_name/board_name, operator-confirmed); switch description `TERRAFORM-X509-mgmt-VLAN60` left verbatim as the literal N2048 Gi1/0/9 port string; port table + ADR-010/ADR-011 model mentions flagged as coupled follow-ups | operator console `sudo dmidecode -s system-serial-number`; DMI read-back over SSH; issue #294 |
| 2026-12-24 | N2048 Gi1/0/9 switch description renamed `TERRAFORM-X509-mgmt-VLAN60` → `TERRAFORM-K53SJ-mgmt-VLAN60` at the console (description-only; MAC + access VLAN 60 binding, link Up, access mode unchanged per post-save read-back); Network-section description updated to the live value | operator console/SSH read-back post-save; evidence `.staging/n2048-rename-readback-20261224.txt`; issue #298 |
