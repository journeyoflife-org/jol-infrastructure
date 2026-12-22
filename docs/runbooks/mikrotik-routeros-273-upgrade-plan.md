# MikroTik RB5009 RouterOS upgrade — #273 gateway-ARP fix (maintenance window)

**Status:** DRAFT plan. **Runs on:** the MikroTik RB5009 (`mikrotik` alias / Winbox). **Change record:** issue **#273**.
**Risk:** **HIGH** — this is the fleet's **only** inter-VLAN router, DNS resolver (`10.60.60.1`), PBS/WAN
gateway, and NTP/clock source. A reboot or failed flash drops **all** routing, DNS, and the N2048
`Gi1/0/48` backbone for every tenant (JOL, ViaVitae, Custos, JolArca). **The RB5009 has no serial
console** — recovery is Winbox (independent of SSH) or a full **Netinstall**.
**Executor:** the authorised human, in a coordinated window. The agent may pre-check and verify by
read-back only, never drive the reboot/flash.

---

## 0. Why upgrade (the #273 finding being tested)
Measured conclusion: on `bridge1` (`vlan-filtering=yes`, hw-offloaded), the router **does not generate an
ARP reply to a guest-initiated inbound who-has for the `vlan40`/`vlan41` SVI address**, even though the
request reaches the SVI at L3, `arp=enabled`, `vlan60` (identical construct) replies, and the router
resolves those guests outbound. Switch/ingress/`arp-timeout`/`hw` offload all exonerated. Hypothesis:
a **RouterOS 7.19.6 control-plane bug** → test whether the latest **long-term** release fixes inbound
SVI ARP-reply. **The `gw-arp`/`jol-gw-fix` pin stays enabled until this proves out.**

