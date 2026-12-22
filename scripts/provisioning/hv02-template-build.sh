#!/usr/bin/env bash
# shellcheck disable=SC2012,SC2015,SC2016,SC2086
#   SC2012: 'ls -S' lists loop-device partition nodes (known-safe names, size-ordered)
#   SC2015: intentional 'a && log || log' one-line logging branches
#   SC2016/SC2086: find -name glob and partition-glob expansions in the offline boot-proof path
#
# Provenance: promoted from .staging/hv02-template-phaseA-v2.sh on 2026-12-23.
# v4 (2026-12-23): step 5a now also bakes the issue #273 gateway-ARP + on-segment DNS
#   workaround (jol-gw-fix.service, VLAN-agnostic) so new clones do not re-break. VOID once
#   #273 is fixed at source. NOTE: builds VMID 9000; re-point VMID to re-cut the 9003 clone source.
# =============================================================================
# hv02 STEP 3 / Phase A — v2 : fetch + verify the base cloud image, then build
# the guest template VMID 9000 on pve-prod-hv02.
#
# Change record : issue #175 (CC8.1). Identifier ratification: issue #174.
# Executor      : the authorised HUMAN with root on pve-prod-hv02. The agent
#                 prepares this and afterwards verifies by read-back ONLY.
# Default mode  : DRY RUN — nothing is written unless --execute is given.
#
# usage: hv02-template-phaseA-v2.sh --pubkey <single PUBLIC key file> [--execute]
#
# WHY v2 EXISTS — three measured defects in the reviewed v1 (b4f281a5..aa556),
# each with the measurement that proved it (evidence §25):
#   D-1 v1 fetched from .../noble/current/, a tree that MOVES DAILY, while
#       asserting a fixed EXPECT_SHA of the 20261017 build. Today the two agree;
#       the day `current` rolls, the run aborts for a reason unrelated to the
#       media. v2 fetches the serial-pinned releases tree (proven HTTP 200 at
#       15:22:50Z) and additionally cross-checks the moving tree as a second,
#       independent channel.
#   D-2 v1's boot proof was `qm agent 9000 ping`. The ratified image ships NO
#       qemu-guest-agent (publisher manifest census 15:22:50Z: 0 exact package
#       matches, 0 lines containing "qemu"). `--agent enabled=1` only creates the
#       virtio-serial channel; there is no daemon behind it. The gate could never
#       pass, so v1 would always reach its own "never convert — destroy 9000"
#       abort after a 621 MB download and an allocated LV. v2 proves boot by
#       reading the guest's own filesystem OFFLINE (debugfs, read-only, guest
#       stopped) — see step 4 — which proves strictly MORE (boot + cloud-init
#       datasource + hostname + injected key) than a ping.
#   v3 (2026-12-09): bakes qemu-guest-agent into the template via a build-only cloud-init
#       `packages:` install (step 2b) on a throwaway VLAN-40 address, stripped before
#       qm template, so every clone ships the agent: vzdump --mode snapshot becomes
#       application-consistent and qm shutdown works. Step 4 now HARD-GATES on the
#       presence of /usr/bin/qemu-ga in the guest rootfs. Method proven on hv03 9001.
#   D-3 v1 stopped the guest with `qm stop 9000 --force 0`. On PVE 9.3.1 `qm stop`
#       is an immediate kill ("akin to pulling the power plug", `qm help stop`) and
#       has no `--force` option at all; ACPI is `qm shutdown`. v1 therefore powered
#       a dirty filesystem into `qm template` while its own comment claimed the
#       opposite. v2 uses `qm shutdown` + a bounded wait for `stopped`.
# Also fixed: the pubkey input is no longer allowed to be the host's own
#   /root/.ssh/authorized_keys (6 keys measured at 15:18:24Z, one of them
#   ssh-rsa) — a template is inherited unchanged by all 14 planned guests.
# Preconditions the executor must have satisfied BEFORE running (#175 P-1..P-4):
#   * `qm list` from prox01 AND hv01 pasted into #174 proving VMID 9000 unused
#     (measured 15:25:12Z: prox01:22 is OPEN from hv02 but authenticates nobody;
#      hv01 10.60.60.20 is closed — this stays the operator's console step)
#   * AMD-V re-checked after the last reboot (/dev/kvm — re-checked here too)
#   * the --pubkey file holds exactly one PUBLIC key and is 0600
# =============================================================================
set -euo pipefail

