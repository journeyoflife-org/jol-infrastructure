# CHG-hv02-golden-template-build — build a clean golden template (9005) to retire 9004

**Status: DRAFT — for owner review. NOT applied.**
**Date:** 2026-12-25  **Change class:** provisioning / golden-template build  **Risk:** MEDIUM
**Parent:** `CHG-hv02-golden-template.md` (#325/#326). S0 is done; this is S1–S5.

## 0. Measured constraints (live, 2026-12-25)

- **hv02 host outbound is CONFIRMED** (2026-12-25): `curl -w %{http_code}` from the
  node returns **200** (see Erratum — an earlier `curl -sI` HEAD probe returned
  empty and was wrongly recorded as "no outbound"). The stock
  `noble-server-cloudimg` image still does **not** ship `qemu-guest-agent`, so a
  bare build needs the **guest** to reach apt.
- **Host egress ≠ guest egress**: a build guest on VLAN 40/41 depends on the
  still-unresolved hv02 gateway-ARP defect to reach the internet. **Primary path is
  a from-bare-image build IF the build guest has working egress (5f); otherwise
  sanitise 9004 (which already has the agent) as the fallback.**
- Base image present locally: `local:iso/noble-server-cloudimg-amd64-20261017.img`
  (621 MB) — the same source 9004 was built from.
- `local` storage supports `snippets` + `images`; a cloud-init user snippet pattern
  already exists: `local:snippets/hv02-tpl-9000-user.yaml`.
- `qm config 9004` bakes exactly what must NOT be replicated: `ciuser: jol-admin`,
  `sshkeys:` (comment `jol-workstation-hv02-20261118`), `net0 …,tag=40`.
- Free template VMID in the ratified 9000–9019 block: **9005**.

## 1. Executor role
`oncall-platform` (human). Agent drafts and verifies only.

## 2. Approver role
Platform owner (single-operator interim governance, ADR-012).

## 3. Target environment and device list
- `pve-prod-hv02`: create template **9005**, later retire **9004**.
- New guests clone from 9005; existing 301–314/316 rebuilt from it over time.
- Per ADR-0013 §5 the ideal is **per-tenant** templates; a single **neutral clean**
  template (no baked identity) already closes the leak, with identity injected at
  clone time. Per-tenant variants are a later refinement, not required to de-leak.

## 4. Maintenance window and expected duration
Building 9005 is additive and does not touch running guests (~30 min). Retiring
9004 (S5) happens only after verification and a guest-by-guest rebuild.

## 5. Read-only verification set (run BEFORE building, and again on the result)

```bash
# ON hv02 (10.60.60.21) — you are already root there; no ssh wrapper
# a) confirm the leak fields on the source template (expect ciuser/sshkeys/tag present)
qm config 9004 | grep -E '^(ciuser|sshkeys|net0)'
# b) host outbound (definitive http code, not a HEAD)
curl -sS --max-time 6 -o /dev/null -w 'host_http=%{http_code} ' https://cloud-images.ubuntu.com/; echo
# 5f) GUEST egress (the real gate for a bare build): boot a throwaway clone of 9004
#     and from INSIDE it: curl -sS -o /dev/null -w 'guest_http=%{http_code}' https://archive.ubuntu.com
# c) confirm 9005 is free
qm status 9005 2>&1 | head -1        # expect: VMID 9005 does not exist
# d) after 9005 exists — it must be CLEAN:
qm config 9005 | grep -E '^(ciuser|sshkeys)' && echo "FAIL: identity baked" || echo "OK: no ciuser/sshkeys"
qm config 9005 | grep -E '^net0' | grep -q 'tag=' && echo "FAIL: vlan tag baked" || echo "OK: no baked tag"
qm config 9005 | grep -q '^agent: enabled=1' && echo "OK: agent present" || echo "FAIL: no agent"
# e) a throwaway clone of 9005 must have NO jol key in the guest filesystem:
#    (build a scratch clone, boot, then:)
qm guest exec <scratch> -- /bin/sh -c 'grep -c jol-workstation-hv02 /root/.ssh/authorized_keys'   # expect 0
qm guest exec <scratch> -- /bin/sh -c 'test -e /etc/systemd/system/jol-gw-fix.service && echo PRESENT || echo ABSENT'  # expect ABSENT
```

## 6. Apply steps (ordered; additive until S5)
- **S1 (PRIMARY) build 9005 from the bare local image** — cleanest, inherits no
  9004 state; needs working **guest** egress (5f) to install the agent:
  1. `qm create 9005 --name tpl-ubuntu2404-20261017-clean --memory 2048 --cores 2 --cpu host --scsihw virtio-scsi-single --agent enabled=1 --ostype l26 --serial0 socket --vga serial0 --net0 virtio,bridge=vmbr1`  (no `tag=`)
  2. `qm set 9005 --scsi0 vmdata:0,discard=on,ssd=1 --ide2 vmdata:cloudinit`
  3. `qm disk import 9005 /var/lib/vz/template/iso/noble-server-cloudimg-amd64-20261017.img vmdata`
  4. promote the imported vol **as its own step** (never combine with `--delete`):
     `qm set 9005 --scsi0 vmdata:vm-9005-disk-0`
  5. boot; set a temporary console key; `apt-get update && apt-get install -y qemu-guest-agent`
     — do **not** bake any ciuser/sshkeys or the gw-fix into the image
  6. `qm shutdown 9005`, then `qm template 9005`.
- **S1-alt (FALLBACK) sanitise 9004** — only if guest egress (5f) fails, since 9004
  already carries the agent:
  1. `qm clone 9004 9005 --full --name tpl-ubuntu2404-20261017-clean`
  2. `qm set 9005 --delete ciuser,sshkeys`
  3. `qm set 9005 --net0 virtio,bridge=vmbr1`   (no `tag=`)
  4. boot, then strip the in-image copies (qm config alone is not the only channel):
     `qm guest exec 9005 -- /bin/sh -c "sed -i '/jol-workstation-hv02/d' /root/.ssh/authorized_keys"`
     `qm guest exec 9005 -- /bin/sh -c "rm -f /etc/systemd/system/jol-gw-fix.service && systemctl disable jol-gw-fix 2>/dev/null"`
  5. shut down, then `qm template 9005`.
- **S2 identity at clone time, not in the image**: each guest gets `ciuser`,
  per-purpose `sshkeys` **referenced by name/secret-store**, `net0 tag`, and
  `ipconfig0` from IPAM via cloud-init (user snippet, mirroring
  `hv02-tpl-9000-user.yaml`) or `qm set` on the clone. No shared workstation key.
- **S3 gateway pin**: `jol-gw-fix` becomes declared netplan / a declared per-guest
  unit — never an in-image systemd service. (Note: the hv02 VLAN-40/41 gateway-ARP
  defect is a separate open issue; this step only removes it from the template.)
- **S4 rebuild existing guests from 9005** at their windows (destroy + re-apply);
  they are already de-leaked by S0, so this is hygiene, not urgent.
- **S5 retire 9004** (`qm destroy 9004`) only once no guest derives from it and 9005
  passes §5 (d)/(e).

## 7. Verification and success criteria
1. §5 (d) all OK on 9005: no `ciuser`/`sshkeys`, no baked `tag`, agent present.
2. §5 (e): a scratch clone shows `0` jol keys and `ABSENT` gw-fix.
3. A guest cloned from 9005 is reachable via its declared static IP and its
   intended per-purpose key only (not the workstation key).

## 8. Stop conditions
- Guest egress (5f) fails → use S1-alt (sanitise 9004); a bare build cannot install
  the agent without guest internet, even though the host has outbound.
- §5 (e) shows the jol key still present after the file-strip → the image has
  another copy (e.g. a different user's `authorized_keys`); enumerate before templating.
- 9005 missing agent → abort (verification and provisioning depend on it).

## 9. Recovery path
- 9005 is additive; delete it (`qm destroy 9005`) if the build is wrong — 9004 and
  all running guests are untouched until S5.
- 9004 is retained until S5, so nothing depends on the new template prematurely.

## 10. Rollback owner and deadline
Owner (`oncall-platform`). 9005 removal is immediate; S5 (retire 9004) only after §7.

## Boundary
This record builds a template and plans a rebuild; it authorises no guest destroy
until S5 and no network/router change. Per ADR-0013 §5 the durable close is a
clean per-tenant template set; this delivers the neutral clean template that stops
the leak, with per-tenant variants as a follow-on.

## Erratum — 2026-12-25 (corrects the §0 "no outbound" claim)

- **Wrong claim:** §0 originally stated hv02 has no outbound, based on a
  `curl -sI` (HTTP HEAD) probe that returned empty, and concluded the template
  "must be derived by sanitising an existing agent-bearing template."
- **Corrected:** a definitive `curl -w %{http_code}` from hv02 returns **200** — the
  node does have outbound. The HEAD request was the wrong probe; empty output was
  misread as absence.
- **What still holds:** the stock noble image lacks `qemu-guest-agent`, so a bare
  build needs the **guest** (not just the host) to reach apt — and guest egress on
  VLAN 40/41 is gated by the separate, unresolved hv02 gateway-ARP defect. Hence
  from-bare is now PRIMARY (S1) with a guest-egress precheck (5f); sanitise-9004 is
  the FALLBACK (S1-alt) when guest egress is unavailable.
- **Method lesson:** an empty `curl -sI` is not proof of no connectivity; use
  `-w %{http_code}`, and never conflate host egress with guest egress.
