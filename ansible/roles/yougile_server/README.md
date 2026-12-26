# yougile_server — boxed YouGile on pve-prod-hv02 VMID 316

Reproduces the YouGile **boxed (self-hosted) server** exactly as applied on
2026-12-26 and recorded in `changes/CHG-hv02-yougile-install.md` (#329) and
`changes/CHG-hv02-yougile-hierarchy.md` (#330). Before this role the host was a
**pet**: the archive unpack, systemd unit, internal CA, nginx site, ufw policy and
`conf.json` edit existed only on the guest, which is what ADR-0013 §1–§2 forbids.

## What it converges

| # | Task file | Effect |
|---|-----------|--------|
| 1 | `00_packages.yml` | nginx, ca-certificates, curl, unzip, ufw |
| 2 | `10_user_dirs.yml` | `yougile` system account (nologin), `/opt/yougile`, `/var/lib/yougile`, `/var/log/yougile` |
| 3 | `20_install.yml` | SHA256-pinned archive fetch + unpack + ownership |
| 4 | `30_systemd.yml` | `yougile.service` (unit from `templates/yougile.service.j2`) |
| 5 | `40_pki.yml` | `JOL Internal CA` + leaf with DNS+IP SAN, **created only if absent** |
| 6 | `50_nginx.yml` | ws-aware 443 site, :80 → 301, default site removed |
| 7 | `60_firewall.yml` | allow 22/80/443, **deny 8001** (the app has no bind-address option) |
| 8 | `70_config.yml` | `conf.json` `mainPageUrl`, timestamped backup, restart |
| 9 | `80_hygiene.yml` | `license.key` / `machine.key` / `webplatform.key` to `0640` |

## Inputs (host_vars, no secrets here)

`yougile_server_fqdn`, `yougile_server_ip`, `yougile_server_main_page_url`, `yougile_server_archive_sha256`,
`yougile_server_ca_subject`, `yougile_server_firewall_allow` / `_deny`. Defaults match the live
host so an unconfigured run reproduces it.

## Outputs / verification

- `systemctl is-active yougile` and `nginx` → `active`
- `curl -s -o /dev/null -w '%{http_code}' https://<fqdn>/team/` → `200`
- `openssl s_client -CAfile /etc/ssl/yougile-ca/ca.crt -connect <fqdn>:443` → `Verify return code: 0`
- from another host: `nc -z <ip> 8001` fails, `nc -z <ip> 443` succeeds
- websocket: `GET /ws/info` → `{"websocket":true,…}`; upgrade on `/ws/websocket` → `101`

## Deliberate limits (read before applying)

1. **The licence is not reproducible by Ansible.** `license.key` + `machine.key`
   are host-bound and were obtained interactively (plan `platform`, 2 seats,
   valid to 2031-12-25). A rebuilt guest requires the owner to re-activate.
   `80_hygiene.yml` only fixes modes on files that already exist, and deliberately keeps the **service account as owner** (mode 0640): the live host proves the server writes `license.key`, `machine.key`, `webplatform.key` and `.tmp-manage-key` itself, so root ownership would break a future renewal.
2. **The first admin account is not created here** — it is a web-UI signup and
   the agent must not set passwords.
3. **The internal CA private key lives only on this guest** (`/etc/ssl/yougile-ca/ca.key`,
   `0600`). The role never regenerates it when present, so escrow it out-of-band;
   losing it means re-issuing every leaf and re-trusting every client.
4. **Board content is not this role's job.** The company/projects/boards/columns/
   stickers live in `scripts/yougile/bootstrap-hierarchy.py`, which is idempotent
   via the API's `idempotencyKey`.
5. `40_pki.yml` uses `ansible.builtin.command` + `creates:` for openssl because no
   `community.crypto` requirement is pinned in this repo; `60_firewall.yml` uses
   `community.general.ufw`, matching `roles/base_firewall`.

## Rollback

`systemctl disable --now yougile nginx`; remove the unit, the nginx site and
symlink; `rm -rf /opt/yougile /var/lib/yougile /var/log/yougile /etc/ssl/yougile{,-ca}`;
`userdel yougile`; `ufw delete deny 8001/tcp`. Whole-host alternative: restore
`ns/jol-hv02/vm/316/2026-12-26T02:50:03Z` (pre-install snapshot).