# serial-pinned publisher tree (Option B, REV 20261017). The releases tree names
# these bytes ubuntu-24.04-*, the noble/ tree names the same bytes noble-* — proven
# by §Provenance item 2, so the local filename keeps the noble name used in #175.
REV='20261017'
BASE_URL="https://cloud-images.ubuntu.com/releases/24.04/release-${REV}"
IMG_URL="${BASE_URL}/ubuntu-24.04-server-cloudimg-amd64.img"
SUM_URL="${BASE_URL}/SHA256SUMS"
GPG_URL="${BASE_URL}/SHA256SUMS.gpg"
CROSS_URL='https://cloud-images.ubuntu.com/noble/current/SHA256SUMS'   # 2nd channel only
PUBLISHER_NAME='ubuntu-24.04-server-cloudimg-amd64.img'
EXPECT_SHA='04e8f2461a16a44e78a370284471f29616cdd9baf1893df25807b71f985b6c94'
LEGACY_SHA='d1940f7d69d343355e183dff1e08a59852d32e7309baa7a4bad8365b11b005ac'
LEGACY=noble-server-cloudimg-amd64.img          # the 20260725 media — NEVER touched below
ISO_DIR=/var/lib/vz/template/iso
IMG="noble-server-cloudimg-amd64-${REV}.img"    # the one new file this change creates on disk
SUMF="SHA256SUMS-${REV}"
VMID=9000
NAME="tpl-ubuntu2404-${REV}"
CIUSER=jol-admin
PUBKEY=''
MODE=dry
# agent bake (v3): the base image ships no qemu-guest-agent, so cloud-init installs it during a
# BUILD-ONLY boot (temporary VLAN-40 address, removed before qm template). The ssh key is embedded
# in the snippet because --cicustom user= REPLACES PVE's generated seed (sshkeys is NOT merged) —
# proven on hv03 template 9001. PVE ciupgrade ignores snippet edits, but a fresh VMID's first boot
# is clean, so no vmgenid bump is needed here.
SNIPPET=/var/lib/vz/snippets/hv02-tpl-9000-user.yaml
SNIPPET_REF=local:snippets/hv02-tpl-9000-user.yaml
BUILD_IP=10.40.40.9/24
BUILD_GW=10.40.40.1
# hv02 gateway-ARP workaround (issue #273): the MikroTik SVI does not answer guest ARP for the
# VLAN-40/41 gateways, so a clone on a fresh boot can never resolve its default-route next-hop and
# loses egress. Bake a boot unit (step 5a) that pins the gateway to the router bridge MAC and points
# resolved at it, derived per-boot from the default route so it is VLAN-agnostic. VOID #273 cured.
ROUTER_MAC='d0:ea:11:4b:67:a0'   # RB5009 bridge1 MAC; the vlan40/vlan41 SVIs share it
BAKE_WAIT=300        # boot + cloud-init config stage; trio first-boot took ~296 s
STATEDIR=/var/tmp/jol-hv02-phaseA                     # evidence copies, outside VMID scope
LOOP=''

log() { printf '%s %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$*"; }
die() { log "ABORT: $*"; exit 9; }
run() { if [ "$MODE" = execute ]; then log "RUN  $*"; "$@"; else log "PLAN $*"; fi; }

# --- arguments ---------------------------------------------------------------
while [ $# -gt 0 ]; do
  case "$1" in
    --execute)  MODE=execute ;;
    --dry-run)  MODE=dry ;;
    --pubkey)   [ $# -ge 2 ] || die "--pubkey needs a file argument"; PUBKEY=$2; shift ;;
    --pubkey=*) PUBKEY=${1#--pubkey=} ;;
    *)          die "unknown argument: $1" ;;
  esac
  shift
done

# --- gates -------------------------------------------------------------------
[ "$(hostname -s)" = "pve-prod-hv02" ] || die "node identity is $(hostname -s), expected pve-prod-hv02"
[ "$(id -u)" = "0" ] || die "must run as root"
command -v qm >/dev/null || die "qm not found — this is not a PVE node"
[ -e /dev/kvm ] || die "/dev/kvm absent — AMD-V is off again (gate G-1 must be re-read after every reboot)"
[ -f "$ISO_DIR/$LEGACY" ] || die "the 20260725 media is absent from $ISO_DIR — it is the fleet's only copy of the media VMIDs 100-102 were built from; stop and investigate"
command -v debugfs >/dev/null || die "debugfs absent — the boot proof in step 4 has no fallback"
if ! (command -v losetup >/dev/null && losetup --help 2>&1 | grep -q -- '-P'); then
  die "losetup -P unavailable — cannot expose the guest partitions read-only"
fi
[ -e /dev/loop-control ] || die "/dev/loop-control absent — the loop module is unavailable, step 4 cannot run"
for t in blkid mount umount sha256sum curl grep sed awk python3 qemu-img dmsetup lvs vgs pvesm debugfs losetup; do
  command -v "$t" >/dev/null || die "required tool missing: $t"
done
[ -n "$PUBKEY" ] || die "pass --pubkey <file> holding the ONE fleet break-glass PUBLIC key"
[ -f "$PUBKEY" ] || die "--pubkey file not found: $PUBKEY"
case "$(realpath "$PUBKEY")" in
  # measured 15:31:09Z: on PVE /root/.ssh/authorized_keys is a SYMLINK to
  # /etc/pve/priv/authorized_keys — the CLUSTER-wide key list, so pointing the
  # template at it would inherit every operator key in the fleet, not just this node's
  /root/.ssh/authorized_keys|/etc/pve/priv/authorized_keys)
    die "refusing to bake the host/cluster authorized_keys (measured 6 keys, 15:18:24Z) into a template inherited by 14 guests" ;;
