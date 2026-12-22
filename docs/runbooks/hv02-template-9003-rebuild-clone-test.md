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

## 2. Rebuild the corrected template as VMID 9004

**RUNS ON: workstation → `ssh hv02`** (remote target `pve-prod-hv02`). Take a throwaway copy so `VMID`/`NAME` can be overridden without editing the landed script:
```bash
# get the promoted script onto the node (either the repo is checked out there, or scp it):
cp scripts/provisioning/hv02-template-build.sh /root/tpl-rebuild-9004.sh 2>/dev/null \
  || scp scripts/provisioning/hv02-template-build.sh hv02:/root/tpl-rebuild-9004.sh
# on the node (RUNS ON: pve-prod-hv02):
sed -i -e 's/^VMID=9000.*/VMID=9004/' \
       -e 's/^NAME=.*/NAME="tpl-ubuntu2404-20261017-9004"/' /root/tpl-rebuild-9004.sh
chmod +x /root/tpl-rebuild-9004.sh

bash -n /root/tpl-rebuild-9004.sh && echo "SYNTAX_OK"
install -d -m 0755 /var/log/jol-hv02 2>/dev/null || true   # the tee target may not exist in dry mode
# DRY RUN FIRST — every VMID/storage mutation prints PLAN (nothing created); only the tee'd log is written:
/root/tpl-rebuild-9004.sh --pubkey /root/template-breakglass.pub 2>&1 | tee /var/log/jol-hv02/rebuild-9004-dry.log
```
**Review the dry-run output** — confirm `PLAN ... VMID 9004`, the step 5a `5a-bake gw-arp` PLAN line, and that gates `vmid_9004_absent=yes`, `capacity_gate=PASS`, `pubkey_form_ok=1` would hold. **Only then**, as the authorised executor:
```bash
# RUNS ON: pve-prod-hv02 (human, interactive — a 621MB fetch + ~5min bake boot)
/root/tpl-rebuild-9004.sh --pubkey /root/template-breakglass.pub --execute 2>&1 | tee /var/log/jol-hv02/rebuild-9004-exec.log
```
The script self-gates: it **aborts before `qm template`** if the offline boot-proof (step 4) finds no `/usr/bin/qemu-ga`, no `boot-finished`, or if the step 5a asserts find `jol-gw-fix.sh`/`jol-gw-fix.service`/enable-symlink missing or `ROUTER_MAC` drift.

**Read-back (RUNS ON: workstation → `ssh hv02`):**
```bash
qm config 9004 | grep -qE '^template: 1' && echo "9004-is-template" || echo "GATE FAIL: 9004 not a template"
qm config 9004 | grep -qE '^ipconfig0:' && echo "GATE FAIL: ipconfig0 leaked to template" || echo "no-ipconfig0-good"
qm config 9004 | grep -qE '^onboot: 1' && echo "GATE FAIL: onboot" || echo "onboot-off-good"
test -e /var/lib/vz/snippets/hv02-tpl-9000-user.yaml && echo "WARN: build snippet not stripped" || echo "snippet-stripped"
```
**Do NOT yet delete 9003.** It stays the known-good fallback until §4 passes.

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
