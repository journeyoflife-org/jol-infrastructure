# Rebuild hv02 template 9003 + clone-test the #273 gw-arp fix

**Status:** DRAFT — operator-bound. **Runs on:** `pve-prod-hv02` (10.60.60.21), driven from the operator workstation via the `hv02` SSH alias.
**Change record:** issue **#273** (VLAN-40/41 gateway-ARP ingress fault). **Script:** `scripts/provisioning/hv02-template-build.sh` (landed c79f440).
**Risk:** MEDIUM — irreversible `qm template` cut + new guest creation; **executor is the authorised human with root on hv02**; the agent verifies by read-back only.
**§0.3:** snapshot/backup nothing of a template in place — cut a NEW VMID and retain the old one (do **not** overwrite 9003).

---

## 0. Why 9004, not overwrite 9003

The live wave cloned from **9003**, which carries neither the on-segment DNS nor the `jol-gw-fix.service` unit — so every clone re-broke on first boot. Rebuilding **in place** would destroy the only known-good base and its provenance. Follow the fleet's proven `9001 → 9002` pattern (issue #213): cut the corrected template as a **fresh VMID (9004)**, clone-test it, retain **9003** as `do-not-clone`, and repoint future provisioning to 9004. This runbook uses candidate values **9004** (template), **940** (tag-40 test clone), **941** (tag-41 test clone), and IPs `10.40.40.80` / `10.41.41.80` — **all must be re-confirmed free in §1/§2/§3 before use**, never assumed.

## 1. Pre-gates (read-only; abort on any failure)

**RUNS ON: workstation → `ssh hv02`** (remote target `pve-prod-hv02`):
```bash
# node identity + virtualization
[ "$(hostname -s)" = "pve-prod-hv02" ] || { echo "WRONG NODE"; exit 1; }
[ -e /dev/kvm ] && grep -q -m1 svm /proc/cpuinfo && echo "KVM_OK" || echo "GATE FAIL: AMD-V off (re-read after every reboot)"

# candidate VMIDs free on THIS node AND not colliding fleet-wide (paste hv01/hv03/prox01 census into #273)
for v in 9004 940 941; do [ -e /etc/pve/qemu-server/$v.conf ] && echo "GATE FAIL: $v exists" || echo "vmid-$v-free-local"; done
qm list | awk 'NR>1{print $1}' | grep -E '^(9004|940|941)$' && echo "GATE FAIL" || echo "not-in-qm-list"

# template 9003 present + is the current clone source; 9000 legacy
qm config 9003 | grep -q '^template: 1' && echo "9003-is-template" || echo "GATE FAIL: 9003 not a template"

# capacity: vmdata headroom for one more template (~3.5G) + scratch clones
zfs list -o name,used,avail vmdata

# break-glass PUBLIC key: exactly one modern key, 0600, NOT the cluster authorized_keys
test -f /root/template-breakglass.pub && echo "pubkey-file-present" || echo "GATE FAIL: no staged pubkey"
```
**Judgement gate:** every line must read OK/`-free-local`/`not-in-qm-list`. Fleet-wide VMID uniqueness (hv03 `10.60.60.22`, prox01, any surviving hv01 refs) is a **console/human step** — the script's own `#174 P-1` precondition; do not proceed to `--execute` on a local-only check.

## 2. Rebuild template 9004 — OPERATIVE METHOD: clone 9003 + offline jol-gw-fix bake

**Why the base-image `--execute` path was replaced.** Two builds from the publisher cloud image failed for structural reasons under #273: (a) `BAKE_WAIT` had a <5 s margin against the ~296 s first boot (so `boot-finished` read absent), and fundamentally (b) **cloud-init `bootcmd` runs in the BOOT stage, before the interface has a route**, so it cannot supply the gateway pin the CONFIG-stage `apt install qemu-guest-agent` needs. The build guest itself hits the #273 ARP fault → chicken-and-egg: the base-image bake cannot complete while inbound SVI ARP is broken. Cloning the already-agent-baked template **9003** removes the egress dependency and yields the same final artifact (agent present + gw-fix baked + identity cleared). The base-image script stays at `scripts/provisioning/hv02-template-build.sh` for a clean rebuild **after** #273 is cured at source.