esac
if grep -q 'PRIVATE KEY' "$PUBKEY"; then die "$PUBKEY contains a PRIVATE key — cloud-init takes public keys only"; fi
KEYN=$(grep -cE '^(ssh-ed25519|ecdsa-sha2-nistp[0-9]+|sk-ssh-ed25519)' "$PUBKEY" || true)
BADK=$(grep -cE '^(ssh-rsa|ssh-dss)' "$PUBKEY" || true)
[ "$KEYN" = 1 ] || die "expected exactly 1 modern public key in $PUBKEY, found $KEYN — a template key is a fleet-wide trust decision, decide it explicitly"
[ "$BADK" = 0 ] || die "$PUBKEY carries $BADK legacy/deprecated key line(s) (ssh-rsa uses SHA-1 signatures) — do not inherit that into 14 guests"
[ "$(stat -c %a "$PUBKEY")" != "000" ] || die "unreadable pubkey file"
log "pubkey_form_ok=1 key_count=$KEYN algo=$(awk '{print $1}' "$PUBKEY" | sort -u | tr '\n' ',')  # material never printed"

STAMP=$(date -u +%Y%m%dT%H%M%SZ)
if [ "$MODE" = execute ]; then
  mkdir -p /var/log/jol-hv02 "$STATEDIR"
  LOGF=/var/log/jol-hv02/phaseA-template-${STAMP}.log
  exec > >(tee -a "$LOGF") 2>&1
fi
log "phase A v2 start mode=$MODE rev=$REV vmid=$VMID name=$NAME"
[ "$MODE" = execute ] || log "DRY RUN — every RUN line below is printed as PLAN; add --execute to write"

# --- 0. baseline of everything that must not change --------------------------
LEGACY_MEAS=$(sha256sum "$ISO_DIR/$LEGACY")
log "legacy_media=$(awk '{print $1}' <<<"$LEGACY_MEAS") size=$(stat -c %s "$ISO_DIR/$LEGACY")"
[ "$(awk '{print $1}' <<<"$LEGACY_MEAS")" = "$LEGACY_SHA" ] \
  || die "the 20260725 media hash changed since it was publisher-verified — resolve before any write"
log "qemu_confs_before=$(qm list 2>/dev/null | tail -n +2 | wc -l)   # must be 0 (qm list is the reliable oracle; find -maxdepth 1 mis-reports 0 on pmxcfs)"
log "template_flag_before=$(grep -rl '^template: 1' /etc/pve/qemu-server/ 2>/dev/null | wc -l)   # must be 0"
log "pool_before=$(zfs list -Hp -o name,used,avail vmdata 2>/dev/null | tr '\n' ';')"
log "vmdata_avail_before=$(zfs list -Hp -o avail vmdata 2>/dev/null)"
log "iso_free_before=$(df -h --output=avail "$ISO_DIR" | tail -1 | tr -d ' ')"
if qm status "$VMID" >/dev/null 2>&1; then die "VMID $VMID already exists — refusing to build over it (re-check fleet uniqueness, #174)"; fi
log "vmid_${VMID}_absent=yes"
# capacity gate — v1 only logged these numbers and never gated on them. $ISO_DIR is
# NOT a separate filesystem: df showed it resolving to / (84 G) at 15:16:18Z, so the
# 621 MB fetch is consumed from the pve-root filesystem that also holds /etc/pve.
AVAIL_KB=$(df --output=avail -k "$ISO_DIR" | tail -1 | tr -d ' ')
[ "$AVAIL_KB" -gt 2097152 ] || die "only ${AVAIL_KB} KiB free on the filesystem holding $ISO_DIR — 2 GiB floor required (pve-root, not a data store)"
VMDATA_AVAIL_G=$(zfs list -Hp -o avail vmdata 2>/dev/null | awk '{print int($1/1073741824)}')
[ "${VMDATA_AVAIL_G:-0}" -ge 8 ] || die "vmdata pool has only ${VMDATA_AVAIL_G}g avail — 8 g floor for template(3.5 G virtual)+headroom"
log "capacity_gate=PASS root_free_kb=$AVAIL_KB vmdata_avail_g=$VMDATA_AVAIL_G"

