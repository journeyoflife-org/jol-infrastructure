# CHG-hv02-yougile-install — YouGile 41.4.8 boxed server installed on VM 316 (yougile.jol.lan)

**Status: APPLIED 2026-12-26 — execution record, not a draft plan.**
**Date:** 2026-12-26  **Change class:** provisioning / application install  **Risk:** LOW-MEDIUM (one lab guest, additive, full rollback in §9)
**Authority:** ADR-0013 (Accepted) — YouGile is a Journey of Life spoke-owned application on `pve-prod-hv02` VMID 316. Backup route per #322 (`ns/jol-hv02`), VMID block per #324, rename record #323 (still unapplied). Owner instruction 2026-12-26: hostname `yougile.jol.lan`, DNS on the router, run the TLS step, open this record.

## 0. Measured pre-state (read before writing anything)

- VM 316 `lt-vilnius-01-ca-lab-yougile01` running: Ubuntu 24.04.5 LTS, 2 vCPU, 1967 MiB, `45G` free of `48G`, `agent: enabled=1`.
- Network as created: `ipconfig0 ip=10.40.40.72/24,gw=10.40.40.1`, `net0 …,bridge=vmbr1,tag=40` (VLAN 40).
- **No application was present**: only `sshd:22` and `systemd-resolved:53` listened; no `/opt/yougile*`, no nginx, nothing on 8001. Days 1–2 of the YouGile workstream had installed the desktop **client** on the workstation, not a server.
- Root SSH is refused by the cloud image; the admin path is `ssh ca-lab-admin@10.40.40.72` (passwordless sudo). Observed source address `192.168.88.249`; ICMP filtered while tcp/22 works, so `ping` is not a reachability test for this guest.
- **Rollback point existed before any write:** `ns/jol-hv02/vm/316/2026-12-26T02:50:03Z`, with `jol-lab-hv02-nightly` (04:50, enabled) confirmed via `pvesh get /cluster/backup`. Verified by snapshot **directory name**, not mtime.

## 1. Two premises carried in the plan, disproved by measurement

| Prior claim | Measured 2026-12-26 |
|---|---|
| This estate has no outbound; the boxed installer arrives by vendor e-mail after a form | The guest resolves DNS and reaches `deb.debian.org` (200) and `en.yougile.com` (200). The archive is **public**: `https://dist.yougile.com/linux/latest/yougile.tar.gz`. The form is a sales/demo request path, not the delivery mechanism. Only **licence activation** is genuinely owner-only. |
| Vendor Linux doc's `wget …/linux/lates/yougile.tar.gz` | Typo in the PDF (`lates`); the working path is `latest`. The docs shipped inside the archive are Russian-only, and the `./yougile start\|stop` script the PDF names **does not exist** in 41.4.8 — run `./server` (or systemd) instead. |

## 2. Executor / approver

Executor: **the agent**, under direct owner instruction. This is a recorded deviation from the usual `oncall-platform` human-executor convention for host mutations, stated here rather than left implicit. Approver: platform owner, single-operator interim governance (ADR-012).

## 3. Target environment and device list

- Guest **316** on `pve-prod-hv02` (10.60.60.21): packages, one systemd unit, one nginx site, one host firewall policy, host-local PKI.
- **RB5009** (192.168.88.1): exactly one `/ip dns static` record. No firewall/NAT/VLAN/interface change, no switch change, no router reboot.
- Not touched: PVE guest config (`qm` never invoked), PBS (`pbs01` unchanged), every other tenant guest.

## 4. Maintenance window and duration

