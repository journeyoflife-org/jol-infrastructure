# hv02 off-host PBS onboarding — prepared command set (STEP 2A)

**Target**: `pve-prod-hv02` → `pbs01` (Proxmox Backup Server 4.2.14, `10.10.10.30`),
datastore `pbs-store`, namespace `jol-hv02`, principal `hv02-backup@pbs!hv02-token`.

**Status**: PREPARED, NOT EXECUTED. No production write has been made to pbs01 or hv02 in
this task. Authorised-for-execution as **CR-20261201-04 (issue #178)**. Phase 0 is diagnostics plus an
already-working admin path; Phase 1 is the operator read-back that flips gate G-A2; Phases 2+ require
human execution under AGENTS.md §0.3. **HOLD: nothing may be enabled or scheduled until the PBS read-back
AND the custody gate (Phase 5) both pass.**

**Compliance**: SOC 2 CC6.5 / CC7.1 / CC8.1, CC9.1 (backup availability); ISO 27001
A.8.13 (network segregation), A.8.14 (redundancy of processing facilities), A.8.16 / A.5.33
(backup with protection of backup copies); GDPR Art. 5(1)(f), Art. 32(1)(c).

## Roles

| Role | Holder | Basis |
|------|--------|-------|
| Platform owner | JOL platform owner (operator, `journeyoflife-org/devops`) | CODEOWNERS `*` |
| Project owner | none — host-level recovery control, no application tenant yet | AGENTS.md §1 rule 1 |
| Authorized executor | human operator with `root@pam` on pbs01 and root on hv02 | repo policy: production writes are human-executed |
| Independent reviewer | `@IterVitae` (four-eyes on `/docs/compliance/`) + `@journeyoflife-org/security` | `.github/CODEOWNERS` |

## Facts already proven (read-only, this session)

| Item | Observed | Evidence |
|------|----------|----------|
| hv02 → pbs01 `8007/tcp` | OPEN | `/tmp` probe 2026-12-01T11:45:32Z |
| hv02 → pbs01 `22/tcp` | FAIL (by design — pbs01 accepts SSH only from `10.10.10.0/24` and `192.168.88.249/32`) | same |
| TLS identity seen by hv02 | `CN=pbs01.jol.lan`, `notAfter=2025+` (3025-11-04), `sha256 4B:93:A9:7E:0B:9A:89:EE:1A:9F:64:2C:40:E1:8F:3A:4A:91:92:D4:29:ED:F5:A6:1B:1D:B3:26:E6:4C:54:92` — **byte-identical to the documented pin** | `docs/servers/pbs01.md` §Certificates |
| TLS trust model | `Verify return code: 18 (self-signed)` → fingerprint pinning is the only valid trust mechanism | probe 11:51:51Z |
| `pbs01.jol.lan` from hv02 | **does not resolve** → register by IP, never by name | probe 11:51:51Z |
| PBS client on hv02 | `/usr/bin/proxmox-backup-client`, `client version: 4.2.14` — matches appliance | probe 11:45:32Z |
| PBS storage on hv02 | **absent** (`storage.cfg` = 8 lines, `local` + `local-lvm` only); `/etc/pve/priv/storage` missing; 0 `.pw` files | probe 11:51:51Z |
| Cluster backup jobs on hv02 | `[]` | probe 11:51:51Z |
| Node name for `--nodes` | `pve-prod-hv02` | `/etc/pve/nodes`, `pvesh get /nodes` |
| Backup subject available | **none** — 0 VMs, 0 CTs, 0 templates (`/dev/kvm` **is** present since the 12:17:39Z reboot and IPv4 WAN egress works; the subject is simply not built yet — issue #175) | §23 RB-1/RB-3, re-read 2026-12-01T14:43:58Z |
| **Admin path that works with zero change** | hv02 loopback tunnel → pbs01 `:8007`: GUI `200`, API `401`, certificate through the tunnel **equals the pin**; teardown verified | probe 2026-12-01T14:58:29Z, evidence §24 PA-2 |
| **Shadow route: effect vs. cause** | the dead `via 10.20.20.1` shadow wins `ip route get`, but `oif enp4s0` + `ping -I enp4s0 10.10.10.30` → **0 % loss** prove the router path is alive; cause is `10.20.20.10/24` on a **VLAN 10 access port** (a REJECTED option), not a firewall/router fault | probes 14:50:12Z / 14:58:29Z, evidence §24 PA-1 |
| **PBS outside the site?** | **No** — pbs01 is in-premises (VLAN 10); planned `pbs-jol01` is itself listed Site = On-site and `10.90.90.10:8007` measured **FAIL** | evidence §24 PA-8 |
| **Custody channel (ADR-003 Vaultwarden)** | **absent** — no `jol-vaultwarden` container, no listener on `127.0.0.1:8090`/`:8443`, no `/home/jol/secrets` | probe 14:55Z, evidence §24 PA-4 |

---

## Phase 0 — reach the PBS admin plane (workstation diagnostics, no production change)

⚠ **Rewritten 2026-12-01T15:01Z after measurement (evidence §24 PA-1/PA-2/PA-3).** This phase previously
said the admin plane was *blocked* and that deleting the shadow route was the unlock. Both were wrong in
part: the route shadow is real but **irrelevant to PBS administration**, which already works through an
existing approved path, and the route is a **symptom** of a rejected addressing decision, not the cause.

```bash
# 0.1 verify the EFFECT of the reported shadow route BEFORE changing any route (read-only)
ip route show | grep 10.10.10.0
#   10.10.10.0/24 via 10.20.20.1 dev enp9s0 proto static metric 101      <- the shadow
ip route get 10.10.10.30
#   10.10.10.30 via 10.20.20.1 dev enp9s0 src 10.20.20.10                <- shadow wins, and …
ip neigh show 10.20.20.1                                                 <- …that next hop is FAILED
ip route get 10.10.10.30 oif enp4s0
#   10.10.10.30 via 192.168.88.1 dev enp4s0 src 192.168.88.249           <- path underneath exists
ping -c2 -W2 -I enp4s0 10.10.10.30
#   2 received, 0% packet loss, rtt avg 0.564 ms   (measured 2026-12-01T14:58Z)
```

**Conclusion of 0.1**: exactly one thing is broken — this box's static route. The router-mediated path that
ADR-008's `/32` accept relies on is **alive**, so ADR-008 remains valid; what is dead is the local routing
decision. Deleting the route would restore *workstation → pbs01:22* and nothing else.

Root cause, one layer down (measured): `enp9s0` sits on the **VLAN 10 access port** N2048 `Gi1/0/47`
(`docs/network/dell-n2048-port-table.md`) while it carries `10.20.20.10/24` from profile
`vlan20-workstation` — the option the same table records as **REJECTED** ("Keep VLAN 10") — and no
`vlan10-mgmt` profile exists (`nmcli connection show | grep -c vlan10-mgmt` → 0). Someone re-applied a
rejected change; the L3 is wrong for the L2, and the static route was added to paper over it.

### 0.2 PBS administration — the path that works TODAY, with zero change

`docs/servers/pbs01.md` §Admin SSH Path already sanctions a loopback tunnel to the PBS API port. Its
tunnel host is hv01, unreachable since ~2026-11-10; **hv02 works** (pbs01 accepts `8007/tcp` from
`10.60.60.0/24`), so no firewall rule, route or key change is needed to open the GUI and its
*Administration ▸ Shell* — which is a "trusted console" for §0.3 purposes.

```bash
# 8443 belongs to the Vaultwarden TLS front door — always pre-check, and use 8444 for PBS
ss -tln | grep -E ':(8443|8444) ' || echo FREE
timeout 900 ssh -o BatchMode=yes -o StrictHostKeyChecking=yes -f -N \
  -L 127.0.0.1:8444:10.10.10.30:8007 root@10.60.60.21
curl -sk -o /dev/null -w 'gui=%{http_code}\n'      https://127.0.0.1:8444/              # expect 200
curl -sk -o /dev/null -w 'api=%{http_code}\n'      https://127.0.0.1:8444/api2/json/version   # expect 401
echo | openssl s_client -connect 127.0.0.1:8444 2>/dev/null | openssl x509 -noout -fingerprint -sha256
#   MUST equal the documented pin (proves the tunnel terminates on pbs01, not on the ssh hop)
ss -tln | grep ':8444 '   # teardown: with `ssh -f` $! is the PRE-FORK parent, so kill by pid from here
```

⚠ Through this tunnel every login attempt reaches pbs01 **from `10.60.60.21`**, which is *not* in
fail2ban's `ignoreip` (`127.0.0.0/8`, `10.10.10.0/24`); 3 failed SSH auth attempts = 24 h ban, and a
banned hv02 would take the admin path **and the future backup path** down with it. Cap login attempts; do
not brute-force the web login. Whether `8007` auth failures feed the `sshd` jail: ⚠ UNVERIFIED.

### 0.3 durable admin SSH (separate approved change — do NOT bundle it into a backup step)

```bash
# interim, transient (survives until the profile is re-activated):
sudo ip route del 10.10.10.0/24 via 10.20.20.1 dev enp9s0
ip route get 10.10.10.30          # expect: via 192.168.88.1 dev enp4s0
# durable, preferred (matches the port table and the REJECTED-change decision): re-home enp9s0 as the
# VLAN 10 management NIC 10.10.10.51/24, never-default, no gateway, no auto-DNS, delete vlan20-workstation.
# Withdraw-only alternative (keeps the rejected L3, so it is NOT recommended):
#   sudo nmcli connection modify vlan20-workstation ipv4.routes "" && sudo nmcli connection up vlan20-workstation
```

> **Executed 2026-12-13 (operator workstation):** the durable option above is now applied in full, after the
> rejected profile autoconnected again and black-holed 10.10.10.0/24 (Firefox "Unable to connect" to the PBS
> Web UI; probe source 10.20.20.10; next hop 10.20.20.1 ARP FAILED). Sequence: `nmcli connection down
> vlan20-workstation && nmcli connection up vlan10-mgmt` (the `vlan10-mgmt` profile now exists: 10.10.10.51/24,
> no gateway, never-default), autoconnect flags swapped (`vlan10-mgmt` yes / `vlan20-workstation` no), then
> `nmcli connection delete vlan20-workstation` per this section. Rollback material: pre-delete profile dump at
> `.staging/vlan20-workstation-profile-dump-20261213.txt` (124 lines). Read-backs after the fix:
> `ip route get 10.10.10.30` → `dev enp9s0 src 10.10.10.51` (on-link), ICMP 0 % loss,
> `https://10.10.10.30:8007/` GUI 200 / API 401, `ssh -o BatchMode=yes pbs01 'hostname'` → `pbs01`. The interim
> `ip route del` step is moot: no profile remains that can re-install the shadow route.
>
> **Superseded 2026-12-13:** the identity gap below is closed in substance — the current workstation key
> authenticates (`ssh -o BatchMode=yes pbs01 'hostname'` → `pbs01`). **Both follow-ups are now executed:** the
> ADR-008 fingerprint amendment landed 2026-12-14 (issue #242, commit `52e15fd`) and the Condition 1 DHCP
> reservation was created 2026-12-14 (issue #244 — MikroTik lease `192.168.88.249` / `04:D9:F5:C8:BA:36` made
> static; read-back lost the `D` flag, `ssh pbs01` still returns `pbs01`). The narrative below is retained as
> the historical diagnosis, not an open item.

⚠ **Expected residual failure even after 0.3**: `Permission denied (publickey)`, and the reason is an
**identity** gap, not a routing one. The workstation's *current and only* key is
`SHA256:Km0lvT4nY5MBW3jLaKja1SThiMF9+AE7xsXLBa2g5pQ` (`jol-workstation-hv02-20261118`, held by the agent,
selected by `Host pbs01`), while **ADR-008 Condition 4 authorises `SHA256:5wSsJlMIANmTTvucmimQqYlVGsyVmq8daj7nOZkWlws`
= `ubuntu24-jol-server-auth`, retired at the 2026-11-11 reinstall**. Before any admin SSH is called
recovered: (i) amend ADR-008 to authorise the current fingerprint and retire the old one; (ii) create the
**Condition 1** DHCP reservation (still not created, so the `/32` accept can silently rot). pbs01's *host*
key is already pinned in `known_hosts` for `10.10.10.30` — TOFU is not an open item.

Install the current key from the trusted console or the GUI shell (0.2), `root@pam`, never from chat:

```bash
# FIRST LINE MUST BE THE IDENTITY GATE — prompt has to read root@pbs01, not ubuntu
hostname                              # expect: pbs01   (if it prints "ubuntu" you are on the WRONG host: stop)
mkdir -p /root/.ssh && chmod 700 /root/.ssh
echo '<the operator-typed current workstation ed25519 PUBLIC key, one line>' >> /root/.ssh/authorized_keys
chmod 600 /root/.ssh/authorized_keys
tail -1 /root/.ssh/authorized_keys | cut -c1-40   # prefix only, public material
```

Do **not** delete the stale `ubuntu24-jol-server-auth` line in the same change — retire it after
the new key authenticates, so a typo cannot lock the admin plane.

## Phase 1 — enumerate actual registration and namespace permissions (read-only, pbs01)

Run the block at the appliance shell — reached **today** via the 0.2 tunnel GUI (*Administration ▸ Shell*),
the physical console, or `ssh pbs01 'bash -s' < .staging/pbs01-2a-probe.sh` once Phase 0.3 lands. Nothing
in this phase mutates state. Required read-backs, with the reason each matters:

| Command | Decides |
|---------|---------|
| `proxmox-backup-manager datastore list` | `pbs-store` exists, is active, and is not shadowed by a second datastore — **proven verb on pbs01** (`docs/servers/pbs01.md` §Change History 2026-10-22); the `command not found` in `hv01-storage-inspection-20261021.txt` §416 was run on the **PVE node**, not on PBS |
| `ls -ld /backup-pool/pbs-store/ns/*` | whether `jol-hv02` already exists (PBS 4.2 has **no namespace CLI verb and no auto-creation**) |
| `proxmox-backup-manager user list` | `hv02-backup@pbs` absent (expected — only `pve-backup@pbs`, `jol-llm-backup@pbs`, `root@pam` are on record) |
| `proxmox-backup-manager user list-tokens 'pve-backup@pbs'` | token naming convention to copy |
| `proxmox-backup-manager acl list` | **`acl list` takes no path argument and no `--auth-id` filter in 4.2** |
| `proxmox-backup-manager user permissions 'pve-backup@pbs!pve-token'` | whether an existing grant already propagates to `/datastore/pbs-store/jol-hv02` (if `DatastorePowerUser` sits on `/datastore/pbs-store` with propagate, a namespace grant is optional hygiene) |
| `zfs list`, `proxmox-backup-manager garbage-collection list`, `prune-job list`, `verification-job list`, `sync-job list`, `remote list` | capacity headroom and whether the retention/verification controls hv02 will rely on are actually scheduled. `prune-job list` **is** proven on pbs01 — it printed `pbs-store-prune store pbs-store schedule *-*-* 03:00:00` (`pbs01-admin-ssh-20261022.txt` §431) |
| `proxmox-backup-manager task list --limit 8` | appliance idle before any grant |
| `proxmox-backup-manager cert info`; `openssl x509 -in /etc/proxmox-backup/proxy.pem -noout -fingerprint -sha256` | appliance-side authoritative TLS identity — compare against what hv02 and the tunnel saw |


## Phase 2 — namespace (executor, pbs01)

```bash
install -d -m 750 -o backup -g backup /backup-pool/pbs-store/ns/jol-hv02
ls -ld /backup-pool/pbs-store/ns/jol-hv02      # expect: drwxr-x--- backup backup
```

Never create a second datastore directory inside `/backup-pool/pbs-store` — two datastores in
one tree let one prune job destroy the other's garbage-collection reference counts.

## Phase 3 — scoped principal and grants (executor, pbs01)

```bash
proxmox-backup-manager user create hv02-backup@pbs --comment 'pve-prod-hv02 vzdump backup agent'
proxmox-backup-manager user create-token hv02-backup@pbs --name hv02-token
# tokens do NOT inherit parent privileges — grant BOTH rows
proxmox-backup-manager acl update /datastore/pbs-store/jol-hv02 DatastorePowerUser --auth-id 'hv02-backup@pbs'
proxmox-backup-manager acl update /datastore/pbs-store/jol-hv02 DatastorePowerUser --auth-id 'hv02-backup@pbs!hv02-token'
# read-back, not exit code
proxmox-backup-manager user permissions 'hv02-backup@pbs!hv02-token'
```

`DatastorePowerUser` yields `Datastore.Backup` + `Datastore.Prune` on the path, which is the
same effective shape proven nightly by `jol-llm-backup@pbs!llm-token`, and it implies restore of
backup groups that this principal created. Rollback is **not** `acl delete` — PBS 4.2 has no
delete verb: remove the rows in the GUI or override with `NoAccess`.

Do not add a `note`/password to the user; the token is the only credential, and it is
one-time-displayed (see Phase 4 handling rules).

## Phase 4 — register the storage on hv02 (executor, hv02)

```bash
qm list >/dev/null                                     # identity warm-up, no output needed
mkdir -m 700 -p /etc/pve/priv/storage
pvesm add pbs pbs01 --server 10.10.10.30 --datastore pbs-store \
  --username 'hv02-backup@pbs!hv02-token' --namespace jol-hv02 \
  --content backup --fingerprint 4B:93:A9:7E:0B:9A:89:EE:1A:9F:64:2C:40:E1:8F:3A:4A:91:92:D4:29:ED:F5:A6:1B:1D:B3:26:E6:4C:54:92 \
  --disable 1
pvesm set pbs01 --encryption-key autogen
stat -c '%a %U:%G %n' /etc/pve/priv/storage/pbs01.enc   # expect: 600 root:www-data
# secret over stdin only — never argv, never a heredoc of typed text, never echo
read -rs -p 'token secret: ' S; printf '%s' "$S" | tee /etc/pve/priv/storage/pbs01.pw >/dev/null; unset S
stat -c '%s %a %n' /etc/pve/priv/storage/pbs01.pw       # expect 32 bytes — hv01 shipped 1 byte and 401'd for a day
pvesm set pbs01 --disable 0
pvesm status | grep pbs01                               # expect: pbs01 pbs active
```

Content MUST be `backup` (not `images`), and the storage stays `--disable 1` until the secret is
in place, so a half-registered storage never becomes a vzdump target.

⚠ **`--disable 0` additionally waits for Phase 5 (escrow), not just for the secret** (added 2026-12-01T15:01Z,
evidence §24 PA-10): a backup taken with an un-escrowed `pbs01.enc` is unreadable by design, so enabling the
storage before custody is signed converts a control gap into lost data.

### Phase 4b — keep the PVE root filesystem out of backup jobs (executor, hv02)

Measured hazard, not theory: `local` advertises `content iso,vztmpl,backup,import` on the **96 GiB NVMe
pve-root**, and `/etc/pve/datacenter.cfg` contains **no `vzdump` block at all** (`grep -c vzdump` → 0). A
`vzdump` run without `--storage`, or a job created from the GUI with the default target, therefore writes
to the root filesystem — the exact hv01 root-filling incident class, latent on this node since day one
(`docs/compliance/evidence/hv02-storage-baseline-20261201.txt` §22 SA-9).

```bash
pvesm set local --content iso,vztmpl,import    # --content REPLACES the list; `import` must be restated
pvesm status | sed -n '1,6p'                   # local must no longer advertise backup
grep -n content /etc/pve/storage.cfg
```

Same shape as hv01's ratified `pvesm set hdd-iso --content iso,vztmpl` (precedent, not invention). It needs
its own approval because it removes the emergency on-host dump option while `hdd-backup` is still absent
(issue #173 Phase C). Rollback: `pvesm set local --content iso,vztmpl,backup,import`. Independent of that
change, two rules bind immediately: **every** vzdump/job names `--storage pbs01` explicitly, and the first
backup of any guest is followed by a root-usage read-back (`pvesm status`, `df -B1 /`).

## Phase 5 — escrow the encryption key (operator + independent custodian)

`/etc/pve/priv/storage/pbs01.enc` is the **only** way to read hv02's backup groups; client-side
encryption is mandatory, not configured (proven on hv01: with the `.enc` moved aside, the same
restore was refused, `rc=255`, `no encryption key file found`). Escrow before the first backup.

⚠ **Status 2026-12-01T15:01Z — this gate is FAIL, and the reason is measured (evidence §24 PA-4).** The
approved store is the on-prem **Vaultwarden** per ADR-003 / `docs/architecture/secret-flow.md`
(HashiCorp Vault is explicitly *rejected* there — note that ADR-0002's `ca-vault` is a **different** vault,
so do not read the STEP 4 correction as an approved home for this key). Re-probed today: **no
`jol-vaultwarden` container, no listener on `127.0.0.1:8090` or `:8443`, `/home/jol/secrets` absent** — the
channel does not exist, it is merely un-started. `scripts/maintenance/vaultwarden-tls-frontdoor.sh` is the
documented way to give an existing container an HTTPS endpoint (`127.0.0.1:8443` → `127.0.0.1:8090`,
additive, `--status`/`--remove`, never reads vault content); it does **not** create the container.

Gate, in the order that makes it a measurement rather than a promise:

1. **Re-establish** where the vault actually lives (host + path + service **class**) and prove it answers.
2. **Name a second, independent custodian.** `docs/compliance/sops-age-key-custody-plan.md` §2 records
   that all three custodian roles are currently one person with residual risk accepted 2026-08-26 — for a
   key whose loss destroys backups outright, that acceptance must be **re-decided**, not inherited.
3. **Escrow** the file as `pbs01-hv02-encryption-key` (pilot convention `pbs01-pilot-encryption-key`).
   No key material may ever enter chat, a file, a commit or a CLI argument (AGENTS.md §0.1).
4. **Prove retrieval** by the custodian who did NOT write it: `sha256sum` of the retrieved file must equal
   the on-node hash (a hash is not secret material), then one positive restore leg and one negative
   (key-absent) leg — hv01 already proved the negative shape.
5. **Record only evidence references** — a §3b row naming location class, custodian and status.

Until steps 1–4 are signed, STEP 2A's backup hold stays in force even if Phase 4 is complete.


## Phase 6 — write and restore proof

Not achievable in this session, and the reason is measured, not assumed: hv02 has **no backup
subject** (0 VMs, 0 CTs, 0 templates, no container template cache, no egress to fetch one) and
`/dev/kvm` is absent because AMD-V is disabled in BIOS, so no guest can be created or started.

Credential-free authentication/read proof available now, after Phase 4:

```bash
pvesh get /nodes/pve-prod-hv02/storage/pbs01/status      # active, no 401 → token valid
pvesh get /nodes/pve-prod-hv02/storage/pbs01/content     # namespace reachable, empty listing OK
```

⚠ **Corrected 2026-12-01T16:39Z**: this line previously read `…/pbs01/contents`, which is **not a route** —
measured on hv02 with `pvesh usage /nodes/pve-prod-hv02/storage/local/contents` → `no such resource`, while
the singular `…/storage/local/content` resolves (`Content.pm` registers `path => '{storage}/content'`). An
incident reader following the plural form gets an error that looks like a broken datastore. Separately, and
equally easy to misread: **`pvesm status` on hv02 lists only `local` and `local-lvm` today**, because no
`pbs` stanza exists yet (probe 15, 16:31:54Z) — so `pvesm status | grep pbs01` printing nothing means
*not registered*, **not** *PBS is down*.

Write proof: the first successful `vzdump` of a real guest to `pbs01`, then
**`qmrestore <volid> <scratch-vmid>`** of that group to a scratch VMID with every `net*` removed — the
sequence already proven on hv01 (vm/100 107 GB in 137.8 s @743 MB/s, agent at 80 s, 4 min 48 s end to end;
vm/101 and vm/102 drilled likewise). ⚠ **The "agent at 80 s" figure is hv01's and is NOT transferable to
hv02** (corrected 2026-12-01T16:39Z): the ratified `release-20261017` image on hv02 ships no
`qemu-guest-agent`, so nothing will answer at 80 s or at all — hv02's equivalent is a host-side poll of
`qm status` plus an offline boot judgement (`debugfs -R "stat /var/lib/cloud/instance/boot-finished"`).
Quoting an agent timeout as this node's expectation would make a working restore look hung.

⚠ Corrected 2026-12-01: this line previously read `qm restore`, which
**does not exist on PVE 9.3.1** — the verb is `/usr/sbin/qmrestore`, and there is no
`/nodes/{n}/qemu/{vmid}/restore` route at all (restore is `create_vm` with an `archive` parameter). Using a
guessed verb in an incident is how a drill becomes an outage.

⚠ **Status updated 2026-12-01T13:47Z — both stated blockers above are now cleared.** AMD-V was enabled at
the physical console and the node rebooted at ≈12:17:39Z (`/dev/kvm` present, `svm` flag set, the "SVM
disabled (by BIOS)" message gone), and the claim that hv02 has no egress was **false** — the node has
unrestricted IPv4 WAN egress (proven 12:39:23Z; only IPv6 is absent). What still blocks Phase 6 is simply
that **no guest exists yet** (0 qemu confs; template build awaiting human execution of issue #175). The
authoritative procedure is now
[`docs/runbooks/hv02-backup-restore-drill.md`](hv02-backup-restore-drill.md) — its Phases A and B **are**
this phase's write and restore proof, so closing them closes STEP 2A.

## Phase 7 — nightly job (deferred until ≥ 1 guest exists)

```bash
pvesh create /cluster/backup --id hv02-nightly-pbs --schedule "04:00" --storage pbs01 \
  --mode snapshot --compress zstd --enabled 1 --repeat-missed 1 \
  --vmid <assigned ids> --prune-backups keep-daily=7,keep-weekly=4,keep-monthly=6
```

⚠ **Two corrections in this row (2026-12-01T13:47Z, from the STEP 2B pass).**

1. **Schedule.** This line said `02:00`; STEP 2B Phase D agreed `04:00` node-local so hv02's window does
   not stack on hv01's 02:00-local run against the same datastore and the same uplink. 04:00 is the value.
2. **Retention ownership — read this before removing `--prune-backups`.** It is tempting to strip this key
   and let "the pbs01 prune job" own retention, and `docs/runbooks/hv02-backup-restore-drill.md` said
   exactly that until it was checked. **A datastore prune job with no `ns` field applies to the root
   namespace only and does not recurse into `jol-hv02`** — proved by hv01's own groups holding 9–11
   snapshots for weeks under an active keep policy. So dropping this key without first creating an
   explicitly namespace-scoped prune job on pbs01 arms **zero** pruners: unbounded growth reported to an
   auditor as "7 daily / 4 weekly / 6 monthly". Exactly one pruner must cover `ns/jol-hv02` — this key
   (correct, because PVE injects `--ns` into every `proxmox-backup-client` call, `PBSPlugin.pm:344`) or a
   namespace-scoped pbs01 job, never both and never neither. Prove it by counting snapshots in
   `ns/jol-hv02/vm/<id>` after ≥ 8 nights, not by reading a config field.

Copy the hv01 lesson verbatim: every option line in `jobs.cfg` needs the mandatory leading TAB,
and a malformed section blocks *all* API writes to `cluster/backup`. Verify with
`pvesh get /cluster/backup` and confirm `next-run` is populated, then read `task list` in **local
EEST**, not UTC.

## Recovery target and dependencies

| Attribute | Value | Basis |
|-----------|-------|-------|
| Recovery target (off-host) | `pbs01` → datastore `pbs-store` (ZFS RAIDZ2, `backup-pool`, 3.27 TiB usable) → namespace `jol-hv02` | `docs/servers/pbs01.md` §Storage |
| RPO | 24 h (nightly 04:00 node-local, `repeat-missed 1`) | Phase 7 — schedule corrected from 02:00 on 2026-12-01 to avoid stacking on hv01's window |
| RTO | single large VM ≈ 5 min measured on hv01 at ~740 MB/s restore + guest-agent boot ≈ 80 s | hv01 drill evidence §9a/§10. ⚠ **2026-12-01T16:39Z**: the 80 s half is hv01-only — hv02's ratified image has no `qemu-guest-agent`, so this node's boot judgement is host-side (`qm status` + offline `debugfs`). hv02 RTO is **unmeasured**: no vzdump or qmrestore has ever run here (task history 16:06:10Z) |
| Retention | 7 daily / 4 weekly / 6 monthly | fleet convention |
| Encryption | client-side, key `pbs01.enc` per node, escrow required (Phase 5) | proven mandatory by negative test |
| Copy count | 2 (on-host `hdd-backup` once Phase C of CR-20261201-01 is completed + 1 on pbs01). **3-2-1 not met** | `remote list` empty on pbs01; `10.90.90.10:8007` probe **FAIL** 2026-12-01T14:55Z |
| **Site separation** | **PBS is outside hv02 but NOT outside the site.** pbs01 is an in-premises appliance on VLAN 10 (N2048 `Gi1/0/19`/`Gi1/0/20`) — a separate host and failure domain, same building. The planned second PBS `pbs-jol01` (Dell R740, VLAN 90, `10.90.90.10` on `Gi1/0/18`, "offsite NIC" `10.90.90.11` on `Gi1/0/30`, port description `FUTURE-R740-JOL-offsite`) is recorded in the port table with **Site = On-site**, its remote sync has been pending since 2026-08-01, and this pass measured `10.90.90.10:8007` → **FAIL** | evidence §24 PA-8; `docs/network/dell-n2048-port-table.md` :227/:232/:329; `docs/servers/pbs01.md` :277, :496 |
| Failure-mode at thin-pool exhaustion | host-wide I/O queueing (`queue_if_no_space`), no alerting: `node_exporter` inactive on hv02 | STEP 1 evidence §6 |

> **Naming honesty**: this file is called *offsite* PBS onboarding. Until a `pbs-jol01` remote and a sync
> job exist, what STEP 2A actually delivers is **off-host, on-site** backup, and that is the wording an
> auditor must be given (ISO 27001 A.8.13 / A.5.33, SOC 2 CC9.1).


### If hv02 becomes unavailable

1. **Restore to a rebuilt node.** pbs01 needs nothing from hv02: the backup groups live in
   `pbs-store/ns/jol-hv02`, the `hv02-backup@pbs` principal is pbs01-local, and `8007` is already
   reachable from `10.60.60.0/24`. A replacement node registers the same storage with the same
   namespace plus the **escrowed** `pbs01.enc`; without that escrowed key the data is
   unrecoverable by design, and a freshly autogenerated key will not read existing groups.
2. **Nothing can be restored "back onto" hv02 while it is down**, and no second PVE node exists
   in the fleet to absorb its guests (hv01 has been unreachable since ~2026-11-10) — hypervisor
   loss means total rebuild, not failover. Budget rebuild time separately from restore time
   (PVE install + network/bridge reconfiguration + storage re-registration + AMD-V correct this
   time).
3. **Losing hv02 also loses copy 1.** `hdd-backup` is an internal disk in the same chassis, so on
   a chassis fire/loss event pbs01 becomes the only copy; that is the residual risk this change
   reduces but does not eliminate. Until an off-site sync target exists, the honest statement to
   auditors is 2 copies, 1 site.
4. **Namespace ownership.** Because `DatastorePowerUser` was granted per namespace, a downed hv02
   cannot be used by an attacker who steals its token to prune hv01's or llm's groups — the blast
   radius is `jol-hv02` only. This is why Phase 3 grants the namespace path and not
   `/datastore/pbs-store`.

## ⚠ UNVERIFIED — manual check required

- All of Phase 1 (datastore/namespace/user/token/ACL/job read-backs). Reachability is **no longer** the
  blocker — the appliance shell is openable today through Phase 0.2 — but nothing in Phase 1 has been run.
- Whether pbs01's `/root/.ssh/authorized_keys` really still holds only the retired
  `ubuntu24-jol-server-auth` line (documented, never re-proven from this workstation).
- Whether PBS `8007` web-authentication failures feed a fail2ban jail, and the ban-time in force —
  relevant because tunnelled attempts appear to come from `10.60.60.21`, which is not in `ignoreip`.
- Whether `DatastorePowerUser` on a parent path already propagates to `/datastore/pbs-store/jol-hv02`.
- Where `pbs01.enc` for hv02 would be custodied at all: the ADR-003 Vaultwarden channel is measured
  **absent** today (Phase 5, evidence §24 PA-4), and no independent second custodian is named.
- pbs01 clock correctness feeding prune/GC timestamps (chrony was fixed 2026-10-22; not re-probed here).
- `backup-pool` capacity headroom for 14 VMs' retained generations.
- Whether `192.168.88.249` still matches the DHCP lease — **RESOLVED 2026-12-14 (issue #244)**: ADR-008
  Condition 1 reservation created (MikroTik lease `192.168.88.249` / `04:D9:F5:C8:BA:36` made static, `D` flag
  cleared, status `bound`); the `/32` admin accept source is pinned and can no longer silently rot.
- `pbs-jol01` beyond its port-table entry and the `:8007` FAIL — no appliance has been reached, so the
  off-site copy count is unverified, not merely zero.


## Change History

| Date | Action | Evidence |
|------|--------|----------|
| 2026-12-01 | STEP 2A prepared; trusted connection and TLS identity proven from hv02, registration proven absent, write/restore proof shown to be blocked by absence of any backup subject and `/dev/kvm`; admin path defect diagnosed (route shadow to ARP-FAILED `10.20.20.1` + uninstalled pubkey); no production write executed | probes 11:45:32Z / 11:51:51Z / 11:52:36Z; `docs/compliance/evidence/hv02-storage-baseline-20261201.txt` |
| 2026-12-01T13:47Z | **Reconciled against the STEP 2B pass; three stale or wrong statements corrected.** (1) Phase 6's restore verb was `qm restore`, which **does not exist on PVE 9.3.1** — corrected to `qmrestore <volid> <vmid>` (measured on-node). (2) Phase 6's rationale ("no egress", "`/dev/kvm` absent — STEP 2B cannot start until B-1 is cleared") is **superseded**: AMD-V was enabled at the console and the node rebooted ≈12:17:39Z, and hv02 was proven to have unrestricted IPv4 WAN egress at 12:39:23Z; what blocks Phase 6 is only that no guest exists yet. (3) Phase 7's `--schedule "02:00"` → **`04:00`** to match the value agreed in STEP 2B Phase D (avoid stacking on hv01's window on the same datastore/uplink), and the RPO row updated. Phase 7 also gained the **retention-ownership warning**: stripping `--prune-backups` in favour of "the pbs01 prune job" would arm **zero** pruners for `ns/jol-hv02`, because a root-scoped datastore prune job does not recurse into named namespaces — exactly one pruner must cover the namespace, proven by snapshot count. No host write in this pass | `docs/runbooks/hv02-backup-restore-drill.md` §Corrections 5–6 and §Unblocking sequence; evidence §19–§20 of `docs/compliance/evidence/hv02-storage-baseline-20261201.txt` |
| 2026-12-01T15:05:27Z | **STEP 2A PROMPT-2 pass: Phase 0 rewritten, the admin plane unblocked, and four statements falsified by measurement.** (1) *The admin path is not blocked*: an existing approved path works **today** with zero change — `timeout 900 ssh -f -N -L 127.0.0.1:8444:10.10.10.30:8007 root@10.60.60.21` → GUI `200`, API `401`, cert through the tunnel equals the pin (8444 because `8443` is the Vaultwarden front door). Phase 0.2 now documents it, with the fail2ban caution that attempts appear from `10.60.60.21`, which is not in `ignoreip`. (2) *The shadow route is a symptom*: its **effect** was verified before any change (`ip route get`, `ip neigh` FAILED, then `oif enp4s0` + `ping -I enp4s0` → **0 % loss**), proving ADR-008's router path alive and the real cause to be `10.20.20.10/24` on a **VLAN 10 access port** — the option the port table records as REJECTED — with no `vlan10-mgmt` profile existing. Route work is now a separate, optional change (Phase 0.3), not an unlock. (3) *The identity is wrong in the ADR, not on the host*: the current key is `SHA256:Km0l…` while ADR-008 Condition 4 authorises the retired `SHA256:5wSs…` (`ubuntu24-jol-server-auth`), so admin SSH needs an **ADR amendment + the Condition 1 DHCP reservation**, not a route fix. (4) *Verb corrections*: `prune-job list` and `datastore list` **are** proven on pbs01 (the *command not found* was run on a PVE node). Added: **Phase 4b** keeps the PVE root FS out of backup jobs (`pvesm set local --content iso,vztmpl,import`, measured hazard — `local` advertises `backup` and `datacenter.cfg` has no `vzdump` block); Phase 5 rewritten as a five-step custody gate (measured: no vault container, no `8090`/`8443` listener, no `/home/jol/secrets`; independent custodian + retrieval proof + references only; escrow **before** the first backup, and `--disable 0` now waits for it); a **Site separation** row answers the off-site question (off hv02 **yes**, off site **no** — pbs01 is in-premises and `pbs-jol01` is itself listed Site = On-site with `:8007` FAIL); UNVERIFIED list refreshed. Change record opened as **issue #178** (CR-20261201-04). **Zero production mutation** — no route, key, firewall, PBS, storage or job write; the tunnel was session-scoped and removed | evidence §24 of `docs/compliance/evidence/hv02-storage-baseline-20261201.txt`; probes 14:50:12Z / 14:53:30Z / 14:55Z / 14:58:29Z; https://github.com/journeyoflife-org/jol-infrastructure/issues/178 |
| 2026-12-01T16:39Z | **PROMPT 4 (STEP 2B) reconciliation: three statements in this file corrected against the node, no gate flipped, zero host writes.** (1) Phase 6's read-proof used `pvesh get …/storage/pbs01/contents` — that sub-resource **does not exist** (`pvesh usage …/storage/local/contents` → `no such resource`; the registered path is `{storage}/content`, `Content.pm`), so an operator would have reported "PBS reachable, no backups" from a request that never hit a handler. (2) Added the emptiness caveat that makes that mistake likely: `pvesm status` on hv02 currently lists **only** `local` and `local-lvm`, because no `pbs` stanza exists yet (16:31:54Z) — a `grep pbs01` that prints nothing means *not registered*, never *PBS down*. (3) The "agent responsive at 80 s" figure in the write-proof paragraph and in the RTO row is **hv01-specific and non-transferable**: hv02's ratified `release-20261017` image ships no `qemu-guest-agent`, so the boot judgement here is host-side (`qm status` + offline `debugfs`), and hv02's RTO stays **unmeasured** because no vzdump or qmrestore has ever run on the node. Also cross-referenced: STEP 2B discovered an agent-free **file-level recovery** path on this build (`…/storage/{s}/file-restore/{list,download}`) which is now gate B.0b of the drill runbook — it proves archive readability without creating a VM, but it boots a hidden mapping VM (`--driver Qemu`) and inherits the same `pbs01.enc` custody dependency | `docs/runbooks/hv02-backup-restore-drill.md` §Corrections 18–22 and §Phase B B.0b; evidence §26 P4-14–P4-19 of `docs/compliance/evidence/hv02-storage-baseline-20261201.txt`; probes 16:31:54Z / 16:35:38Z–16:38:37Z |
| 2026-12-13T22:12Z | **ADR-008 admin-plane follow-ups executed (no host mutation beyond one router lease).** Condition 4 fingerprint amendment landed (issue #242, commit `52e15fd`: authorises `SHA256:Km0l…`, retires `SHA256:5wSs…`), and **Condition 1 DHCP reservation created** (issue #244): MikroTik `/ip dhcp-server lease make-static` on `192.168.88.249` / `04:D9:F5:C8:BA:36` (server `defconf`). Read-back: lease lost its `D` flag with address/MAC/hostname unchanged, status `bound`; workstation still holds `192.168.88.249` on `enp4s0`; `ssh -o BatchMode=yes pbs01 'hostname'` → `pbs01`. The `/32` accept source is now pinned; rollback = `make-dynamic` on the same lease. Phase 0.3 identity gap and the UNVERIFIED Condition-1 row both closed | MikroTik lease print pre/post (`/tmp/mtk-pre.txt`, `/tmp/mtk-post.txt`); https://github.com/journeyoflife-org/jol-infrastructure/issues/244 |