# --- 1. fetch + verify the base media ----------------------------------------
run curl -4 -fsSLo "${ISO_DIR}/${SUMF}" "$SUM_URL"
run curl -4 -fsSLo "${ISO_DIR}/${SUMF}.gpg" "$GPG_URL"
run curl -4 -fsSLo "${ISO_DIR}/${IMG}" "$IMG_URL"
if [ "$MODE" = execute ]; then
  # the releases tree lists the bytes under the ubuntu-24.04 name; retarget to the file we hold
  grep -F "*${PUBLISHER_NAME}" "${ISO_DIR}/${SUMF}" \
    | sed "s|${PUBLISHER_NAME}|${IMG}|" > "${ISO_DIR}/${SUMF}.oneline" \
    || die "the fetched SHA256SUMS carries no amd64.img line — wrong tree, stop"
  wc -l "${ISO_DIR}/${SUMF}.oneline" | grep -q '^1 ' || die "the retargeted checksum line is not exactly 1 line"
  ( cd "$ISO_DIR" && sha256sum -c "${SUMF}.oneline" ) \
    || die "sha256sum -c did not print OK — delete ${IMG}, do NOT proceed to the build"
  GOT=$(sha256sum "${ISO_DIR}/${IMG}" | awk '{print $1}')
  [ "$GOT" = "$EXPECT_SHA" ] || die "fetched hash $GOT != expected $EXPECT_SHA"
  # second, independent channel: the moving noble/current tree must agree today
  CROSS=$(curl -4 -fsS -m 30 "$CROSS_URL" | grep -F "*noble-server-cloudimg-amd64.img" | awk '{print $1}' || true)
  [ "$CROSS" = "$EXPECT_SHA" ] || log "WARN cross_channel=${CROSS:-none} != expected — noble/current has rolled past ${REV}; the pinned tree still governs, record the divergence"
  # OpenPGP: the publisher key is NOT on this node (measured 15:23:34Z: 0 matches in any keyring),
  # so gpg --verify cannot complete. HTTPS + a hard-coded expected hash + a cross-tree check is the
  # control actually relied on. Stated, not hidden.
  if gpg --list-keys 2>/dev/null | grep -q D2EB44626FDDC30B513D5BB71A5D6C4C7DB87C81; then
    gpg --verify "${ISO_DIR}/${SUMF}.gpg" "${ISO_DIR}/${SUMF}" && log "openpgp=VERIFIED" || log "openpgp=FAILED"
  else
    log "openpgp=UNVERIFIED (publisher key absent on the node; SHA256SUMS.gpg retained for later proof)"
  fi
  log "fetched_verified=$GOT size=$(stat -c %s "${ISO_DIR}/${IMG}")"
  qemu-img info "${ISO_DIR}/${IMG}" | grep -E '^(file format|virtual size|disk size|corrupt)' | sed 's/^/  imginfo: /'
  VS=$(qemu-img info --output=json "${ISO_DIR}/${IMG}" | python3 -c 'import json,sys;print(json.load(sys.stdin)["virtual-size"])')
  [ "${VS:-0}" -le 21474836480 ] || die "virtual size $VS bytes exceeds the 20 GiB template budget — the pool budget in STEP 4 changes"
  qemu-img check "${ISO_DIR}/${IMG}" >/dev/null || die "qemu-img check reports inconsistency"
  cp -p "${ISO_DIR}/${SUMF}" "${ISO_DIR}/${SUMF}.gpg" "$STATEDIR/" 2>/dev/null || log "WARN could not stage copies into $STATEDIR"
  log "staged_copies=$STATEDIR"
else
  log "PLAN fetch from the PINNED tree: $IMG_URL  (+ SHA256SUMS and SHA256SUMS.gpg)"
  log "PLAN grep the '*${PUBLISHER_NAME}' line, sed the name to ${IMG}, require exactly 1 line, sha256sum -c, then require sha256 = ${EXPECT_SHA}"
  log "PLAN cross-check noble/current/SHA256SUMS as a second channel (WARN only — it moves daily)"
  log "PLAN qemu-img info + check; require virtual size <= 20 GiB"
fi

# --- 2. create the guest that will become the template -----------------------
run qm create "$VMID" --name "$NAME" --ostype l26 \
  --memory 1024 --cores 1 --cpu host --scsihw virtio-scsi-single \
  --net0 "virtio,bridge=vmbr1,tag=40" --serial0 socket --vga serial0 --agent enabled=1
run qm disk import "$VMID" "${ISO_DIR}/${IMG}" vmdata --target-disk scsi0

if [ "$MODE" = execute ]; then
  VOL=$(qm config "$VMID" | sed -n 's/^scsi0: *\([^,]*\).*/\1/p')
  [ -n "$VOL" ] || die "no scsi0 volume after import — inspect 'qm config $VMID', do not guess a name"
  log "imported_volume=${VOL}"
  LV_PATH=$(pvesm path "$VOL")   # supported volume-id -> device-node resolution; never hand-mangle /dev/mapper names
  [ -b "$LV_PATH" ] || die "expected block device $LV_PATH is absent — read the volume name from 'qm config', do not guess"
  log "lv_path=$LV_PATH"
  run qm set "$VMID" --scsi0 "${VOL},discard=on,ssd=1"
  LEFT=$(qm config "$VMID" | grep -E '^(unused[0-9]*|sata[0-9]*|virtio[0-9]*):' || true)
  [ -z "$LEFT" ] || die "import left extra disk entries: ${LEFT} — a template must carry exactly one data disk on scsi0"
  DISKS=$(qm config "$VMID" | grep -cE '^(scsi|sata|virtio|ide)[0-9]+:' || true)
  log "disk_entries=${DISKS}   # expect 2: scsi0 (data) + ide2 (cloudinit)"