None required; ~25 minutes; zero downtime for any guest (only 316's own application process restarted).

## 5. Applied steps (ordered; each idempotent)

- **S1** Packages: `nginx` 1.24.0, `ca-certificates`, `curl`, `unzip` (ufw already installed). Removed `/etc/nginx/sites-enabled/default` and stopped+disabled nginx so no stock welcome page was exposed before a real site existed.
- **S2** Service account `yougile` (uid 999, `/usr/sbin/nologin`); directories `/opt/yougile` 0755 root, `/var/lib/yougile` 0750 yougile, `/var/log/yougile` 0750 yougile.
- **S3** Archive fetched and verified: `305,581,759` bytes, sha256 `4dbf9f2e710fd3ab9b23c665b95578ca57fce6520dd6e5aa3fd0b05dd1ff1a7a`, 29,153 entries, 568M extracted to `/opt/yougile/yougile`. `config/version.json` → **41.4.8**; `server` is a `106,781,149`-byte bundled ELF; no extra runtime install needed.
- **S4** `chown -R yougile:yougile /opt/yougile/yougile`. **Required, not cosmetic**: the first run failed `EACCES` because the server writes `webplatform.key`, `.tmp-manage-key` and its entire `database/` **inside its own tree**. See §10.
- **S5** `/etc/systemd/system/yougile.service`: User/Group `yougile`, `WorkingDirectory=/opt/yougile/yougile`, `ExecStart=/opt/yougile/yougile/server`, `Environment=HOME=/var/lib/yougile`, `Restart=on-failure`/`RestartSec=5`, `LimitNOFILE=65536`, `NoNewPrivileges=yes`, `ProtectSystem=full`, `ProtectHome=read-only`, `PrivateTmp=yes`, stdout+stderr appended to `/var/log/yougile/server.log`. Enabled and started.
- **S6** Exposure control: `conf.json` offers **no bind-address option** and the app binds `*:8001`, so loopback-only is enforced at the firewall instead: `ufw allow 22,80,443/tcp`, `ufw deny 8001/tcp` (v4+v6), ufw enabled. SSH is allowed from any source because admin traffic reaches the guest via `192.168.88.0/24`.
- **S7** DNS on the router: `/ip dns static add name=yougile.jol.lan address=10.40.40.72 ttl=1d comment="YouGile boxed server - pve-prod-hv02 VMID 316"`.
- **S8** PKI on 316: `JOL Internal CA` — RSA-3072, SHA-256, 3650 d (2026-12-26 → 2036-12-23), sha256 fingerprint `9C:35:B4:1A:13:20:84:F9:4F:E7:25:8B:C2:B2:11:B1:8D:61:12:F1:20:03:41:D6:70:65:56:93:FE:38:60:50`; key mode 0600 root inside a 0700 `/etc/ssl/yougile-ca`. Leaf — CN `yougile.jol.lan`, SAN `DNS:yougile.jol.lan, IP:10.40.40.72`, RSA-2048, SHA-256, 825 d (→ 2029-03-30), signed with `-copy_extensions copy`; `/etc/ssl/yougile/{tls.key 0640, tls.crt, fullchain.crt}`.
- **S9** nginx site `/etc/nginx/sites-available/yougile` (symlinked into `sites-enabled`): :80 → `301 https`; :443 `ssl http2`, TLS 1.2+1.3, HSTS `max-age=31536000`, `X-Content-Type-Options nosniff`, `client_max_body_size 512m`, `proxy_pass http://127.0.0.1:8001` with `Upgrade`/`Connection`/`Host`/`X-Real-IP`/`X-Forwarded-For`/`X-Forwarded-Proto https`, 3600 s read/send timeouts, `proxy_buffering off`. `nginx -t` clean; nginx enabled and started.
- **S10** `conf.json` `mainPageUrl` → `https://yougile.jol.lan`; original preserved at `/opt/yougile/yougile/conf.json.bak-20261226T142931Z`; app restarted.

## 6. Verification — measured, not asserted

| Check | Result |
|---|---|
| Listeners | nginx `0.0.0.0:80`, `0.0.0.0:443` (+v6); app `*:8001` |
| HTTP chain | `http://yougile.jol.lan/` → **301**; `https://yougile.jol.lan/` → **302**; `/team/` → **200**, 1700 B, `<title>YouGile</title>` |
| Chain trust, on-host | `openssl s_client -CAfile ca.crt` → `Verify return code: 0 (ok)`, issuer `CN=JOL Internal CA` |
| Chain trust, independent host | from the workstation with **only** the exported `ca.crt` and no `-k`: `/team/` → **200**; headers returned `Strict-Transport-Security: max-age=31536000` and `X-Content-Type-Options: nosniff` |
| Realtime through the proxy | `/ws/info` → `{"websocket":true,"origins":["*:*"],"cookie_needed":false,…}` (client is SockJS 1.5.0); upgrade on `/ws/websocket` → **HTTP/1.1 101 Switching Protocols** with a valid `Sec-WebSocket-Accept` |
| Config effect | post-S10 startup log no longer prints `Please, specify correct mainPageUrl` |
| Durability | `systemctl restart yougile` → `active`, 54 `database/*` files intact; `systemd-analyze verify` clean; unit enabled so a guest reboot brings it up |
| Isolation | from hv02: `8001 blocked (good)`, `443 reachable`; guests 304–306 unaffected; clocks on workstation/hv02/pbs01/316 all cross-checked at **+0 s** |

## 7. Stop conditions (none triggered)

`<10G` free on `/` → abort (45G free) · port 8001 occupied by another process → abort (it was free) · no restorable snapshot for 316 → abort before writing (one existed) · DNS add fails or does not read back → abort (it read back) · `nginx -t` fails → do not enable (passed).

## 8. Outstanding — owner-only, these block production use

1. **Licence activation** — the server logs `[WARN] No license found!` and serves in demo mode. Activation happens in the admin console.
2. **First admin account** — vendor flow is "open the page, create an account". The agent does not create or hold passwords.
3. **SMTP** — `conf.json` still holds `smtp.example.com` / `"pass": "PASSWORD"` placeholders; the server logs *"No SMTP settings have been specified. Sending emails is unavailable"*, so invitations and password reset cannot work. Supply host/user **by reference**; the password never belongs in this repo.
4. **Client trust distribution** — every client needs the `JOL Internal CA` certificate or it will warn. Exported copy for distribution: `~/.local/share/jol-ca/jol-internal-ca.crt` on the workstation (public cert only).
5. **CA custody** — the CA **private key exists only on 316** (`/etc/ssl/yougile-ca/ca.key`). Its loss forces re-issue of every leaf; escrow it, and migrate to Vault PKI when that service is built.
6. **`/admin` exposure** — `standaloneAdminConsole: true` means `https://yougile.jol.lan/admin` answers **200** to anyone who can reach 443. Deliberately left as-is: restricting it risks locking out the activation in (1). Decide after bootstrap — disable it, or add an nginx location allowlist.
7. **Rename and hostname** — #323 (`ca-lab` → `jol-lab`) and the in-guest hostname remain unapplied.

## 9. Recovery path

- **Whole guest:** restore `ns/jol-hv02/vm/316/2026-12-26T02:50:03Z` (pre-change).
- **Surgical, in order:** `systemctl disable --now yougile nginx` · `rm -f /etc/systemd/system/yougile.service /etc/nginx/sites-enabled/yougile /etc/nginx/sites-available/yougile` · `rm -rf /opt/yougile /var/lib/yougile /var/log/yougile /etc/ssl/yougile /etc/ssl/yougile-ca` · `userdel yougile` · `ufw delete deny 8001/tcp` (or `ufw disable`) · on RB5009: `/ip dns static remove [find name="yougile.jol.lan"]`.
- Source archive retained at `/var/tmp/ygdl/yougile.tar.gz` (305 MB) for reinstall/update; delete if space matters.

## 10. Backup consequence worth remembering

YouGile's datastore is `/opt/yougile/yougile/database/` **plus** `webplatform.key` and `.tmp-manage-key` — inside the application tree, not on a separate volume. Whole-disk vzdump covers it, but the owed restore drill must validate that specific path, and the two key files are secret material: they must never be committed or copied into this repository.

## 11. Related records

ADR-0013 · #322 (316 → `ns/jol-hv02`) · #323 (rename, unapplied) · #324 (VMID block 300–319) · `docs/servers/guest-register.md` · `docs/servers/pve-prod-hv02.md`.
