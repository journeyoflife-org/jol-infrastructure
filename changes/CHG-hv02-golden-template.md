# CHG-hv02-golden-template — replace cross-tenant template 9004 with clean per-tenant golden templates

**Status: DRAFT — for owner review. NOT applied.**
**Date:** 2026-12-25  **Change class:** provisioning / golden-template  **Risk:** MEDIUM (guest rebuilds)
**Authority:** ADR-0013 §5 (per-tenant hardened golden templates) and open
question #4.

## 0. Measured leak (live `qm config`, 2026-12-25)

`hv02` templates: `9000`, `9003`, `9004` — **all unregistered in any tracked file**.
The only clone source in use is **9004** (`tpl-ubuntu2404-20261017-9004`), a
Journey-of-Life artefact. `qm config 9004`:
- `ciuser: jol-admin`
- `sshkeys:` an ed25519 key whose comment is `jol-workstation-hv02-20261118`
- `net0: …,bridge=vmbr1,tag=40` (VLAN placement baked into the template)
- `agent: enabled=1`, `template: 1`

**The decisive finding — the leak survives cloning.** `qm config 316` (a
non-JoL guest) shows `ciuser: ca-lab-admin` (overridden at clone) **but the
`sshkeys` entry is still present** and `net0 tag=40` is inherited. So
`qm clone` overrides the cloud-init user but does **not** clear the baked
authorised key: **every 9004-derived guest authorises the JoL workstation key in
root's `authorized_keys`, regardless of tenant.** That is a cross-tenant
access-control defect, not merely a naming smell.

`jol-gw-fix` (an in-image gateway-pinning systemd unit) is reported by the prior
audit; re-confirm at apply via
`qm guest exec <id> -- cat /etc/systemd/system/jol-gw-fix.service`.

## 1. Executor role
`oncall-platform` (human). Agent drafts and verifies only; it does not build or
rebuild guests.

## 2. Approver role
Platform owner (single-operator interim governance, ADR-012).

## 3. Target environment and device list
- `pve-prod-hv02` (10.60.60.21): template lifecycle + the guests derived from 9004.
- Going forward, **per-tenant golden templates are owned by each spoke**; this
  record fixes the leak on the interim SoR (jol-infrastructure) and defines the
  build procedure. Custos/ViaVitae/JolArca templates belong in their own repos.

## 4. Maintenance window and expected duration
Phased. Each guest rebuild is its own maintenance slot (cattle: destroy + re-apply
from code). The **interim key-strip** (§6 S0) is minutes and can run first.

## 5. Pre-flight checks
1. Enumerate 9004-derived guests by provenance fingerprint
   (`meta: creation-qemu=11.1.3,ctime=1796747414`) — expect 301–314, 316.
2. Confirm cloud-init datasource works on the target storage (`local:cloudinit`);
   `isostore` rejects the images content-type.
3. Confirm the management VLAN has **no DHCP** → every rebuilt guest needs a
   static `ipconfig0` from the owner's IPAM, not a lease.
4. Back up any guest with unsourced local state before destroy (stop condition §8).

## 6. Apply steps (phased; ordered)
- **S0 (urgent, reversible interim):** remove the inherited `jol-workstation-hv02`
  key from root's `authorized_keys` on every non-JoL guest derived from 9004, so the
  access leak stops **now** while the rebuild is scheduled. Do not wait for S1.
- **S1** build a **clean golden template** from a stock Ubuntu 24.04 genericcloud
  image: `qm create` → `qm disk import` → promote `scsi0` (separate step) → install
  `qemu-guest-agent` + cloud-init → **do NOT set `ciuser`, `sshkeys`, or a baked
  `net0 tag`** → `qm template`. Register it in `guest-register.md` and
  `host_vars/pve-prod-hv02.yml`.
- **S2** inject identity **at clone time via cloud-init**, never in the image:
  per-guest `ciuser`, **per-purpose SSH keys referenced by name/secret-store**
  (not one shared workstation key), `net0 tag` per guest, `ipconfig0` from IPAM.
- **S3** extract `jol-gw-fix` into declared netplan / a declared per-guest unit —
  not an in-image systemd service (network placement is per-guest state).
- **S4** rebuild existing 9004-derived guests from the clean template at their next
  windows (destroy + re-apply from code); after S0 they are already de-leaked.
- **S5** retire template 9004 only once no guest derives from it.

## 7. Verification and success criteria
1. `qm config <new-template>` shows **no** `ciuser`/`sshkeys` and no baked `tag`.
2. A test clone shows an empty root `authorized_keys` until cloud-init injects the
   intended per-purpose key; `qm guest exec <id> -- cat /root/.ssh/authorized_keys`
   confirms **no** `jol-workstation-hv02` key on any non-JoL guest.
3. Each rebuilt guest is reachable via its declared static IP and its backup job
   (per #322 / parent plan) still matches by VMID.

## 8. Stop conditions
- A guest with unsourced/irreplaceable local state → **do not destroy**; snapshot
  and back up first, or migrate in place instead of rebuild.
- New template missing `qemu-guest-agent` → abort (agent-based verification fails).
- No IPAM entry for a rebuilt guest's static IP → abort (no DHCP on the VLAN).

## 9. Recovery path
- Template 9004 is retained until S5, so any rebuild can fall back to it.
- S0 is reversible (re-add the authorised key) if an operator depended on it — but
  the intent is to replace it with per-purpose keys, not restore it.
- A failed rebuild is `destroy + re-apply`; guests are cattle, host is unaffected.

## 10. Rollback owner and deadline
Owner (`oncall-platform`). S0 immediate; per-guest rebuild rolled back individually.

## Boundary
This record plans the remediation; it builds no template and changes no guest.
The **S0 key-strip is a security action** and should be prioritised ahead of the
full rebuild; it is still a host mutation and stays a human-executed, verified step.

## S0 execution record — applied 2026-12-25 (interim de-leak, DONE)

- **When:** 2026-12-25T21:27:52Z.
- **What:** stripped the inherited `jol-workstation-hv02` root key from the
  **cross-tenant** 9004-derived guests **304,305,306,307,308,309,310,311,312,313,314**
  (ViaVitae 304–306, Custos 307–311, JolArca 312–314).
- **How:** per-guest `qm guest exec`, single-purpose calls — verify
  (`grep -c` = 1) → in-guest backup → `sed -i '/jol-workstation-hv02/d'` →
  confirm (`remaining=0`).
- **Result:** all **11** show `remaining=0`; in-guest backups
  `authorized_keys.bak-20261225T212752Z` retained on each.
- **Independent re-verification:** re-run from the workstation
  (`ssh hv02 '… grep -c jol-workstation-hv02 …'`) returned `out-data:"0\n"` for
  every one of 304–314 (grep exit 1 = no match = key gone) — confirmed on a second
  surface, not just the executing shell.
- **Not touched (deliberate):** 301–303 and 316 are now **JoL-owned** (ADR-0013),
  so that key is same-tenant for them; they move to per-purpose keys at the
  S1–S5 rebuild, not in S0.
- **Interpretation note:** the strip-loop `exitcode:0` (grep found the key) vs the
  re-scan `exitcode:1` (grep found none) is grep's normal no-match semantics — the
  0→1 flip is the present→gone transition, not a failure. `"exited":1` is qm's
  "exited normally" flag, not an error.
- **Rollback:** restore per guest from its in-guest
  `authorized_keys.bak-20261225T212752Z`.
- **Change-class status:** **S0 = DONE.** S1–S5 (clean per-tenant golden templates,
  per-purpose keys by reference, rebuild, retire 9004) remain **open**.