**RUNS ON: pve-prod-hv02 console (authorised human — `qm template` is irreversible):**
```bash
# 0. clear any stale/partial 9004
[ -e /etc/pve/qemu-server/9004.conf ] && qm destroy 9004 --purge
# 1. clone the agent-baked source (no egress needed)
qm clone 9003 9004 --full --storage vmdata --name tpl-ubuntu2404-20261017-9004
qm stop 9004; while ! qm status 9004 | grep -q stopped; do sleep 3; done
# 2. offline-bake the VLAN-agnostic jol-gw-fix unit + re-sysprep identity into the rootfs
VOL=$(qm config 9004 | sed -n 's/^scsi0: *\([^,]*\).*/\1/p')
L=$(losetup --find --show -P "$(pvesm path "$VOL")")
R=$(ls -S ${L}p* | head -1); mkdir -p /mnt/tpl; mount -o rw "$R" /mnt/tpl
install -d -m0755 /mnt/tpl/usr/local/sbin
cat > /mnt/tpl/usr/local/sbin/jol-gw-fix.sh <<'SH'
#!/bin/bash
ROUTER_MAC=d0:ea:11:4b:67:a0
for i in 1 2 3 4 5 6; do GW=$(ip -4 route show default|awk '{print $3}'); IF=$(ip -4 route show default|awk '{print $5}'); [ -n "$GW" ] && [ -n "$IF" ] && break; sleep 2; done
[ -n "$GW" ] || exit 0
ip neigh replace "$GW" lladdr "$ROUTER_MAC" dev "$IF" nud permanent || true
resolvectl dns "$IF" "$GW" || true
SH
chmod 0755 /mnt/tpl/usr/local/sbin/jol-gw-fix.sh
cat > /mnt/tpl/etc/systemd/system/jol-gw-fix.service <<'SV'
[Unit]
Description=JOL hv02 gateway ARP+DNS workaround (issue #273)
After=network.target
[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/usr/local/sbin/jol-gw-fix.sh
[Install]
WantedBy=multi-user.target
SV
install -d -m0755 /mnt/tpl/etc/systemd/system/multi-user.target.wants
ln -sf /etc/systemd/system/jol-gw-fix.service /mnt/tpl/etc/systemd/system/multi-user.target.wants/jol-gw-fix.service
# re-sysprep so clones get fresh identity — never assume the clone inherited a clean state
: > /mnt/tpl/etc/machine-id; rm -f /mnt/tpl/var/lib/dbus/machine-id /mnt/tpl/etc/ssh/ssh_host_*
# fail-closed asserts BEFORE umount
grep -q 'ROUTER_MAC=d0:ea:11:4b:67:a0' /mnt/tpl/usr/local/sbin/jol-gw-fix.sh || { umount /mnt/tpl; losetup -d "$L"; echo BAKE-MISMATCH; exit 9; }
test -L /mnt/tpl/etc/systemd/system/multi-user.target.wants/jol-gw-fix.service || { umount /mnt/tpl; losetup -d "$L"; echo NOT-ENABLED; exit 9; }
sync; umount /mnt/tpl; rmdir /mnt/tpl; losetup -d "$L"
# 3. strip any inherited build seed, then finalize
qm set 9004 --delete ipconfig0 2>/dev/null; qm set 9004 --delete cicustom 2>/dev/null
qm template 9004
```

**Read-back — RUNS ON: workstation → `ssh hv02`:**
```bash
qm config 9004 | grep -q '^template: 1' && echo "9004-is-template OK" || echo "GATE FAIL: not a template"
qm config 9004 | grep -qE '^(ipconfig0|cicustom):' && echo "GATE FAIL: build seed leaked" || echo "clean"
```
**Do NOT delete 9003** — it stays the known-good fallback until §3 and §4 pass.

