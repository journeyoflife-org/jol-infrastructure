# hv02 pilot VM and template build — prepared command set (STEP 3)

**Target**: `pve-prod-hv02`, storage `local-lvm` (`pve/data` thin pool), guest segment VLAN 40 via
`vmbr1 tag=40`, pilot VMID **300**, template VMID **9000**.

**Status**: PREPARED, NOT EXECUTED. Nothing has been created on the node — re-verified **15:39:41Z** after the
12:17:39Z BIOS-change reboot (`find /etc/pve/qemu-server -maxdepth 1 -name '*.conf' | wc -l` = 0, 0
`template: 1`, 0 LXC, `vmid_300_rc=2`, `vmid_9000_rc=2`, thin pool 0 of 5063 chunks, VG free 16.00 g, legacy
`20260725` media hash unchanged, `20261017` media **not yet fetched**). The single mutation made in this step
was the authorized removal of the stale `vtest40` host interface (see §Gate G-5). G-1 passes and the image's
publisher provenance is now **proven** (§Provenance). **Reconfirmed 15:16Z–15:43Z (evidence §25): the
authorisation (#175 OPEN) and the node preconditions all hold, but the previously reviewed executor had six
measured defects — most seriously that its boot gate can never pass, because the ratified image ships no
`qemu-guest-agent`, and that its key input was the cluster-wide operator key list.** The corrected executor is
`.staging/hv02-template-phaseA-v2.sh` (sha256 `ead6d266…81c3`, dry-run rc=0), and Phase A is **HELD** for two
operator decisions: which single template key, and how in-guest probes are delivered (#179 HOLD-2). The pilot
is no longer part of this change record — it is held separately as **#179**, behind PBS preparation (#178).
What remains here is *human execution* of Phase A, then re-verification by read-back.

**Compliance**: SOC 2 CC6.1 / CC7.2 / CC8.1; ISO 27001 A.8.13 / A.8.22; GDPR Art. 5(1)(c) data
minimisation — **synthetic data only**, no personal data may enter this guest.

**Ratification**: the VMID/address allocation used throughout this runbook is approved under
**issue #174** (`CHANGELOG.md` row 2026-12-01T12:34:28Z) — gate **G-3 is PASS**. Gate **G-1 is PASS**
since the 12:17:39Z AMD-V BIOS change. **Building the template is authorised by issue #175** (the write
itself; #174 authorises only the number). **STEP 3 stays HELD on G-2 (template not yet built) and G-4
(no PBS registration)**, and #174 carries an explicit precondition that `qm list` from prox01 and hv01 be
pasted into the issue before any id above 300 is used.

## Roles

| Role | Holder |
|------|--------|
| Platform owner | JOL platform owner (`journeyoflife-org/devops`) |
| Project owner | none yet — pilot carries no tenant and no controller |
| Authorized executor | human operator (root on hv02) |
| Independent reviewer | `@journeyoflife-org/security` + `@IterVitae` (four-eyes on `/docs/compliance/`) |

## Prerequisite gates — measured 2026-12-01T12:46Z

⚠ **Reading the table correctly:** G-2 is not a precondition of Phase A, it is what Phase A **produces**
— so the order is: **G-1 + G-3 + G-5 PASS and §Provenance closed → run Phase A → G-2 must read PASS →
Phase B**. G-4 (off-host PBS) does not gate the mechanical clone but MUST be closed before the pilot is
called protected, and before any non-synthetic data exists anywhere on this node (§0.4).

| Gate | Requirement | State at 2026-12-01T12:46Z |
|------|-------------|----------------------------|
| G-1 | `/dev/kvm` present so a cloned VM can **start** | **PASS — flipped 2026-12-01** (was FAIL). Operator enabled AMD-V in BIOS; node rebooted ≈12:17:39Z. Verified: `/dev/kvm` `crw-rw---- root kvm 10,232`; `/proc/cpuinfo` carries the `svm` flag; `dmesg` shows `kvm_amd: Nested Paging enabled` and the former `SVM disabled (by BIOS) in MSR_VM_CR` line is **gone**; `kvm_amd` loaded, 0 blacklists; `systemd-detect-virt=none` (still bare metal). ⚠ **This gate must be re-read after every reboot** — it is firmware state, not config state |
| G-2 | A **reviewed, versioned template** exists on the node | **FAIL on existence, CLOSED on provenance.** The base media is now identified and publisher-verified: Ubuntu 24.04 LTS cloud image, **release serial `20260725`**, SHA256 `d1940f7d…b005ac` matched byte-for-byte to `https://cloud-images.ubuntu.com/releases/24.04/release-20260725/SHA256SUMS` fetched over CA-validated TLS **from the node** (§Provenance, evidence §15c). A template still does **not** exist: 0 qemu confs, 0 `template: 1`, 0 LXC, 0 vztmpl (re-verified **12:46:03Z** with `find /etc/pve/qemu-server -maxdepth 1 -name '*.conf' \| wc -l` — never `ls … \| wc -l`, which counts its own "cannot access" error and reports 1). This is now a single mechanical step — Phase A. ⚠ The *reviewed/versioned* half means the build must be recorded (base revision + checksum + cloud-init inputs) in SCM, not merely created. **Authorised by issue #175** (opened 13:00:09Z), base revision ratified as **`20261017`** |
| G-3 | Assigned pilot VMID + approved network ratified | **PASS — ratified by issue #174** (CHANGELOG row 2026-12-01T12:34:28Z). `300–313` + template `9000` + `vmbr1/tag=40/10.40.40.30` are this node's exclusive allocation; the uncommitted advisory blocks `110–119 / 210–219 / 310–319` are voided by that issue. ⚠ One gate remains **inside** the ratification: live fleet-wide uniqueness is UNVERIFIED (prox01 answers but authenticates nobody from here — its host key `SHA256:w9St…pOmM` is unchanged since 2026-08-30, corrected 15:16:32Z; hv01 is down) — `qm list` from both nodes must be pasted into #174 **before any id above 300 is used**. `pvesh get /cluster/nextid` still returns **100** (hv01 collision) and must never be used for assignment on this node |
| G-4 | Off-host PBS registered (STEP 2A) so the pilot is protectable from birth | **PENDING — unchanged** — `pvesh get /cluster/backup` = `[]`, `pbs` storage count 0, `/etc/pve/priv/storage` absent, `pbs01.jol.lan` still does not resolve, `10.10.10.30:8007` OPEN. `docs/runbooks/hv02-offsite-pbs-onboarding.md` Phase 0–4 |
| G-5 | Hypervisor holds no address inside VLAN 30/40 | **PASS** — `vtest40@vmbr1` / `10.40.40.250/24` deleted 12:04:03Z and, being transient, the deletion is now the **boot-stable** state: post-reboot `addr_in_30_40=0`, `routes_10_40=0`, `routes_10_30=0`, `vtest_links=0`, `vmbr1` has no IPv4 |

### Post-reboot drift found on the guest trunk port (12:27Z, hardening item, not a blocker)

`bridge vlan show dev nic0` read `30, 40` at 12:04Z and reads **`1 PVID Egress Untagged`, `30`, `40`** at
12:27Z. The strip of VLAN 1 was a hand edit to the **live** table during the earlier trunk debugging —
`/etc/network/interfaces` never asked for it (`bridge-vlan-aware yes`, `bridge-vids 30 40`, no port-level
PVID option), and the only `if-up.d` actors are ifupdown2's own `bridgevlan`/`bridgevlanport` modules.
So the reboot restored the kernel default and the pre-reboot observation is now **invalid as current
evidence**.

Runtime state is otherwise correct: `vmbr1 vlan_filtering 1` (slave `nic0`), `vmbr0 vlan_filtering 0`
(slave `nic1`), management path intact via `10.60.60.21/24` gw `10.60.60.1`.

Impact on this step: **none** — the pilot attaches `tag=40`, and the Dell N2048 trunk allows only
`30,40`, so an untagged VID-1 frame is dropped at the switch. Recorded because PVID 1 on a VLAN-aware
trunk port means a guest configured **without** a tag would be classified into vmbr1 VLAN 1 rather than
refused. If permanent removal is wanted, it must be declared in `/etc/network/interfaces` (verify the
ifupdown2 port-level option exists on this release before writing it) — never applied as a runtime-only
`bridge vlan del`.

## Provenance of the only guest media on the node — ✅ VERIFIED (2026-12-01T12:40Z)

```
file=noble-server-cloudimg-amd64.img  size=624105472  sha256=d1940f7d69d343355e183dff…b005ac
path=/var/lib/vz/template/iso/  mode=644 root:root  mtime=Jul 25 16:34
qemu-img: qcow2, virtual 3.5 GiB, corrupt=false      identity=Ubuntu 24.04 LTS cloud image, serial 20260725
```

| Provenance item | Result |
|-----------------|--------|
| Internal chain of custody | ✅ same SHA256 recorded on hv01 (`hv01-storage-inspection-20261021.txt` §3) and re-measured on hv02 after the copy off the erased `sda` |
| Publisher checksum | ✅ `MATCH_FOUND` in `https://cloud-images.ubuntu.com/releases/24.04/release-20260725/SHA256SUMS` → `d1940f7d…b005ac *ubuntu-24.04-server-cloudimg-amd64.img` |
| Channel | ✅ fetched **from hv02 itself**, `SSL certificate verify ok`, `subject CN=cloud-images.ubuntu.com`, issuer Let's Encrypt `YR1`, no `-k`, no pin |
| Byte size cross-check | ✅ `HEAD` on the upstream image → `200`, `Content-Length: 624105472` = on-host size |
| Revision string | ✅ **`20260725`** — recorded because "Ubuntu 24.04" is not a version |
| OpenPGP signature | ⚠ **NOT verified** — `gpg --verify` names RSA key `D2EB44626FDDC30B513D5BB71A5D6C4C7DB87C81` and stops at `Can't check signature: No public key`. The conclusion rests on CA-authenticated TLS + exact hash/size match, not on OpenPGP. ⚠ UNVERIFIED: that fingerprint against a second channel. ⚠ **Correction (15:39:41Z)**: this row previously added that the `.gpg` "answers `302`/352 B (a redirect stub, not a signature)" — **that half was my probe defect, not a publisher absence**. With redirects followed (`-L`) all three URLs (`release-20260725`, `release-20261017`, `noble/current`) answer **200**, `Content-Length: 833`, and the fetched object is a real armored `-----BEGIN PGP SIGNATURE-----` block (`file -b` → "PGP signature Signature (old)"). The signature EXISTS and has simply never been checked, because the publisher key is on no keyring on this node |

Two things this section previously got wrong and now corrects:

1. **"hv02 has no egress" was FALSE.** It was inferred from one silent `curl -sSI` at 11:52:36Z.
   Measured 12:39:23Z/12:39:46Z on the node: `curl -4` to `cloud-images.ubuntu.com` → **200** in 0.28 s,
   `download.proxmox.com/…/InRelease` → **200**, `google.com/generate_204` → **204**, all via
   `default via 10.60.60.1 dev vmbr0`; IPv6 is dead (`curl -6` rc=7, `Network unreachable`). The failed
   probe combined two defects — HEAD (`-I`) and an AAAA-first attempt on a host with no v6 route.
2. **Filename convention is not a mismatch.** The `releases/24.04/release-<serial>/` tree publishes these
   bytes as `ubuntu-24.04-server-cloudimg-amd64.img`; the `noble/` tree uses
   `noble-server-cloudimg-amd64.img`. The on-host file uses the second name and matched the first list.
   `noble/20260801` ≡ `releases/24.04/release-20260801` (both `0533b065…`) proves the trees carry the
   same builds. `noble/20260725/` itself is **404** — the daily tree keeps only ~6 builds — which is why
   the earlier searches for our hash came up empty.

### Base-revision decision — ✅ RATIFIED **Option B** (operator, 2026-12-01)

Our verified build is **129 days** behind `noble/current` (`20261017`, SHA256 `04e8f246…`, 621 284 352 B),
which is itself 45 days old. Noble is supported to 2029, so this is patch level, not end-of-life — but a
template is inherited unchanged by all 14 planned guests, so the base revision is a decision:

| Option | For | Against | Outcome |
|--------|-----|---------|---------|
| **A. Build from the on-host `20260725`** | zero download, provenance already proven, identical base to the existing VMIDs 100–102 estate | ~129 days of pending CVEs must be closed inside the guest before `qm template`, which needs guest-side apt reachability on VLAN 40 (never yet proven, see Phase C) | **not taken** |
| **B. Fetch `20261017` on-node, verify, then build** | newest verified upstream; ~6 weeks of pending fixes instead of ~18; one extra ~621 MB download onto `local` (84 G free) | the pilot's base then differs from hv01's existing guests; adds a production write (new file in dir storage) that needs its own change record | ✅ **RATIFIED** — the divergence from hv01 is the lesser cost, and the change record is issue **#175** |

Option B's fetch, with verification **before** anything touches the template. The reviewed executor for this
block is now **`.staging/hv02-template-phaseA-v2.sh`** (sha256 `ead6d2660c195828fac3537d1323106921b32b620a3649b183761bcd62ca81c3`,
310 lines, dry-run on the node 15:31:34Z) — it replaces `.staging/hv02-template-phaseA.sh`
(`b4f281a5…aa556`), whose fetch read the **moving** `noble/current` tree while asserting a fixed serial and
whose boot gate could never pass (evidence §25 T3-3/T3-6). The block below is the same shape v2 executes:

```bash
cd /var/lib/vz/template/iso
IMG=noble-server-cloudimg-amd64-20261017.img
[ -e noble-server-cloudimg-amd64.img ] || { echo "ABORT: the 20260725 media is gone"; exit 9; }
# SERIAL-PINNED tree — noble/current moves daily and is used only as a cross-check below
curl -4 -fsSLLo SHA256SUMS-20261017      https://cloud-images.ubuntu.com/releases/24.04/release-20261017/SHA256SUMS
curl -4 -fsSLLo SHA256SUMS-20261017.gpg https://cloud-images.ubuntu.com/releases/24.04/release-20261017/SHA256SUMS.gpg
curl -4 -fsSLLo "$IMG" https://cloud-images.ubuntu.com/releases/24.04/release-20261017/ubuntu-24.04-server-cloudimg-amd64.img
# verify against the publisher listing (retargeted to the file we actually hold):
grep -F '*ubuntu-24.04-server-cloudimg-amd64.img' SHA256SUMS-20261017 \
  | sed "s|ubuntu-24.04-server-cloudimg-amd64.img|$IMG|" | sha256sum -c -
# expected: 04e8f2461a16a44e78a370284471f29616cdd9baf1893df25807b71f985b6c94
# second channel (WARN only — the trees carry the same builds while current == 20261017, measured 15:22:50Z):
curl -4 -fsSL https://cloud-images.ubuntu.com/noble/current/SHA256SUMS | grep -F '*noble-server-cloudimg-amd64.img'
```

⚠ **Two traps, both measured here.** (1) Publisher lines are `<64hex> *<name>` — a literal asterisk; a
`'^[0-9a-f]{64}  <name>$'` grep matches **0** lines (`grep -Fc '*<name>'` = 1). (2) The `releases/` tree
publishes the same bytes under a **different filename** (`ubuntu-24.04-*`, not `noble-*`), so the URL and the
grep pattern must be changed **together** — change one and the script dies at the verify step for a reason
that looks like corrupt media. Also: `sha256sum -c` on an empty file is **rc=1** (`no properly formatted
checksum lines found`), so it fails loudly rather than passing vacuously — that hypothesis was tested and
refuted (evidence §25 T3-11(i)).

Only a `OK` from `sha256sum -c` may precede Phase A; a `FAILED` means stop and re-fetch, not proceed. The
checksums file is named by serial (`SHA256SUMS-20261017`) so a later fetch cannot silently overwrite the
evidence of this one. **`SHA256SUMS-20261017` and `.gpg` are also on the rollback list** — `/var/lib/vz` is
not a separate filesystem (`df` resolves it to `/`, 84 G), so the fetch consumes pve-root, the filesystem
that holds `/etc/pve` (evidence §25 T3-9).

Never overwrite the `20260725` file: since hv01's `hdd-iso` partition was zero-filled it is the fleet's
**only** copy of the media those production guests were built from, and it is the reproduction source for
any future rebuild of that estate. Keep both, named by serial.

## Phase A — build the template (executor, hv02; authorised by issue #175)

```bash
hostname -s            # gate: must print pve-prod-hv02 before anything else
BASE=/var/lib/vz/template/iso/noble-server-cloudimg-amd64-20261017.img
REV=20261017           # Option B, ratified. The on-host 20260725 file is NOT touched by any line below.
sha256sum "$BASE"      # gate: must equal 04e8f246…b6c94 before anything is created
qm create 9000 --name tpl-ubuntu2404-$REV --ostype l26 --memory 1024 --cores 1 \
  --cpu host --scsihw virtio-scsi-single --net0 virtio,bridge=vmbr1,tag=40 \
  --serial0 socket --vga serial0 --agent enabled=1
qm disk import 9000 "$BASE" local-lvm --target-disk scsi0
VOL=$(qm config 9000 | sed -n 's/^scsi0: *\([^,]*\).*/\1/p')   # PVE names the volume, not us
[ -n "$VOL" ] || { echo "ABORT: scsi0 absent after import"; exit 9; }
qm set 9000 --scsi0 "${VOL},discard=on,ssd=1" \
  --ide2 local-lvm:cloudinit --boot order=scsi0
qm set 9000 --ciuser jol-admin --sshkeys <ONE fleet pubkey file>   # never /root/.ssh/authorized_keys
qm set 9000 --onboot 0    # a template must never auto-start on host boot
qm config 9000 | grep -E '^(scsi|sata|ide|virtio|unused)[0-9]*:'   # gate: ONE data disk on scsi0, no unusedN
qm start 9000                                                    # boot proof, not config proof
sleep 90; qm status 9000 | grep running                          # qemu up (this alone proves nothing)
qm shutdown 9000                                                 # ACPI — needs no agent; 'qm stop' is a KILL
until qm status 9000 | grep -q stopped; do sleep 5; done         # bounded in the script (120 s)
# BOOT PROOF, offline and read-only, guest STOPPED (the image ships no qemu-guest-agent, so
# `qm agent 9000 ping` can never answer — see the correction below):
LV=$(pvesm path "$VOL"); L=$(losetup --find --show -P "$LV"); R=$(ls -S ${L}p* | head -1)
debugfs -R "stat /var/lib/cloud/instance/boot-finished" "$R" | grep -q Inode   # OS booted + cloud-init ran
debugfs -R "dump /etc/hostname /tmp/x" "$R"; cat /tmp/x                        # == tpl-ubuntu2404-20261017
debugfs -R "dump /etc/machine-id /tmp/y" "$R"; wc -c /tmp/y                    # 32 = really booted
debugfs -R "dump /home/jol-admin/.ssh/authorized_keys /tmp/z" "$R"; wc -l /tmp/z  # 1, contents never shown
rm -f /tmp/x /tmp/y /tmp/z; losetup -d "$L"
qm template 9000                                 # ONLY after every line above returned its expected value
```

⚠ **The boot proof was rewritten (corrected 15:22:50Z, evidence §25 T3-6).** The reviewed executor gated on
`qm agent 9000 ping`, but the **publisher manifest for this exact media contains no `qemu-guest-agent`**
(664 lines, 0 matches — census at 15:22:50Z), and `--agent enabled=1` only creates the virtio-serial port
(`QemuServer.pm:3477`); with no daemon behind it nothing answers. As reviewed, Phase A could **never** pass
its own gate: it would download 621 MB, allocate an LV, poll 120 s, and hit its own "never convert — destroy
9000" abort. The offline proof above replaces it and is strictly stronger: `boot-finished` proves the kernel
booted *and* cloud-init ran *and* the NoCloud datasource was read; `/etc/hostname` gives identity without an
agent or an IP; a non-empty `/etc/machine-id` proves the filesystem was actually booted rather than copied;
the authorized_keys line count proves the injected key landed (count only — §0.1). Keep `--agent enabled=1`
configured: it is inert today and forward-compatible if the fleet later standardises an agent-bearing image.

⚠ **`qm stop` is not a clean shutdown on this release (corrected 15:26:02Z, evidence §25 T3-7).**
`qm help stop` reads *"The qemu process will exit immediately. This is akin to pulling the power plug…"* and
offers **no `--force` option** (`keepActive`, `migratedfrom`, `overrule-shutdown`, `skiplock`, `timeout`). The
previous line here — `qm stop 9000 --force 0 && qm template 9000` — was therefore invalid syntax *and*, via
its `&&`, silently skipped the conversion on failure; and `qm stop` would have powered a dirty filesystem
into an irreversible `qm template`. Use `qm shutdown` (ACPI, agent-free) and poll for `stopped`.

⚠ **`qm disk import`, not a guessed bus (corrected 13:04Z).** `qm help disk` on this PVE 9.3.1 node
shows the verb is `qm disk import`, that without a target it imports the image as an **unused** disk, and
that **`--target-disk`** exists (`scsi0` is in its enum). An earlier draft of this runbook wrote
`qm set 9000 --scsi0 local-lvm:vm-9000-disk-0` on the assumption that import puts the volume there under
that name — an unverified assumption about a generated value, not a property of the tool. Stating the bus
removes half of it; reading `VOL` back removes the other half. Evidence §16d.

**Precondition §0.3**: the change record for this build is **issue #175** (opened 13:00:09Z,
`CHANGELOG.md` row for the same). #174 ratifies the *identifier* only and does not authorise creating
objects. `qm create 9000` writes `/etc/pve/qemu-server/9000.conf`, `qm disk import` allocates a thin LV
(≈3.5 GiB virtual) and `qm template` is **irreversible in place**. Do not run this block from the agent:
#175 assigns execution to a human, and the agent's role ends at read-back verification.

`qm template` is irreversible in one respect: a template can only be turned back into a VM by
cloning. Verify **before** that line — the guest must have booted, **proved its boot offline as above**
(not by an agent ping, which this image cannot answer), and had its timezone/keyboard set from cloud-init.

`tag=40` is on the template NIC deliberately: since the 12:17Z reboot `nic0` carries its default
`vid 1 PVID Egress Untagged` again (§Post-reboot drift), so an **untagged** build-time guest would be
classified into vmbr1 VLAN 1 rather than refused. The template needs no reachability — the boot proof reads
the guest's own filesystem while it is **stopped**, so it needs neither a network nor an agent — therefore
give it no `ipconfig0` and no DHCP, keeping `10.40.40.30` exclusively for the pilot clone. ⚠ Correction
(15:22:50Z): this paragraph previously justified that choice with *"the gate is `qm agent 9000 ping`, which
rides virtio-serial, not the network"*. The reasoning was right about the transport and wrong about the
guest: **there is no guest agent in this image to answer on that port**, so the sentence was load-bearing on
a false premise. The conclusion (no `ipconfig0`) stands on the offline proof instead.

## Phase B — clone the disposable pilot (executor, hv02)

```bash
dmsetup status pve-data                       # record BEFORE (chunks are 64 KiB each)
qm clone 9000 300 --name jol-pilot-hv02-300 --storage local-lvm --full
qm set 300 --net0 virtio,bridge=vmbr1,tag=40 \
  --ipconfig0 ip=10.40.40.30/24,gw=10.40.40.1 --nameserver 10.60.60.1
qm start 300
```

`--full` (not a linked clone) is required: linked clones pin the template's snapshot chain and would
make the pilot un-prunable in backups.

## Phase C — verification suite (nothing may be declared until every line returns)

⚠ **Structural caveat before running any of this (15:22:50Z, evidence §25 T3-6).** Seven of the eleven rows
below depend on an in-guest execution channel — four are written literally as `qm guest exec`, which requires
**qemu-guest-agent inside the guest**, and the ratified base image does not ship it. Phase B/C are therefore
held on an explicit decision (#179), because each available route
to an in-guest probe collides with another rule: `--cicustom` (verb confirmed present, `qm help set`) needs
`snippets` content that `local` does not advertise (`pvesh get /storage/local` → `vztmpl,import,iso,backup`)
and no `/var/lib/vz/snippets` directory; `apt install qemu-guest-agent` in the build needs guest WAN egress,
which the segmentation design says must be denied (and the router currently allows it — see the WAN row); and
host→guest SSH needs the hypervisor to hold a VLAN 40 address, which is precisely what gate G-5 forbids. The
recommended route is a cloud-init-driven **autonomous probe battery**: the pilot runs the checks itself at
boot, writes the results to its own filesystem, and halts; the host reads the file back offline with
`debugfs`, exactly as Phase A now proves boot. That keeps every probe genuinely "from inside the guest" with
no agent, no host squatting and no image modification — and it needs its own change record, not a footnote.

| Check | Command (on hv02 unless noted) | Pass condition |
|-------|--------------------------------|----------------|
| Guest volume placement | `qm config 300`; `lvs -o lv_name,data_lv,vg_name \| grep vm-300` | every disk line reads `local-lvm:vm-300-disk-N`; **every** LV shows `pve/data` as its pool; zero `local` (root-FS) volumes |
| Boot | `qm status 300 --verbose`; **and** the offline proof of Phase A step 4 (`boot-finished`, `/etc/machine-id`) | `running` **and** the filesystem shows a completed cloud-init run — `qm agent 300 ping` is informational only, it cannot pass on this image |
| Identity | `qm guest exec 300 -- /bin/hostname` **or** offline `debugfs -R "dump /etc/hostname"` | `jol-pilot-hv02-300` — proves it is the right guest, not merely *a* guest |
| Address | `qm guest exec 300 -- ip -4 -o addr show` | exactly `10.40.40.30/24` on the single NIC; no DHCP address |
| Tagged round trip | `qm guest exec 300 -- ping -c3 -W2 10.40.40.1` **while** `timeout 20 tcpdump -eni nic0 -c 200 "vlan 40 and ether src <guest-mac>"` runs on the host | ≥1 reply **and** ≥1 captured frame whose **source MAC is the guest's** — the direction never yet proven by any prior test |
| Router-side corroboration | `ssh mikrotik '/interface bridge host print where vid=40'` **overlapping** the ping window | guest MAC present; entries age in ~5 min, so a query after the burst proves nothing |
| Permitted connectivity | from the guest: `nc -zvw2 10.40.40.1 8007`; `nc -zvw2 10.60.60.1 22`; `nc -zvw2 10.30.30.10 11434` | only what the approved matrix allows; any unexpected reachability is a **STOP**, not a note |
| **Guest WAN egress (added 12:41Z; prediction strengthened 15:19:29Z)** | from the guest: `curl -4 -sS -m 8 -o /dev/null -w '%{http_code}' https://www.google.com/generate_204` | The **host** reaches the internet today (evidence §15b). Read-only router config now says a **guest will too**: `/ip firewall filter` has **no rows**, and two srcnat masquerades exist (`out-interface-list=WAN`, `out-interface=ether1`) with an SVI on `10.40.40.1/24 vlan40` (evidence §25 T3-10). So the expected result is `204`, which is an **ADR-004 segmentation finding**, not a STEP 3 pass — a *refusal* would now be the surprise. Do not "fix" the guest to make this row pass |
| No host squatting | `ip -br addr \| grep -vE 'lo\|vmbr0' \| grep -i inet` | empty |
| Storage health | `dmesg -wH --level=err` during the clone; `lvs -o data_percent,metadata_percent` | no `thin`/`device-mapper`/I/O error lines; pool delta matches allocation |
| Synthetic data only | `qm guest exec 300 -- find / -newer /etc/hostname -type f 2>/dev/null \| head` | only generated files; nothing imported from any repo or dataset |

Record after: assigned VMID, `qm config 300` digest, template VMID + `REV`, image SHA256, thin-pool
`dmsetup status` before/after converted to GiB (chunks × 64 KiB), `lvs` Data%/Meta%, and
`pvesm status -storage local-lvm`.

## Phase D — teardown (this guest is disposable by definition)

```bash
qm shutdown 300 && qm destroy 300 --purge        # 'qm stop' is a power-pull; '--scrub' does not exist here
lvs | grep -c vm-300        # must be 0 — proves no orphan LV survived
dmsetup status pve-data     # must return to the Phase B baseline
```

⚠ **Both verbs corrected at 15:23:34Z (evidence §25 T3-7).** `qm help destroy` on PVE 9.3.1 lists ONLY
`--destroy-unreferenced-disks`, `--purge`, `--skiplock` — **there is no `--scrub`**, so the line previously
written here (`qm destroy 300 --purge --scrub 0`) fails with `unknown option` *after* the guest is already
stopped, leaving an unplanned half-teardown. `qm destroy <vmid> --purge` is the supported form.
`--destroy-unreferenced-disks` is deliberately **not** used: it acts "from all enabled storages", i.e. beyond
the footprint of this change (evidence §25 T3-9). Use `qm shutdown`, not `qm stop`, for anything you may want
in one piece afterwards.

## Rollback

Scope rule applied below: **an undo step may only remove objects this change created.** Anything wider is a
second, unauthorised change.

| Phase | Undo |
|-------|------|
| A | **before** `qm template`: `qm shutdown 9000`; if it will not stop, `qm stop 9000` (documented as a kill), then `qm destroy 9000 --purge` and confirm `lvs \| grep -c vm-9000` = 0. **after** `qm template`: `pvesh delete /nodes/pve-prod-hv02/qemu/9000` — the route the GUI uses, verified present via the metadata-only `pvesh usage /nodes/pve-prod-hv02/qemu/9000`. ⚠ **`qm deltemplate` does not exist in PVE 9.3.1** (`qm help deltemplate` → `ERROR: unknown command 'deltemplate'`), `qm destroy --scrub` does not exist either, and whether plain `qm destroy` accepts a template id is still UNVERIFIED — do not plan the rollback around it. **Also undo the disk footprint, which the reviewed table omitted entirely:** `rm -f /var/lib/vz/template/iso/noble-server-cloudimg-amd64-20261017.img /var/lib/vz/template/iso/SHA256SUMS-20261017{,.gpg,.oneline}` and the `$STATEDIR` copies — those files live on **pve-root** (`/var/lib/vz` resolves to `/`, 84 G), so leaving them behind consumes the filesystem that holds `/etc/pve`. ⚠ **The `20260725` media must SURVIVE every rollback path** — it is the fleet's only copy of the media VMIDs 100–102 were built from, so no undo command here may glob `noble-server-cloudimg-amd64*`. The transient loop device is released with `losetup -d` on every exit path of the boot-proof step and leaves nothing behind. |
| B | `qm shutdown 300 && qm destroy 300 --purge`; confirm `lvs \| grep -c vm-300` = 0. `--ipconfig0`/`--nameserver` are VM-scoped, so there is no host-side residue to undo |
| G-5 fix | `ip link add link vmbr1 name vtest40 type vlan id 40` restores the removed scratch interface — deliberately **not** a desirable rollback; the anti-squat rule is the intended state |

## Stop conditions (hard, per the task)

- `hostname -s` on the session host ≠ `pve-prod-hv02` → abort immediately.
- The guest answers on any segment outside VLAN 40, or reaches a host it is not approved for.
- Any `thin`, `device-mapper`, `buffer I/O error` or `queue_if_no_space` line **in `dmesg`** while
  allocating. ⚠ Do not read this stop condition off `dmsetup status`: a perfectly healthy pool prints its
  configured **error mode** `queue_if_no_space` on every read (measured 13:05:59Z, evidence §16f), so
  grepping that string there is always "hit" and tells you nothing.
- Any volume of VM 300 landing on `local` (the 96 GiB ext4 root) instead of `local-lvm`.
- The pool Data% moving more than the recorded allocation (evidence of unaccounted consumption).

## ⚠ UNVERIFIED — manual check required

- ~~Upstream publisher checksum and image revision~~ — ✅ **CLOSED 2026-12-01T12:40Z** (§Provenance,
  evidence §15c): serial `20260725`, hash matched to the publisher listing over CA-validated TLS.
- **The OpenPGP signature is unverified** — no Ubuntu cloud-image key exists on the node, so `gpg
  --verify` cannot complete (`D2EB44626FDDC30B513D5BB71A5D6C4C7DB87C81`, fingerprint unchecked against
  any second channel). TLS + hash is the control actually relied on. ⚠ **Corrected 15:23:34Z**: the
  detached signature file itself IS available — `releases/24.04/release-20261017/SHA256SUMS.gpg` and
  `noble/current/SHA256SUMS.gpg` both answer **200** once redirects are followed (`-L`). The §Provenance
  note that called it a "302 / 352 B redirect stub" was a probe defect (no `-L`), not a publisher absence.
  v2 fetches and retains it so the proof can be completed later without re-downloading 621 MB.
- **Whether the guest-agent gap is closed is an OPEN DECISION, not a note** (15:22:50Z, evidence §25
  T3-6/T3-10): the ratified image ships no `qemu-guest-agent`, so no `qm agent … ping` or `qm guest exec`
  can ever succeed on a guest built from it. Phase A no longer depends on it; Phase C does. Tracked on #179.
- **The offline boot proof is designed and its tools are proven present, but it has never been executed.**
  `debugfs` 1.47.2, `losetup` 2.41.5 with `-P`, `/dev/loop-control`, `kpartx`, `pvesm path` — all measured on
  the node (15:26:02Z / 15:27:53Z / 15:30:25Z); `kernel.modules_disabled=0`, no `loop` blacklist. That the
  four `debugfs` reads return the expected values on a *real* first boot of this media is ⚠ UNVERIFIED until
  Phase A runs.
- Guest→gateway forwarding on VLAN 40 (never proven in either direction by a real guest datapath).
- **Whether guests on VLAN 40 can reach the internet.** Proven for the host (12:39Z); for a tagged guest the
  **router configuration now predicts YES** (15:19:29Z: no `/ip firewall filter` rows, two srcnat
  masquerades, SVI on `10.40.40.1/24 vlan40`) — but a config read is not a datapath test, so the empirical
  answer is still ⚠ UNVERIFIED, and it is a segmentation decision (ADR-004), not an implementation detail.
- Whether the 14-VM plan's multi-controller segregation risk acceptance has ever been signed —
  placing a *tenant* guest is out of scope until it is; the pilot is tenant-less.
- ~~`qm deltemplate` verb availability in PVE 9.3.1 (rollback path A)~~ — ✅ **ANSWERED 13:04:53Z, and the
  answer was the opposite of the assumption**: `qm help deltemplate` → `ERROR: unknown command`. The
  supported route is `pvesh delete /nodes/pve-prod-hv02/qemu/9000`, proven to exist by
  `pvesh usage /nodes/pve-prod-hv02/qemu/9000` (metadata only, no write). ⚠ Still UNVERIFIED: that this
  call *succeeds* on a template, and whether `qm destroy` accepts a template id — neither can be tested
  without building an object first, so path A of the rollback table carries that risk explicitly.
- ~~**Live** fleet-wide VMID uniqueness of 300–313 / 9000 on prox01 and hv01~~ — ⚠ **still OPEN, but the
  reason changed** (15:16:32Z, evidence §25 T3-4/T3-11(iv)): the claim "prox01 has no pinned host key on this
  workstation" is **stale** — prox01 answers on `22` and `8006`, and its ed25519 host key
  `SHA256:w9StGqGOstSXKSPorgOm5dNgHtGRiCFke16gECopOmM` matches the key already recorded on
  2026-08-30 (`docs/compliance/evidence/execution/p0/prox01-hw-inventory-attempt-20260830-0223.txt`:17), so
  it has not rotated. What is missing is **authentication**, not trust: `Permission denied
  (publickey,password)` from the workstation and from hv02 alike. So the prox01 half of #174's precondition
  is now an **operator console/GUI step**, and hv01 (`10.60.60.20`, `22` and `8006` closed, `No route to
  host`) remains genuinely untestable — **an unavailable node is not an empty node.** No id above 300 may be
  used until both `qm list` outputs are pasted into #174.

## Change History

| Date | Action | Evidence |
|------|--------|----------|
| 2026-12-01 | STEP 3 assessed and held; gates G-1/G-2 FAIL measured, G-5 remediated (stale `vtest40`/`10.40.40.250` deleted and verified), pilot address `10.40.40.30` proven free router-side, VMID block 300–313 allocated; no template, VM or network change created | probes 12:02:13Z / 12:02:56Z / 12:04:03Z; `ssh mikrotik` read-backs; `docs/compliance/evidence/hv02-storage-baseline-20261201.txt` |
| 2026-12-01 | **G-1 FAIL → PASS.** Operator enabled AMD-V/SVM in BIOS at the physical console; node rebooted ≈12:17:39Z. Re-verified read-only: `/dev/kvm` present, `svm` flag set, MSR "disabled by BIOS" message gone, `kvm_amd` loaded. Still nothing created (0 VMs/templates, pool 0 chunks) → STEP 3 **remains HELD** on G-2 (no approved template) + G-3 (ratification) + G-4 (no PBS). Reboot also reverted a runtime-only `bridge vlan` hand edit on `nic0` (vid 1 PVID restored) — recorded, no impact on the tagged pilot | probes 12:26:46Z / 12:27:15Z / 12:27:56Z / 12:28:08Z; evidence §13 |
| 2026-12-01 | **G-3 PARTIAL → PASS.** Allocation ratified by **issue #174** (opened from `.staging/issue-vmid-ratification-20261201.md`, `CHANGELOG.md` row 2026-12-01T12:34:28Z): block 300–313 + template 9000 + `10.40.40.30/24`; advisory blocks 110–119/210–219/310–319 voided as never committed. No runtime object created or changed; STEP 3 **still HELD** on G-2 + G-4 | issue #174; evidence §14 |
| 2026-12-01 | **G-2 split: provenance CLOSED, gate still FAIL.** §Provenance rewritten from "⚠ NOT YET APPROVED" to "✅ VERIFIED" — the on-host image matches the publisher's `releases/24.04/release-20260725/SHA256SUMS` line byte-for-byte (hash **and** `Content-Length`), fetched over CA-validated TLS **from hv02**; revision recorded as serial `20260725`; OpenPGP left explicitly unverified. Two corrections landed here: the recorded **"hv02 has no egress" was FALSE** (IPv4 WAN egress proven, IPv6 absent — probe defect: `-I` = HEAD plus AAAA-first without `-4`), and this runbook's own Phase-A block was parameterised (`BASE`/`REV`) with the **base-revision decision** added (keep `20260725` vs fetch `20261017`, B recommended) and a §0.3 precondition stating that **#174 ratifies the identifier only — an issue must be opened before the first `qm create`**. New Phase C row **Guest WAN egress** turns the egress discovery into a measured gate instead of an assumption, and the gate table was relabelled so G-2 is shown as Phase A's *output*, not its precondition (the old "all five must read PASS before Phase A" was unsatisfiable). Re-verified 12:46:03Z: **0** qemu confs / 0 LXC / 0 vztmpl, so nothing exists yet. Zero runtime mutation; only the self-deleting `/tmp/g2-prov/` was written | `.staging/hv02-g2-provenance.sh`; evidence §15; probes 12:38:01Z–12:46:03Z |
| 2026-12-01 | **G-2 authorised; Phase A corrected against the live CLI.** Base revision **ratified Option B** (`20261017`), §0.3 change record opened as **issue #175** (13:00:09Z), and this runbook's Phase A was rewritten after measuring `qm help importdisk` on the node: the verb is **`qm disk import`**, its documented default lands the volume as an **unused disk**, and **`--target-disk`** is supported — so `--target-disk scsi0` plus a `qm config` read-back of `VOL` replaces the hard-coded `local-lvm:vm-9000-disk-0`, and the blind `sleep 30` became a bounded 120 s agent-poll with an explicit "never convert on ping failure" abort. The agent-poll/`qm stop --force 0`/`qm template` order is unchanged. **Rollback path A was wrong too**: `qm deltemplate` **does not exist** in PVE 9.3.1 (`qm help deltemplate` → unknown command); the supported route is `pvesh delete /nodes/pve-prod-hv02/qemu/9000`, whose existence was proven with the metadata-only `pvesh usage` (that `pvesh usage` answers at all is the reusable technique — `pvesh test` does **not** exist here). Fetch block now names the checksum file `SHA256SUMS-20261017` and refuses to run if the `20260725` media is absent. Status/Ratification/§Base-revision text updated to cite #175. The executor script was then **dry-run on the node at 13:05:59Z over SSH stdin** (no file copied, `--execute` absent): all four of its gates passed and it re-measured `qemu_confs_before=0`, pool `0/5063` chunks, `local` 84 G free, and the `20260725` hash unchanged. **Still zero runtime mutation** — node holds 0 VMs / 0 templates / a 0-chunk pool as of 13:06:00Z | evidence §16; probes 13:03:59Z–13:06:00Z; issue #175 |
| 2026-12-01 | **STEP 3 reconfirmed; Phase A corrected against the ratified image, pilot split out.** Authorisation, node identity, KVM, VMID freedom and `local-lvm` capacity all RE-CONFIRMED (probes 15:16:18Z–15:39:41Z, same boot 12:17:39Z — no new reboot). Six defects measured in the pending executor: **D-0** its §16f dry run (13:05:59Z) pre-dates the file's mtime (13:06:28Z) and pinned no hash, so the reviewed object was unprovable; **D-1** it fetched the *moving* `noble/current` tree while asserting the `20261017` hash; **D-2 (HIGH)** the ratified image ships **no `qemu-guest-agent`** (publisher manifest census: 0 matches, 0 lines containing `qemu`), so its `qm agent 9000 ping` gate could **never** pass — replaced by an offline read-only `debugfs` boot proof that proves strictly more; **D-3** `qm stop` is an immediate kill with **no `--force`** option and `qm destroy --scrub` does not exist, so both the conversion path and the teardown path were wrong; **D-4 (HIGH, security)** `--pubkey /root/.ssh/authorized_keys` is a **symlink to the cluster-wide `/etc/pve/priv/authorized_keys` holding 6 keys incl. one `ssh-rsa`** — executed as reviewed it would have baked every cluster operator key into a template inherited by all 14 guests; **D-5** capacity was logged but never gated, and `/var/lib/vz` resolves to pve-root (the filesystem holding `/etc/pve`). Corrected executor `.staging/hv02-template-phaseA-v2.sh` (sha256 `ead6d266…81c3`, mtime 15:31:22Z, dry-run rc=0 at 15:31:34Z, hashed **before** running so D-0 cannot recur). The `.gpg` "302/352 B redirect stub" line in §Provenance was **my probe defect** — with `-L` all three URLs answer 200 / 833 B and the object is a real armored PGP signature. Fleet VMID policy P-1: prox01 is **up** (22/8006 open, host key unchanged since 2026-08-30) but authenticates nobody, and hv01 is unreachable — **an unavailable node is not an empty node**, so no id above 300 is used yet. Rollback re-derived to include the three new pve-root files while guaranteeing the `20260725` media survives. The synthetic-data pilot (Phases B/C/D) is **not** run under #175: opened as its own held change record **#179**. **Zero runtime mutation — 0 VMs, 0 templates, 0-chunk pool, no config or network change on any host; only `/tmp` scratch on the node, proven deleted at 15:43:13Z** | evidence §25 (T3-1…T3-16); probes 15:16:18Z–15:43:13Z; issue #175 comment 7316345825 (15:41:34Z); issue #179 (15:40:40Z) |
| 2026-12-01 | **Rendering fix only, disclosed because this is another step's record.** Line 49 (gate G-2) held two UNESCAPED pipes inside a table cell (`find … \| wc -l` and `ls … \| wc -l`), which split that row into 7 columns against a 5-column header and garbled the render. Both are now escaped; no content changed. Found by the repo-wide column sweep run during the STEP 2B record landing, not by editing this file for any other reason. | evidence §26 P4-20 and P4-21 of `docs/compliance/evidence/hv02-storage-baseline-20261201.txt`; `CHANGELOG.md` row 2026-12-01T16:54:10Z |