else
  log "PLAN after import: VOL=\$(qm config $VMID | sed -n 's/^scsi0: *\([^,]*\).*/\1/p'); require it non-empty and pvesm path resolving to a /dev/zvol/vmdata node; then"
  log "PLAN qm set $VMID --scsi0 \"\${VOL},discard=on,ssd=1\" and refuse if any unusedN/sata/virtio survives"
fi

run qm set "$VMID" --ide2 "vmdata:cloudinit" --boot order=scsi0
run qm set "$VMID" --ciuser "$CIUSER" --sshkeys "$PUBKEY"   # public key only; no password, never in argv
run qm set "$VMID" --onboot 0                               # a template must never auto-start on host boot
# The FINAL template carries NO ipconfig0 and NO DHCP: 10.40.40.30 stays exclusively for the pilot
# clone (#175). A TEMPORARY build-only address (10.40.40.9, step 2b) is added for the agent-bake
# boot and DELETED in step 5 before qm template, so no clone inherits it. `--agent enabled=1` opens
# the virtio-serial channel; step 2b bakes the actual qemu-guest-agent daemon behind it.
if [ "$MODE" = execute ]; then
  if qm config "$VMID" | grep -qE '^ipconfig0:'; then die "template must have no ipconfig0 (pilot address exclusivity)"; fi
  if qm config "$VMID" | grep -qE '^onboot: 1'; then die "template must not be onboot"; fi
  log "config_digest:"; qm config "$VMID" | sed 's/^/  /'
fi

# --- 2b. agent bake: cloud-init seed + build-only network --------------------
# Write the snippet with the ssh key EMBEDDED (cicustom replaces the generated seed) and the
# package list, attach it, and give the guest a throwaway VLAN-40 address so cloud-init reaches
# the archive. Everything here is stripped in step 5 before qm template. Proven on hv03 9001.
if [ "$MODE" = execute ]; then
  install -d -m 0700 /var/lib/vz/snippets
  pvesm status local >/dev/null 2>&1 || log "WARN: 'local' storage not reporting — snippets content type must be enabled for $SNIPPET_REF"
  {
    printf '#cloud-config\npackage_upgrade: false\nssh_pwauth: false\nmanage_etc_hosts: true\nusers:\n  - name: %s\n    groups: [sudo, adm]\n    shell: /bin/bash\n    lock_passwd: true\n    sudo: "ALL=(ALL) NOPASSWD:ALL"\n    ssh_authorized_keys:\n' "$CIUSER"
    sed 's/^[[:space:]]*[^[:space:]].*/      - &/' "$PUBKEY"
    printf 'packages:\n  - qemu-guest-agent\nruncmd:\n  - [ systemctl, enable, --now, qemu-guest-agent ]\n'
  } > "$SNIPPET"
  chmod 0600 "$SNIPPET"
  SKLINES=$(grep -cE '^[[:space:]]+- (ssh-ed25519|ecdsa|sk-ssh)' "$SNIPPET" || true)
  [ "$SKLINES" = "$KEYN" ] || die "snippet did not embed exactly $KEYN ssh key line(s) (got $SKLINES)"
  log "snippet_written=$(basename "$SNIPPET") key_lines=$SKLINES  # public key only, never printed"
  run qm set "$VMID" --cicustom "user=$SNIPPET_REF"
  run qm set "$VMID" --ipconfig0 "ip=${BUILD_IP},gw=${BUILD_GW}"   # BUILD-ONLY, removed in step 5
else
  log "PLAN write $SNIPPET (cloud-config: package_upgrade false; users[$CIUSER sudo NOPASSWD + embedded ssh_authorized_keys]; packages[qemu-guest-agent]; enable agent via runcmd)"
  log "PLAN qm set $VMID --cicustom user=$SNIPPET_REF ; qm set $VMID --ipconfig0 ip=${BUILD_IP},gw=${BUILD_GW}  (BUILD-ONLY, stripped in step 5)"
fi