**§3 is mandatory, not optional:** proving 9004 reads as a template does NOT prove it is clone-safe. Only the §3 clone-test (a real clone boots with a responsive agent AND `jol-gw-fix` auto-restores egress/DNS with no manual pin) is the acceptance gate. Do **not** rely on an offline `losetup`+`ls -S | head -1` partition probe to confirm `/usr/bin/qemu-ga` — that heuristic picked the wrong GPT partition in practice; boot a clone and check the agent responds instead.


## 3. Clone-test — the real proof (baked ≠ clone-safe)

Cut two throwaway clones from **9004**, one per VLAN, and prove `jol-gw-fix.service` restores connectivity **on first boot with no manual neighbour pin**.

### 3a. Free-IP gate (guest-side ping oracle, NOT the router ARP table)
**RUNS ON: workstation → `ssh hv02`**:
```bash
# 10.40.40.80 free? probe FROM an existing VLAN-40 guest (301). 0 received = free.
qm guest exec 301 -- ping -c2 -W2 -4 10.40.40.80 >/dev/null 2>&1 && echo "TAKEN 10.40.40.80" || echo "FREE 10.40.40.80"
# 10.41.41.80 free? probe FROM an existing VLAN-41 guest (312). 0 received = free.
qm guest exec 312 -- ping -c2 -W2 -4 10.41.41.80 >/dev/null 2>&1 && echo "TAKEN 10.41.41.80" || echo "FREE 10.41.41.80"
```
If either reads `TAKEN`, pick another candidate and re-gate. Never conclude "free" from the router ARP table (ageing gives false negatives).

### 3b. Clone + boot (tag-40 and tag-41)
**RUNS ON: workstation → `ssh hv02`**:
```bash
# tag-40 test clone
qm clone 9004 940 --name gwfix-test40 --storage vmdata --full \
  --net0 "virtio,bridge=vmbr1,tag=40"
qm set 940 --ipconfig0 "ip=10.40.40.80/24,gw=10.40.40.1" --onboot 0 --agent enabled=1
qm start 940

# tag-41 test clone
qm clone 9004 941 --name gwfix-test41 --storage vmdata --full \
  --net0 "virtio,bridge=vmbr1,tag=41"
qm set 941 --ipconfig0 "ip=10.41.41.80/24,gw=10.41.41.1" --onboot 0 --agent enabled=1
qm start 941

# wait for agents (cloud-init first-boot + jol-gw-fix)
for v in 940 941; do for i in $(seq 1 30); do sleep 5; qm guest cmd $v ping >/dev/null 2>&1 && { echo "$v agent up ~$((i*5))s"; break; }; done; done
```

### 3c. Prove jol-gw-fix auto-restored (NO manual `ip neigh` issued here)
**RUNS ON: workstation → `ssh hv02`**:
```bash
gx(){ qm guest exec $1 -- sh -c "$2" 2>/dev/null | python3 -c "import sys,json;print(json.load(sys.stdin).get('out-data','').strip())" 2>/dev/null; }

echo "===== tag-40 clone 940 ====="
echo "unit:      $(gx 940 'systemctl is-enabled jol-gw-fix; systemctl is-active jol-gw-fix; systemctl is-enabled jol-gw-fix.service >/dev/null 2>&1')"
echo "derived-gw:$(gx 940 'ip -4 route show default | awk "{print \$3\" dev \"\$5}"')"
echo "neigh:     $(gx 940 'ip neigh show 10.40.40.1')"            # expect PERMANENT lladdr d0:ea:11:4b:67:a0
echo "resolv-dns:$(gx 940 'resolvectl status | grep -m1 "Current DNS"')"  # expect 10.40.40.1
echo "DNS-resolve:$(gx 940 'getent hosts archive.ubuntu.com | head -1')"
echo "EGRESS:    $(gx 940 'curl -4 -sS -o /dev/null -w "%{http_code}" --max-time 8 http://archive.ubuntu.com/ubuntu/dists/noble/InRelease')"  # expect 200
echo "apt:       $(gx 940 'apt-get update -o Acquire::Retries=1 >/dev/null 2>&1; echo rc=$?')"   # expect rc=0
echo "machine-id:$(gx 940 'cat /etc/machine-id')"

echo "===== tag-41 clone 941 ====="
echo "unit:      $(gx 941 'systemctl is-active jol-gw-fix')"
echo "derived-gw:$(gx 941 'ip -4 route show default | awk "{print \$3}"')"   # expect 10.41.41.1
echo "neigh:     $(gx 941 'ip neigh show 10.41.41.1')"                       # expect PERMANENT to router MAC
echo "resolv-dns:$(gx 941 'resolvectl status | grep -m1 "Current DNS"')"     # expect 10.41.41.1
echo "DNS-resolve:$(gx 941 'getent hosts archive.ubuntu.com | head -1')"     # expect resolves (router answers locally)
echo "machine-id:$(gx 941 'cat /etc/machine-id')"
```