## 1. Pre-flight (read-only; abort on any mismatch)
**RUNS ON: workstation → `ssh mikrotik`** (or console):
```routeros
/system resource print                 # record version=7.19.6, uptime, free-memory, disk total/free
/system package print                  # installed packages + any partial/old pkgs
/system package update print           # current channel (likely "current") + available version
/ip service print                      # confirm ssh/winbox enabled (you must NOT lose Winbox access)
/user print                            # your user is in group with policy/write (else commands no-op)
```
**Gates:** version reads `7.19.6`; disk has room for the new package; your session's user can write;
**keep an out-of-band path that survives the reboot.** ⚠ IP-level access to `10.60.60.1` depends on the
same `ether2` trunk that goes down during the flash, so it is NOT a safe fallback. Use **MAC-level Winbox**
(connect by the router's MAC `D0:EA:11:4B:67:A0` — works with no IP/routing) from a host on the local
L2, and/or a **direct laptop→router cable on an unused port using defconf `192.168.88.1`**. Hold that
session open for the entire window; the RB5009 has no serial port.

## 2. Backups — copy OFF the router (single-copy is the lesson from the lost PBS key)
**RUNS ON: workstation → `ssh mikrotik`** then pull to the workstation:
```routeros
/export file=mikrotik-pre-upgrade-273
/system backup save name=mikrotik-pre-upgrade-273
```
**RUNS ON: workstation** (fetch both so they survive a bad flash):
```bash
mkdir -p .staging/mikrotik-backup && scp mikrotik:mikrotik-pre-upgrade-273.* .staging/mikrotik-backup/
ls -la .staging/mikrotik-backup/        # both .rsc and .backup present, non-zero size
```
Also record `/ip arp print`, `/interface bridge vlan print`, `/ip firewall filter print` to a file as a
known-good config snapshot. (Earlier `pre-273-arptimeout-20261223` backups exist but predate the 5m
change — take fresh ones now.)

## 3. Announce / freeze (blast radius)
- Notify all four controllers: expect **1–3 min** of no inter-VLAN routing, no DNS (`10.60.60.1`), no
  WAN egress, no PBS push while the router reboots.
- **Pause any scheduled vzdump/backup job** that could fire mid-window; confirm no restore/ceremony is
  running. hv02 and prox01 management (VLAN 60 via this router) will blip — console/serial to the
  hosts stays up (local NICs), only routed mgmt drops.
- Have physical/serial access to **hv02** (`ipmitool`/console) as a fallback if you need to inspect a
  host while the router is down.

## 4. Upgrade procedure (long-term channel; operator-attended, in window)
**RUNS ON: console / Winbox** (do NOT run the reboot step blind over a single ssh session):
```routeros
/system package update set channel=long-term
/system package update check-for-updates
/system package update print          # target = latest 7.x LONG-TERM available
/system package update download       # fetch .npkg; verify it stages without error
# FINAL REBOOT — start the clock; expect 1-3 min outage:
/system reboot
```
**Do not** edit `/ip service`, `/user`, or firewall during the window (no serial to recover a lockout).
**Do not** skip-load-default: after reboot the config must survive intact (this is an in-place upgrade,
not a Netinstall).

## 5. Post-upgrade verification
**5a. Router health — RUNS ON: workstation → `ssh mikrotik`:**
```routeros
/system resource print                 # version = new 7.x long-term
/ip address print                      # 10.40.40.1, 10.41.41.1, 10.60.60.1 intact
/interface bridge print where name=bridge1    # vlan-filtering/ingress-filtering unchanged
/ip firewall filter print | find jolarca41     # the deliberate VLAN-41 WAN-deny rule STILL present
/ip dns print                          # allow-remote-requests still yes (fleet resolver)
```
Diff `/export` against the §2 pre-upgrade export — any unexpected change = investigate before proceeding.

**5b. §D post-verify (the actual acceptance) — the decisive test:**
- Operator keeps `/tool sniffer quick interface=vlan40 filter-ethernet-type=arp` open on the console.
- **RUNS ON: workstation → `ssh hv02`** (agent fires the forced re-ARP; same method as before —
  `ip neigh del`, NOT flush):
  ```bash
  V=301; GW=10.40.40.1
  qm guest exec $V -- systemctl stop gw-arp
  qm guest exec $V -- ip neigh del $GW dev eth0
  qm guest exec $V -- ping -c20 -i0.5 -W1 -4 $GW
  qm guest exec $V -- ip neigh show $GW          # NOW expect REACHABLE (not FAILED)
  qm guest exec $V -- systemctl start gw-arp     # keep the pin up regardless of result
  ```
- **Acceptance:** guest `who-has` now gets an **`is-at` reply on the vlan40 pane** AND the guest
  neighbour goes **REACHABLE** without a manual pin → **#273 cured**. Also confirm a VLAN-41 guest
  (312) resolves 10.41.41.1 (egress still blocked by the WAN-deny — that is correct).

## 6. On success — retire the workaround (controlled)
Follow `docs/runbooks/hv02-template-9003-rebuild-clone-test.md` §7: remove `gw-arp`/`jol-gw-fix` from
the template build, then `systemctl disable --now` + delete on the 14 guests **one at a time**, each
re-verified (dynamic neighbour REACHABLE after `ip neigh del` + reboot). Update **#273** to CLOSED with
the fixed version; note `arp-timeout` kept at 5m.

## 7. Rollback
**7a. Graceful (upgrade booted but breaks something):** RouterOS keeps the prior package for a
downgrade:
```routeros
/system package downgrade            # revert to previous 7.19.6; then /system reboot
```
**7b. Netinstall (router unbootable / config lost):** last resort, no serial — this is why §2 backups are
off-box:
- Download the matching **long-term `.npkg`** + RouterOS **Netinstall** tool on a laptop on `VLAN 60`/
  defconf; hold the reset button on boot (EtherBoot) → Netinstall over `ether1`, install clean, then
  **do NOT load the default config** — restore `/system backup` (or the `/export` if backup fails) to
  recover the exact pre-upgrade config.
- **Do not** proceed to Netinstall unless 7a is unavailable or the box won't boot; it is reflash-grade.

**Rollback triggers (any → downgrade immediately):** router doesn't come back within ~5 min; config
`/export` diff shows unexpected loss; **VLAN-41 `jolarca41-no-WAN-G10` deny is missing** (security
regression — revert at once); mgmt plane unreachable and guests can't reach the gateway even with pins.

## 8. Non-goals / cautions
- Single change = the RouterOS version. **Do not** simultaneously change firewall, VLANs, `hw`, or
  addressing — keep it attributable.
- If the upgrade does NOT fix inbound ARP, **leave `gw-arp` in place**, revert the channel if desired,
  and file the two-pane repro with MikroTik support (#273). Do not chase further knobs on a live gateway.