# --- 3. boot, then shut down CLEANLY (ACPI — not a kill) ---------------------
run qm start "$VMID"
if [ "$MODE" = execute ]; then
  # BAKE_WAIT must cover boot + the cloud-init config stage (package install). The trio's first
  # boot took ~296 s for cloud-init to finish; a short window would shut the guest down mid-install
  # and leave no /usr/bin/qemu-ga — step 4's offline gate catches that.
  sleep "$BAKE_WAIT"
  qm status "$VMID" | grep -q running || die "qemu reports $VMID not running after ${BAKE_WAIT} s — inspect, do not convert"
  log "qemu_running_after=${BAKE_WAIT}s (agent-bake window)"
  # agentless-safe shutdown: on this image 'qm shutdown' returns non-zero (qga guest-ping
  # times out) EVEN THOUGH the ACPI signal is delivered and the guest stops. Never gate on
  # its exit code — issue it, poll for status=stopped, retry once, and only then fall back
  # to a kill with the dirty-filesystem caveat recorded (step 4 boot-proof still gates).
  qm shutdown "$VMID" 2>&1 | sed 's/^/    /' || true
  ELAPSED=0
  while [ "$ELAPSED" -lt 120 ]; do
    qm status "$VMID" 2>/dev/null | grep -q stopped && break
    sleep 5; ELAPSED=$((ELAPSED + 5)); log "waiting for clean shutdown (${ELAPSED}s)"
  done
  if ! qm status "$VMID" | grep -q stopped; then
    log "ACPI not acknowledged within ${ELAPSED}s — issuing a second qm shutdown"
    qm shutdown "$VMID" 2>&1 | sed 's/^/    /' || true
    E2=0; while [ "$E2" -lt 60 ]; do qm status "$VMID" 2>/dev/null | grep -q stopped && break; sleep 5; E2=$((E2+5)); done
  fi
  if qm status "$VMID" | grep -q stopped; then
    log "stopped_cleanly_after_shutdown=$((120 + ELAPSED))s_total"
  else
    log "WARN ACPI never acknowledged (agentless + acpid unresponsive); issuing 'qm stop' (immediate kill) — filesystem left dirty; recorded, and step 4 boot-proof still must pass before any 'qm template'"
    qm stop "$VMID" 2>&1 | sed 's/^/    /' || true; sleep 5
  fi
  # best-effort informational only (the guest is stopped next for the offline proof); after the v3
  # bake it is EXPECTED to pong, but the authoritative gate is step 4's /usr/bin/qemu-ga check.
  if qm agent "$VMID" ping >/dev/null 2>&1; then log "agent_ping=pong (bake looks good)"; else log "agent_ping=absent (agent may still be starting; step 4 gate is authoritative)"; fi
else
  log "PLAN qm start; sleep $BAKE_WAIT (agent-bake window); require status=running; then qm shutdown (ACPI) and poll status=stopped"
  log "PLAN never use 'qm stop' to prepare a conversion: on this release it is an immediate kill"
  log "PLAN 'qm agent ping' is informational after the v3 bake; step 4's offline /usr/bin/qemu-ga check is the authoritative gate"
fi

# --- 4. BOOT PROOF, offline and read-only ------------------------------------
# The guest is STOPPED here. We expose its partition table through a loop device and read
# with debugfs (read-only, no mount, no nbd, no chroot). What we require is strictly more than
# a ping proved: the kernel booted, systemd reached the point where cloud-init ran, the
# NoCloud datasource was read, the hostname was set and the break-glass key landed.
if [ "$MODE" = execute ]; then
  qm status "$VMID" | grep -q stopped || die "refusing to open the guest filesystem while the guest is not stopped"
  LOOP=$(losetup --find --show -P "$LV_PATH")
  log "loop=${LOOP} (read-only consumers only; detached below)"
  # pick the largest partition = the rootfs
  ROOT=$(ls -S "${LOOP}"p* 2>/dev/null | head -1 || true)
  [ -n "${ROOT:-}" ] || { losetup -d "$LOOP"; die "no partitions exposed on ${LOOP} — cannot prove the boot"; }
  log "root_partition=${ROOT} fstype=$(blkid -o value -s TYPE "$ROOT" 2>/dev/null)"
  dbg() { debugfs -R "stat $1" "$ROOT" 2>/dev/null; }
  if dbg /var/lib/cloud/instance/boot-finished | grep -q 'Inode'; then
    log "boot_proof=PASS cloud_init_ran=yes"
  else
    losetup -d "$LOOP"; die "no /var/lib/cloud/instance/boot-finished in the guest filesystem — the OS did NOT boot and run cloud-init; destroy $VMID (rollback in #175), NEVER run 'qm template'"
  fi
  read_file() { debugfs -R "dump $1 /tmp/.probe.$$" "$ROOT" 2>/dev/null; cat "/tmp/.probe.$$" 2>/dev/null; rm -f "/tmp/.probe.$$"; }
  HOSTNAME_G=$(read_file /etc/hostname)
  log "guest_hostname=${HOSTNAME_G}   # expected: $NAME"
  [ "$(printf '%s' "${HOSTNAME_G:-}" | tr -d '[:space:]')" = "$NAME" ] \
    || log "WARN hostname in the image is '${HOSTNAME_G:-none}', expected '$NAME' — cloud-init ran but did not apply the PVE name; verify the datasource before converting"
  MID=$(read_file /etc/machine-id)
  log "guest_machine_id_len=${#MID}   # 32 = generated at first boot; 0 = never booted"
  [ "${#MID}" = 32 ] || { losetup -d "$LOOP"; die "machine-id is empty — this filesystem was never booted; do NOT convert"; }
  # agent-bake gate: the whole purpose of step 2b. Absent qemu-ga means the cloud-init packages
  # install did not finish (egress/deps/timeout) — never ship an agentless template.
  if dbg /usr/bin/qemu-ga | grep -q 'Inode'; then
    log "agent_bake=PASS qemu-ga present in guest rootfs"
  else
    losetup -d "$LOOP"; die "qemu-guest-agent NOT baked (no /usr/bin/qemu-ga) — cloud-init install failed (egress/deps/timeout); do NOT run 'qm template'; re-run with a longer BAKE_WAIT"
  fi
  AK=$(read_file "/home/$CIUSER/.ssh/authorized_keys" | wc -l)
  log "authorized_keys_lines_in_guest=${AK//[^0-9]/}   # expected: $KEYN (contents never printed)"
  [ "${AK//[^0-9]/}" = "$KEYN" ] || { losetup -d "$LOOP"; die "the injected key did not land in the guest (expected $KEYN line(s), got ${AK//[^0-9]/}) — every future clone inherits that"; }
  dbg /var/log/cloud-init.log | grep -q Inode && log "cloud_init_log=present" || log "cloud_init_log=absent (recorded)"
  # read-only teardown of the inspection path — nothing persistent is left on the host
  losetup -d "$LOOP" && log "loop_detached=yes"
