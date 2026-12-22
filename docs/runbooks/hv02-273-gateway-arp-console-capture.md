# #273 — gateway-ARP ingress fault: console capture & fix (hv02 VLAN-40/41)

**Status:** DRAFT. **Purpose:** localise and fix why hv02 guests cannot dynamically ARP their
gateway SVIs (`10.40.40.1` / `10.41.41.1`), so the `gw-arp`/`jol-gw-fix` static-neighbour
workaround can be retired.
**Symptom already proven (issue #273):** tcpdump on hv02 `nic1` shows the guest `who-has <gw>`
ARP **egressing tagged vlan 40/41, no reply returns**, neighbour ends `FAILED`; a manual
`ip neigh replace <gw> lladdr d0:ea:11:4b:67:a0` restores egress. So **forwarding works once the
gateway MAC is known — only address resolution fails**, and the gateway→host half is proven while
the host→gateway half is the suspect.
**Risk:** MEDIUM — touches a production L2 trunk and the fleet gateway. **All N2048 steps are
serial-console, operator-pasted** (TextWare emits nothing to pipes). **Router mutations prove by
unfiltered count-delta** (RouterOS `set/add` is silent-success and `print where` mis-reports).

---

## Topology anchors (verified this session)
- Router: **MikroTik RB5009**, WAN `ether1`, gateway `10.60.60.1`. Guests reach it via
  **bridge1**, whose **`ether2` is the trunk slave** to the Dell N2048 (`Gi1/0/48`).
- SVIs on bridge1: `vlan40`=10.40.40.1, `vlan41`=10.41.41.1 (VLANs are bridge1 sub-interfaces,
  ether2 tagged). Router bridge MAC (all SVIs): **`d0:ea:11:4b:67:a0`**.
- Switch path: hv02 `nic1` → **Gi1/0/8** → backplane → **Gi1/0/48** → `ether2`. Gi1/0/48↔ether2 is
  the fleet's single uplink trunk (STP root) — a per-VLAN ingress drop here is the prime suspect.
- Guests: VLAN-40 = 301–311; VLAN-41 = 312–314.

## Hop diagram (where ARP can die)
```
[guest] --tag40/41--> [hv02 vmbr1/nic1] --(1)--> [N2048 Gi1/0/8] --(2)--> [Gi1/0/48] --(3)--> [ether2] --(4)--> [bridge1/vlan40 SVI = ARP responder]
   egress PROVEN on nic1.      ^-- suspect: port-security / allowed-vlan / err-disable ^-- suspect: ether2 bridge-vlan admit, SVI arp=
```

---

## A. MikroTik read-only recon (before any change)
**RUNS ON: workstation → `ssh mikrotik`** (read-only; safe). The `mikrotik` alias resolved and
returned data this session, so it is the working path (RouterOS 7.19.6, hostname still `MikroTik`).
**The RB5009 has no serial port** — if these `/interface`/`/ip` edits ever lock out SSH, recovery is
Winbox (8291) only; hence the mandatory `/export` + `/system backup save` below and an open Winbox
session before any C-step mutation.
```routeros
# backup FIRST
/export file=pre-273-recon
/system backup save name=pre-273-$(/system clock get time)   # note the printed filename/time

# SVI exists + RUNNING + ARP MODE (arp=disabled here IS the classic no-reply cause)
/interface vlan print where name=vlan40 or name=vlan41
/interface print where name=vlan40 or name=vlan41
/ip address print where address~"10.40.40|10.41.41"

# bridge1 + ether2 membership + per-VLAN frame-type (admit-only-untagged would DROP guest tagged frames)
/interface bridge print where name=bridge1
/interface bridge port print where bridge=bridge1
/interface bridge vlan print where vlan-ids=40 or vlan-ids=41
/interface bridge vlan print detail where vlan-ids=40        # read frame-type per port

# ARP view + trunk liveness
/ip arp print where address~"10.40.40"
/ip arp dynamic print | grep -c .
/interface ethernet print where name=ether2                  # need R (running); counters rx>0
/ip firewall filter print where chain=forward | grep -cE 'chain=forward'   # baseline count
```
**Read the outcome:**
- `arp=` on `vlan40`/`vlan41` other than `enabled` → **F1: SVI won't answer ARP** (fix in C).
- `interface bridge vlan ... vlan-ids=40` for ether2 shows frame-type `admit-only-untagged` or
  the port absent from tagged → **F2: ingress tagged frames dropped at the bridge** (fix in C).
- Both look correct → the request never reaches `ether2` → **switch-side (go to B)**.

## B. N2048 serial-console recon (operator, interactive paste)
**RUNS ON: Dell N2048 serial console (115200 8N1), operator-pasted — one command per line, no
backslash continuations (paste-drops risk).** TextWare rejects some verbs; if a command errors,
use `?` context help rather than guessing.
```
enable
show interfaces status interface gi1/0/8
show interfaces status interface gi1/0/48
show running-config interface gi1/0/8
show running-config interface gi1/0/48
show interfaces counters err
show vlan id 40
show vlan id 41
```
> On this TextWare build the **authoritative** port/trunk reads are `show running-config interface <id>`
> and `show interfaces status interface <id>`; bare `show port-security interface` and `show mac address-table`
> (wrong shape) are **not** reliable — do not treat their error/empty output as "no port-security".
> Config edits only apply at the `(config-if-Gi1/0/8)#` prompt (typing them at privileged EXEC silently
> no-ops), and **TYPE verification/state-change lines by hand** — a corrupted paste (e.g. `no shutdown`
> → mis-tokened) reads as success but changes nothing.
**Read the outcome:**
- `err-disabled` / `error-disable` on either port → **F3: port disabled** (clear in C).
- `port-security ... maximum 1 / violation shutdown` present on Gi1/0/8 → **F4: sticky-MAC drops the
  dynamic guest MAC set** — hypervisor trunks must not carry this (fix in C).
- `switchport trunk allowed vlan` list on Gi1/0/8 **omits 40/41** → **F5: ingress VLAN not allowed**
  (bare-list form only; the `only` keyword is display-only and rejected as input).
- All correct → correlate with A's ether2 sniffer (D).

## C. Fixes (apply ONLY the matching finding; prove + revert-aware)
> One finding at a time; re-run the D verification after each. Record before/after unfiltered
> counts on the router (`ip firewall filter print`, `interface bridge vlan print`).

**F1 — SVI arp not enabled** (RUNS ON: `ssh mikrotik`):
```routeros
/interface vlan set [find name=vlan40] arp=enabled
/interface vlan set [find name=vlan41] arp=enabled
/interface vlan print where name=vlan40 or name=vlan41   # re-read: arp=enabled on both
```

**F2 — ether2 not admitted as tagged on the bridge VLAN** (RUNS ON: `ssh mikrotik`):
```routeros
/interface bridge vlan add bridge=bridge1 vlan-ids=40 tagged=ether2,bridge1 untagged=""
/interface bridge vlan add bridge=bridge1 vlan-ids=41 tagged=ether2,bridge1 untagged=""
/interface bridge vlan print where vlan-ids=40            # ether2 under CURRENT-TAGGED
```
(If a duplicate results from a silent-success add, identify by printed index and remove the extra —
do not re-issue blindly.)

**F3 — err-disabled port** (RUNS ON: N2048 console):
```
configure terminal
interface gi1/0/8
 shutdown
 no shutdown
end
show interfaces status interface gi1/0/8
```

**F4 — port-security on a hypervisor trunk** (RUNS ON: N2048 console). Confirm first via
`show running-config interface gi1/0/8` (the authoritative read, not `show port-security`). `no
port-security` is a silent no-op on this build; the whole feature tree must be negated:
```
configure terminal
interface gi1/0/8
 no switchport port-security
end
show running-config interface gi1/0/8    # require ZERO port-security lines BEFORE saving
```
Only after the read-back is clean: `copy running-config startup-config`. The "Configuration Saved!"
banner is NOT evidence; the post-read is.

**F5 — trunk allowed-vlan missing 40/41** (RUNS ON: N2048 console; bare list REPLACES the set):
```
configure terminal
interface gi1/0/8
 switchport mode trunk
 switchport trunk allowed vlan 30,40,41
end
show running-config interface gi1/0/8     # verify allowed list includes 30,40,41
```
Then `copy running-config startup-config`.

## D. The decisive localization test (router sniffer + guest ARP generator)
Run these in **two terminals simultaneously** while the pin is temporarily removed so the guest is
FORCED to resolve the gateway by ARP.
**Terminal 1 — RUNS ON: workstation → `ssh mikrotik`** (live ARP capture on the trunk port):
```routeros
/tool sniffer quick interface=ether2 filter-ethernet-type=0x0806 numbers=30
```
**Terminal 2 — RUNS ON: workstation → `ssh hv02`** (drive one guest to re-ARP):
```bash
V=301; GW=10.40.40.1
qm guest exec $V -- systemctl stop gw-arp 2>/dev/null      # remove the workaround temporarily
qm guest exec $V -- ip neigh flush dev eth0 2>/dev/null
qm guest exec $V -- ping -c6 -W1 -4 $GW >/dev/null 2>&1     # forces who-has $GW
qm guest exec $V -- systemctl start gw-arp                  # restore the pin regardless of result
```
**Verdict:**
- `who-has 10.40.40.1` **appears** on the ether2 sniffer but no reply → request reaches the router →
  fix is router-side (**F1/F2**); after the fix, also expect `reply 10.40.40.1 is at …` in the sniff.
- `who-has` **never appears** on ether2 → the switch (Gi1/0/8/48) is dropping ingress → **F3/F4/F5**.

## E. Acceptance — cure proven, then retire the workaround
Only when a guest resolves its gateway **with no pin**:
**RUNS ON: workstation → `ssh hv02`**:
```bash
for V in 301 307 312; do      # church, custos (v40), jolarca (v41)
  GW=$([ "$V" -ge 312 ] && echo 10.41.41.1 || echo 10.40.40.1)
  qm guest exec $V -- systemctl stop gw-arp 2>/dev/null
  qm guest exec $V -- ip neigh flush dev eth0 2>/dev/null
  sleep 2
  echo "$V dyn-neigh: $(qm guest exec $V -- ip neigh show $GW 2>/dev/null | python3 -c 'import sys,json;print(json.load(sys.stdin).get("out-data","").strip())')"   # expect REACHABLE, no lladdr pin
  echo "$V egress:    $(qm guest exec $V -- curl -4 -sS -o /dev/null -w '%{http_code}' --max-time 8 http://archive.ubuntu.com/ubuntu/dists/noble/InRelease 2>/dev/null | python3 -c 'import sys,json;print(json.load(sys.stdin).get("out-data",""))')"  # v41 will be 000 by policy, not a fault
  qm guest exec $V -- systemctl start gw-arp 2>/dev/null
done
```
When `dyn-neigh` reads `REACHABLE` on a VLAN-40 guest with `gw-arp` stopped → **#273 is cured**.
Then follow the retirement path in `docs/runbooks/hv02-template-9003-rebuild-clone-test.md` §7:
remove `jol-gw-fix`/`gw-arp` from template 9003/9004 build and the 14 guests, and close **#273**.

## F. If none of F1–F5 reproduces (record honestly, do not fake an RCA)
If the guest's `who-has` reaches ether2, `arp=enabled`, bridge admits tagged, and the switch is clean,
yet no reply still returns — that is an unresolved asymmetric-forwarding fault. Do NOT write a
cause you have not measured. Capture: `/tool sniffer quick` on **both** `ether2` and `vlan40`
during the D generator, the router's `/interface ethernet print stats=ether2` rx/tx counters
before/after, and the guest-side hv02 `nic1` tcpdump, then escalate to a full L2 trace and keep
the `gw-arp` workaround in place until proven (per the serving-proof rule — the workaround stays
until the cure is measured, never removed on prose).

## Handoff / non-goals
- Non-interactive `ssh n2048` returned rc=0 with BLANK output previously (TextWare emits nothing to
  pipes) — **never mutate the switch from a pipe**; operator pastes at the serial console and reads
  back.
- This runbook does not address VLAN-43 (Custos segregation) or the backup ceremony — separate gates.