### 3d. Acceptance criteria
| Gate | tag-40 (940) | tag-41 (941) |
|---|---|---|
| `jol-gw-fix` unit | active, enabled | active, enabled |
| gateway neighbour | `PERMANENT` → `d0:ea:11:4b:67:a0`, **never manually pinned** | same, on `10.41.41.1` |
| resolved DNS = on-segment SVI | `10.40.40.1` | `10.41.41.1` |
| name resolution works | `getent` returns A/AAAA | `getent` returns (router answers locally) |
| **internet egress** | `curl` **200**, `apt rc=0` | **expected to FAIL** — `jolarca41-no-WAN-G10` denies VLAN-41 WAN by design; NOT a regression |
| clone-safe identity | machine-id non-empty AND ≠ template AND ≠ 941 | machine-id ≠ 940 and non-empty |

**Judgement:** tag-40 proves the **full** path (neighbour + DNS + egress + apt) is restored automatically on a fresh clone. tag-41 proves the **VLAN-agnostic** derivation (gateway/DNS follow its own tag) and that the workaround is orthogonal to the WAN policy — its egress failure is the *correct* control, not the #273 fault. If tag-40 shows a `FAILED`/absent neighbour or non-200 egress **without any manual pin**, the bake is broken → §5 rollback.

## 4. On pass — promote 9004, retire 9003, record
- Repoint provisioning/future clones to template **9004**; mark **9003 `do-not-clone`** (retain, do not delete — it is the pre-fix fallback until a #273 cure lands).
- Destroy the scratch clones (see §6).
- Add a `docs/servers/pve-prod-hv02.md` Change History row + a paired `CHANGELOG.md` row referencing **#273**: "template re-cut as 9004 with #273 gw-arp/DNS bake; clone-tested tag-40 (egress 200) + tag-41 (neighbour/DNS correct)". Land via the signed worktree/fast-forward pattern.

## 5. Rollback (if §3c fails)
- **Do not delete 9003.** Leave the broken 9004 un-cloned; `qm destroy 9004` only after confirming nothing cloned from it (destroying a template removes its own snapshots — memory: never rely on a snapshot nested in the object you purge).
- Scratch clones 940/941: `qm shutdown` then `qm destroy --purge`.
- Re-open the diagnosis on **#273**: re-run the tcpdump proof on hv02 `nic1` for the clone's `who-has` and confirm the unit actually ran (`journalctl -u jol-gw-fix`); a silent unit failure (e.g. `resolvectl` absent, interface name ≠ `eth0`) is the likely cause.

## 6. Cleanup
**RUNS ON: workstation → `ssh hv02`**:
```bash
for v in 940 941; do qm shutdown $v 2>/dev/null; sleep 3; qm status $v | grep -q stopped || qm stop $v; qm destroy $v --purge; done
qm list | grep -E ' (940|941) ' || echo "scratch-destroyed"
```

## 7. VOID conditions (delete this workaround)
This whole runbook exists only because **#273 is open** — the router SVI not answering guest ARP. Once gateway ARP resolves dynamically (N2048 trunk ingress / MikroTik SVI arp-mode fixed at the console):
- Remove `jol-gw-fix.sh` + `jol-gw-fix.service` from the template build (step 5a) and cut a clean template (9005), and
- `systemctl disable --now` + delete the unit on the existing 14 guests, then re-verify egress with **no** static neighbour.
Track that in **#273**; do not let the workaround outlive the fault it papers over.