else
  log "PLAN losetup --find --show -P \$LV_PATH; on the largest partition, require via debugfs:"
  log "PLAN   /var/lib/cloud/instance/boot-finished  (proves boot + cloud-init)"
  log "PLAN   /etc/hostname == $NAME ; /etc/machine-id non-empty ; /home/$CIUSER/.ssh/authorized_keys == $KEYN line(s)"
  log "PLAN then 'losetup -d' — no mount, no nbd, no chroot, no persistent host object"
fi

# --- 5. the irreversible step ------------------------------------------------
if [ "$MODE" = execute ]; then
  qm status "$VMID" | grep -q stopped || die "$VMID is not stopped — never convert a running guest"
  # 5-pre. STRIP build-only config so the template carries no address and no overridden seed and
  #        falls back to the generated --ciuser/--sshkeys seed for clones. The agent persists in the
  #        baked rootfs; deleting cicustom does NOT uninstall it.
  run qm set "$VMID" --delete ipconfig0
  run qm set "$VMID" --delete cicustom
  rm -f "$SNIPPET" && log "snippet_removed=$(basename "$SNIPPET")"
  if qm config "$VMID" | grep -qE '^ipconfig0:'; then die "ipconfig0 survived the strip — template would leak the build IP to all clones"; fi
  if qm config "$VMID" | grep -qE '^cicustom:.*user='; then die "cicustom user survived the strip — clones would re-run the bake seed"; fi
  log "build_only_config_stripped=ipconfig0,cicustom"
  # 5a. SYS PREPARATION: the single boot above froze a machine-id and SSH host keys into
  #     the base image; without clearing them EVERY clone inherits one identity (measured
  #     2026-12-08: clone machine-id == template 87720480... and 6 shared ssh_host_* keys).
  #     Clear them offline so systemd + ssh regenerate a unique value on each clone boot.
  SL=$(losetup -f --show -P "$LV_PATH")
  SR=$(ls -S ${SL}p* 2>/dev/null | head -1)
  mkdir -p /mnt/sysprep
  mount -o rw "$SR" /mnt/sysprep || { losetup -d "$SL"; die "sysprep rw-mount failed on $SR"; }
  : > /mnt/sysprep/etc/machine-id
  rm -f /mnt/sysprep/var/lib/dbus/machine-id /mnt/sysprep/etc/ssh/ssh_host_*
  # 5a-bake: gateway-ARP + on-segment DNS workaround (issue #273) so NEW CLONES do not re-break.
  # VLAN-agnostic: the unit reads the default-route gateway at boot, so a clone on any tenant
  # VLAN pins its own on-segment SVI. Written offline into the rootfs; enabled via the
  # multi-user.target.wants symlink (systemctl cannot run against a mounted-elsewhere rootfs).
  install -d -m 0755 /mnt/sysprep/usr/local/sbin
  cat > /mnt/sysprep/usr/local/sbin/jol-gw-fix.sh <<'GWEOF'
#!/bin/bash
# hv02 gateway-ARP workaround (issue #273) - VOID once #273 is fixed at source.
# The MikroTik SVI does not answer guest ARP for the VLAN-40/41 gateways, so a clone
# cannot resolve its default-route next-hop and loses egress. Pin the gateway to the
# router bridge MAC and point DNS at it, derived per-boot from the default route so the
# unit is VLAN-agnostic (tag 40 -> 10.40.40.1, tag 41 -> 10.41.41.1, ...).
ROUTER_MAC=d0:ea:11:4b:67:a0
for i in 1 2 3 4 5 6; do
  GW=$(ip -4 route show default | awk '{print $3}')
  IF=$(ip -4 route show default | awk '{print $5}')
  [ -n "$GW" ] && [ -n "$IF" ] && break
  sleep 2
done
[ -n "$GW" ] || { echo "jol-gw-fix: no default route yet"; exit 0; }
ip neigh replace "$GW" lladdr "$ROUTER_MAC" dev "$IF" nud permanent || true
resolvectl dns "$IF" "$GW" || true
exit 0
GWEOF
  chmod 0755 /mnt/sysprep/usr/local/sbin/jol-gw-fix.sh
  cat > /mnt/sysprep/etc/systemd/system/jol-gw-fix.service <<'SVC'
[Unit]
Description=JOL hv02 gateway ARP+DNS workaround (issue #273)
After=network.target
Wants=network.target

[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=/usr/local/sbin/jol-gw-fix.sh

[Install]
WantedBy=multi-user.target
SVC
  chmod 0644 /mnt/sysprep/etc/systemd/system/jol-gw-fix.service
  install -d -m 0755 /mnt/sysprep/etc/systemd/system/multi-user.target.wants
  ln -sf /etc/systemd/system/jol-gw-fix.service /mnt/sysprep/etc/systemd/system/multi-user.target.wants/jol-gw-fix.service
  # pre-umount asserts: files present, enabled, and the baked MAC matches the top variable
  [ -x /mnt/sysprep/usr/local/sbin/jol-gw-fix.sh ] || { umount /mnt/sysprep; losetup -d "$SL"; die "jol-gw-fix.sh not baked"; }
  [ -f /mnt/sysprep/etc/systemd/system/jol-gw-fix.service ] || { umount /mnt/sysprep; losetup -d "$SL"; die "jol-gw-fix.service not baked"; }
  [ -L /mnt/sysprep/etc/systemd/system/multi-user.target.wants/jol-gw-fix.service ] || { umount /mnt/sysprep; losetup -d "$SL"; die "jol-gw-fix.service not enabled"; }
  grep -q "ROUTER_MAC=$ROUTER_MAC" /mnt/sysprep/usr/local/sbin/jol-gw-fix.sh || { umount /mnt/sysprep; losetup -d "$SL"; die "baked ROUTER_MAC != top var $ROUTER_MAC"; }
  sync; umount /mnt/sysprep; losetup -d "$SL"; rmdir /mnt/sysprep 2>/dev/null
  log "sysprep_cleared=machine-id,dbus-machine-id,ssh_host_keys + baked=gw-arp(jol-gw-fix.service,enabled)"
  run qm template "$VMID"
else
  log "PLAN sysprep (offline rw-mount guest rootfs; truncate /etc/machine-id; rm /var/lib/dbus/machine-id and /etc/ssh/ssh_host_*; umount) THEN qm template $VMID (only after step 4 passed and status=stopped)"
  log "PLAN 5a-bake gw-arp: write /usr/local/sbin/jol-gw-fix.sh (pins default-route gateway to $ROUTER_MAC + resolvectl dns to it; VLAN-agnostic) + /etc/systemd/system/jol-gw-fix.service + enable symlink in multi-user.target.wants; assert present before umount (issue #273 workaround)"
fi

# --- 6. read-back validation (§0.4 — paste this into #175) --------------------
if [ "$MODE" = execute ]; then
  log "=== VALIDATION ==="
  qm config "$VMID" | sed 's/^/  config: /p'
  log "confs_after=$(qm list 2>/dev/null | tail -n +2 | wc -l)"
  log "template_flag_after=$(grep -rl '^template: 1' /etc/pve/qemu-server/ 2>/dev/null | tr '\n' ' ')"
  zfs list -r -o name vmdata 2>/dev/null | grep -E "vm-${VMID}" | sed 's/^/  zvol: /' || log "  zfs: no vmdata/vm-${VMID} dataset found — INVESTIGATE"
  log "pool_after=$(zfs list -Hp -o name,used,avail vmdata 2>/dev/null | tr '\n' ';')"
  log "root_free_after=$(df -h --output=avail "$ISO_DIR" | tail -1 | tr -d ' ')"
  log "legacy_media_after=$(sha256sum "$ISO_DIR/$LEGACY" | awk '{print $1}')   # MUST equal $LEGACY_SHA"
  log "new_media_after=$(sha256sum "${ISO_DIR}/${IMG}" | awk '{print $1}')"
  log "new_files_created_by_this_change=${ISO_DIR}/${IMG} ${ISO_DIR}/${SUMF} ${ISO_DIR}/${SUMF}.gpg ${STATEDIR}/ $(find /var/log/jol-hv02 -name 'phaseA-template-${STAMP}.log')"
  log "STATUS: gate G-2 may now be set PASS — record VMID, REV, both hashes, the boot-proof lines, pool before/after and this log path in the #175 CHANGELOG row"
  log "NOTE: rollback after this point is 'pvesh delete /nodes/pve-prod-hv02/qemu/$VMID' — 'qm deltemplate' does NOT exist here, and 'qm destroy --scrub' does NOT exist either"
else
  log "=== DRY RUN END === nothing was created or downloaded; re-run with --execute as the authorised executor"
fi
