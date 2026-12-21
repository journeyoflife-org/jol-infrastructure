#!/usr/bin/env bash
# =============================================================================
# hv02-health-check.sh — pve-prod-hv01/hv02 sibling watchdog for pve-prod-hv02
#                        (run daily; also pulled by fleet-health-pull.sh)
#
# Purpose: close the STEP 4 alerting gate on hv02, which had ZERO monitoring or
# alerting of any kind when measured 2026-12-01T13:50-13:55Z (evidence §20):
# prometheus-node-exporter unit not-found, nothing on :9100, no /etc/pve/jobs.cfg,
# no notification config anywhere under /etc/pve, PVE/API2/Notification.pm ABSENT
# so /cluster/notification* returns "no such resource".
#
# It implements the four alert classes STEP 4 requires, re-expressed for the
# storage stack this node ACTUALLY runs:
#   class 1 thin-pool DATA     -> ZFS pool capacity percentage
#   class 2 thin-pool METADATA -> loss of redundancy (a vdev leaves ONLINE). On a
#                                 mirror that is the event which turns one disk
#                                 failure into node loss, i.e. the real analogue
#                                 of a thin pool entering error mode
#   class 3 GROWTH rate        -> dataset used-bytes slope + days-to-full
#   class 4 BACKUP FAILURE     -> unchanged (vzdump task history)
# plus the posture assertions that make those alerts meaningful on this node.
#
# ⚠ REWRITTEN 2026-12-06 for ZFS (issue #181 follow-up). Gates 1-3 previously
# queried the LVM thin pool `pve/data` and VG `pve`, which ceased to exist when
# the node was reinstalled onto `rpool` (RAID1 mirror over 2x124 GB SSD) +
# `vmdata` (ADATA NVMe); `pvs` now returns nothing at all. Installing the LVM
# version on the ZFS node would have emitted a PERMANENT false CRITICAL ("thin
# pool returned no percent") — design note A's failure class — which is why
# tests/test-hv02-alert-rules.sh is part of the same change. Every parser below
# was validated against live output on the node at 2026-12-06T18:5xZ.
#
# Install (AGENTS.md §0.3 — executed 2026-12-06T19:13Z, sha256 6ec6e33a4638… == repo,
# 750 root:root, /etc/cron.d/jol-hv02-health `30 6 * * *`, pre-change copy in
# /root/prechange-20261206T191317Z/):
#   install -m 750 -o root -g root hv02-health-check.sh /usr/local/bin/jol-hv02-health-check.sh
#   register "hv02|/usr/local/bin/jol-hv02-health-check.sh" in fleet-health-pull.sh TARGETS
#   ⚠ WITHOUT `sudo`, unlike the pve/pbs01 entries: `command -v sudo` on this node
#   returns nothing (measured 2026-12-06), so a sudo-prefixed remote command exits
#   127 with no completion marker and the pull reports a permanent false
#   "gate coverage UNVERIFIED". The SSH alias logs in as root, so sudo is not needed.
#
# Re-deployed 2026-12-06T21:4xZ after the `umask 077` line below was added; the
# pre-existing 644 logs/state files were chmod 600 in the same change (umask only
# affects creation, so it cannot repair files that already exist).
#
# Design carried over from hv01-health-check.sh (its lessons are load-bearing):
#   A. Explicit PATH — /etc/cron.d defaults to /usr/bin:/bin and lvs/qm/pvesh live
#      in /usr/sbin; an empty probe once produced 249 false "VM is " CRITICALs.
#   B. A missing binary or a FAILED query is reported as UNVERIFIED ("probe
#      unavailable"), never as a storage/backup finding.
#   C. The vzdump outcome uses the NODE-scoped task endpoint. The cluster endpoint
#      accepts neither --typefilter nor --limit and returns always-empty, which
#      silently disabled hv01's backup-failure gate for weeks.
#   D. Alert records are `[<ts>] CRITICAL: <text>` — the contract
#      fleet-health-pull.sh counts. Off-host copy lives in the workstation's
#      pull.log; this node has NO second storage volume in service
#      (`hdd-backup` still does not exist; `/dev/sdc` is a bare device), so
#      nothing here writes its own evidence onto the device it is monitoring
#      beyond /var/log on the root fs.
#   E. Every gate is read-only. This script never starts, stops, clones, extends
#      or deletes anything.
#
# Exit: 0 = all gates pass, 1 = at least one alert (cron mail is meaningful).
# =============================================================================
set -uo pipefail

# Logs and state files are created 600, not the cron default 644. The parent
# directories are already 700 (below), so this is defence in depth rather than a
# live exposure - but the 700 mode is a property of THIS script's mkdir, and a
# future edit or a distro tmpfiles rule could widen it, at which point 644 logs
# naming pools, datasets and device serials would become world-readable.
# Measured 2026-12-06 before this line existed: /var/log/jol-hv02/*-health.log
# and /var/lib/jol-hv02/growth-* were all 644 root:root inside 700 dirs.
umask 077

PATH="/usr/sbin:/usr/bin:/sbin:/bin"
export PATH

NODE_EXPECT="pve-prod-hv02"
NODE_ACTUAL="$(hostname -s 2>/dev/null || echo unknown)"
if [[ "$NODE_ACTUAL" != "$NODE_EXPECT" ]]; then
    # Wrong-host guard: a watchdog run on the wrong node reports green for a host
    # it never looked at. Abort loudly instead.
    printf '[%s] CRITICAL: hv02 watchdog invoked on %s (expected %s) - no checks performed\n' \
        "$(date '+%Y-%m-%d %H:%M:%S')" "$NODE_ACTUAL" "$NODE_EXPECT"
    exit 1
fi

LOG_DIR="${LOG_DIR:-/var/log/jol-hv02}"
STATE_DIR="${STATE_DIR:-/var/lib/jol-hv02}"
DATE_TAG="$(date +%Y-%m-%d)"
LOG="${LOG_DIR}/${DATE_TAG}-health.log"
ALERT="${LOG_DIR}/ALERTS.log"
POOLS="${POOLS:-rpool vmdata}"               # measured 2026-12-06: the only two pools
GROWTH_DATASETS="${GROWTH_DATASETS:-vmdata rpool}"
ZFS_CAP_ALERT_PCT="${ZFS_CAP_ALERT_PCT:-80}" # same ceiling the wave plan used for the thin pool
DAYS_TO_FULL_MIN="${DAYS_TO_FULL_MIN:-7}"    # growth alert class
CRITICAL_POOL="${CRITICAL_POOL:-rpool}"      # the pool whose redundancy loss is fatal
RPOOL_MIN_LEGS="${RPOOL_MIN_LEGS:-2}"        # rpool must stay a 2-way mirror
SCRUB_POOL="${SCRUB_POOL:-rpool}"
SCRUB_MAX_AGE_DAYS="${SCRUB_MAX_AGE_DAYS:-35}"  # cron scrubs monthly (2nd Sunday)
ROOT_ALERT_PCT="${ROOT_ALERT_PCT:-90}"
VZDUMP_MAX_AGE_HOURS="${VZDUMP_MAX_AGE_HOURS:-26}"
# Device letters are NOT stable here — the reinstall moved the Seagate from sda to
# sdc — so the SMART target list is DERIVED from the pools' own by-id leaf paths
# (gate 8) instead of hard-coded /dev/sdX names. Override only for a re-install.
SMART_DISKS="${SMART_DISKS:-}"
EXTRA_SMART_DISKS="${EXTRA_SMART_DISKS:-}"   # non-pool media to watch (e.g. a backup disk)
NVME_SPARE_MIN="${NVME_SPARE_MIN:-10}"
NVME_WEAR_MAX="${NVME_WEAR_MAX:-90}"         # smartctl "Percentage Used"
SATA_BAD_SECTOR_MAX="${SATA_BAD_SECTOR_MAX:-0}"  # attrs 5/196/197/198 raw values
CONFIG_TAR_MAX_AGE_DAYS="${CONFIG_TAR_MAX_AGE_DAYS:-8}"
PROOF_FILE="${PROOF_FILE:-/var/lib/jol-hv02/alert-transport-proof}"
TRANSPORT_PROOF_MAX_AGE_DAYS="${TRANSPORT_PROOF_MAX_AGE_DAYS:-7}"
EXPECTED_VMS="${EXPECTED_VMS:-}"           # space-separated allow-list; empty = census informational only
ALERTS=0

mkdir -p "$LOG_DIR" "$STATE_DIR"
chmod 700 "$LOG_DIR" "$STATE_DIR" 2>/dev/null || true

alert() {
    ALERTS=$((ALERTS + 1))
    printf '[%s] CRITICAL: %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$1" | tee -a "$ALERT" "$LOG"
}
info() { printf '[%s] %s\n' "$(date '+%H:%M:%S')" "$1" >>"$LOG"; }
have() { command -v "$1" >/dev/null 2>&1; }
probe_missing() { alert "probe unavailable: $1 not found (PATH=$PATH) - gate $2 not evaluated"; }
unverified() { info "UNVERIFIED: $1"; }

info "=== JOL HV02 HEALTH CHECK START ($NODE_ACTUAL) ==="

# --- 1. ZFS pool CAPACITY and REDUNDANCY (STEP 4 alert classes 1 + 2) ---------
if have zpool; then
    for P in $POOLS; do
        # -H drops the header, -p makes capacity a bare integer (verified live:
        # `zpool list -Hp -o name,health,capacity rpool` -> "rpool<TAB>ONLINE<TAB>2").
        LINE="$(zpool list -Hp -o name,health,capacity "$P" 2>/dev/null)"
        # Empty means the pool is absent or the query failed - NEVER read as 0%.
        if [[ -z "$LINE" ]]; then
            alert "ZFS pool ${P} returned no state (absent or query failed) - capacity/health gates unverifiable"
            continue
        fi
        read -r P_NAME P_HEALTH P_CAP <<<"$LINE"
        info "Pool ${P_NAME}: health=${P_HEALTH:-?} capacity=${P_CAP:-?}%"
        if [[ -z "${P_HEALTH:-}" || -z "${P_CAP:-}" ]]; then
            alert "ZFS pool ${P} returned an unparseable row ('${LINE}') - capacity gate unverifiable"
            continue
        fi
        [[ "$P_HEALTH" == "ONLINE" ]] || \
            alert "ZFS pool ${P_NAME} health is ${P_HEALTH} (expected ONLINE) - I/O errors or a failed vdev"
        (( P_CAP > ZFS_CAP_ALERT_PCT )) && \
            alert "ZFS pool ${P_NAME} at ${P_CAP}% (> ${ZFS_CAP_ALERT_PCT}%) - ZFS needs headroom for snapshots and resilvering, and write latency degrades sharply past this point"
    done
    # Class 2 oracle: `zpool status -x` prints exactly "all pools are healthy"
    # when every vdev of every pool is ONLINE; otherwise it names the sick pool.
    ZX="$(zpool status -x 2>/dev/null)"
    info "zpool status -x: ${ZX:-<empty>}"
    if [[ -z "$ZX" ]]; then
        unverified "zpool status -x returned nothing - redundancy gate not evaluated (do NOT read as healthy)"
    elif [[ "$ZX" != "all pools are healthy" ]]; then
        alert "ZFS redundancy/health degraded: $(printf '%s' "$ZX" | tr '\n' ' ' | tr -s ' ' | cut -c1-200)"
    fi
else
    probe_missing zpool 1
fi

# --- 2. Dataset GROWTH and time-to-full (STEP 4 alert class 3) ---------------
# ZFS reports absolute bytes, so the slope is computed in GiB/day from two
# samples and projected against the dataset's own `avail` (which already accounts
# for pool free space and reservations) rather than against a fixed GiB-per-
# percentage constant, which is what the retired thin-pool version had to use.
NOW="$(date +%s)"
if have zfs && have awk; then
    for DS in $GROWTH_DATASETS; do
        LINE="$(zfs list -Hp -o used,avail "$DS" 2>/dev/null | head -1)"
        if [[ -z "$LINE" ]]; then
            unverified "dataset ${DS} unreadable - growth gate not evaluated for it"
            continue
        fi
        read -r USED_B AVAIL_B <<<"$LINE"
        USED_GIB="$(awk -v b="${USED_B:-0}" 'BEGIN{printf "%.2f", b/1073741824}')"
        AVAIL_GIB="$(awk -v b="${AVAIL_B:-0}" 'BEGIN{printf "%.2f", b/1073741824}')"
        info "Dataset ${DS}: used=${USED_GIB} GiB avail=${AVAIL_GIB} GiB"
        STATE="${STATE_DIR}/growth-${DS//\//-}"
        if [[ -s "$STATE" ]]; then
            read -r PREV_TS PREV_GIB <"$STATE" || true
            if [[ -n "${PREV_TS:-}" && -n "${PREV_GIB:-}" ]] && (( NOW > PREV_TS )); then
                ELAPSED_S=$(( NOW - PREV_TS ))
                # A delta <= 0 (first sample, a snapshot removal, a restored dataset)
                # is reported, never projected: dividing by a negative rate would
                # print a bogus "instant full" - the bug this guard exists for.
                RATE="$(awk -v a="$USED_GIB" -v b="$PREV_GIB" -v s="$ELAPSED_S" \
                    'BEGIN{printf "%.3f", (a-b)/(s/86400)}' 2>/dev/null || echo "")"
                if [[ -z "$RATE" ]]; then
                    # Guard: an awk failure must not read as "no growth".
                    unverified "growth calculation failed (awk) for ${DS} - growth gate not evaluated"
                elif awk -v d="$RATE" 'BEGIN{exit !(d <= 0)}'; then
                    info "Growth ${DS}: ${RATE} GiB/day over $(( ELAPSED_S / 3600 ))h - no time-to-full projection"
                else
                    DTF="$(awk -v d="$RATE" -v av="$AVAIL_GIB" \
                        'BEGIN{printf "%.1f", av/d}' 2>/dev/null || echo "?")"
                    info "Growth ${DS}: ${RATE} GiB/day over $(( ELAPSED_S / 3600 ))h, ~${DTF} days to full"
                    # "?" means the projection failed; comparing it numerically in
                    # awk would coerce to 0 and fire a bogus "full in 0 days".
                    if [[ "$DTF" =~ ^[0-9]+(\.[0-9]+)?$ ]] && \
                       awk -v f="$DTF" -v lim="$DAYS_TO_FULL_MIN" 'BEGIN{exit !(f < lim)}'; then
                        alert "Dataset ${DS} growth ${RATE} GiB/day fills its ${AVAIL_GIB} GiB free in ~${DTF} days (< ${DAYS_TO_FULL_MIN})"
                    fi
                fi
            fi
        else
            info "Growth baseline not yet established for ${DS} (first run) - growth gate informational"
        fi
        printf '%s %s\n' "$NOW" "$USED_GIB" >"$STATE"
    done
else
    probe_missing zfs 2
fi

# --- 3. ZFS posture: ARC cap, ashift, mirror legs, scrub currency ------------
# Replaces the retired "VG headroom" gate. There is no LVM on this node any more
# (`pvs` returns nothing), so headroom is expressed as pool/dataset properties.
# Each assertion is a silent-regression detector for a RE-CREATED pool: a
# reinstall reproduces the filesystem but not the tuning that was layered on it.
if have zpool; then
    ARC_CONF=/etc/modprobe.d/zfs.conf
    ARC_FILE_VAL="$(sed -n 's/.*zfs_arc_max=\([0-9][0-9]*\).*/\1/p' "$ARC_CONF" 2>/dev/null | head -1)"
    ARC_LIVE="$(cat /sys/module/zfs/parameters/zfs_arc_max 2>/dev/null || true)"
    info "ARC cap: file=${ARC_FILE_VAL:-absent} live=${ARC_LIVE:-unreadable}"
    if [[ -z "$ARC_FILE_VAL" ]]; then
        alert "ARC cap missing from ${ARC_CONF} - the default is half of RAM (40 GB of the 80 GB here), which starves guests; the persisted 8 GiB cap did not survive"
    elif [[ -n "$ARC_LIVE" ]] && (( ARC_LIVE > ARC_FILE_VAL )); then
        # Live BELOW the cap is normal (the ARC grows into it); live ABOVE means a
        # runtime override is in force that will not survive the next reboot.
        alert "ARC live cap ${ARC_LIVE} exceeds the persisted ${ARC_FILE_VAL} - a runtime override is in force and will be lost on reboot"
    fi
    for P in $POOLS; do
        ASHIFT="$(zpool get -Hp -o value ashift "$P" 2>/dev/null)"
        AUTOTRIM="$(zpool get -Hp -o value autotrim "$P" 2>/dev/null)"
        LEGS="$(zpool status -P "$P" 2>/dev/null | awk 'NF>=5 && ($(NF-3) ~ /^(ONLINE|DEGRADED|FAULTED|OFFLINE|UNAVAIL|REMOVED)$/) && $1 ~ /^\/dev\// {n++} END{print n+0}')"
        info "Pool ${P}: ashift=${ASHIFT:-?} autotrim=${AUTOTRIM:-?} leaf_devices=${LEGS}"
        if [[ -z "$ASHIFT" ]]; then
            unverified "ashift unreadable for ${P} - posture gate not evaluated for it"
        elif [[ "$ASHIFT" != "12" ]]; then
            alert "Pool ${P} ashift is ${ASHIFT}, expected 12 - wrong sector geometry on a re-created pool is a permanent, silent performance regression"
        fi
        if [[ "$P" == "$CRITICAL_POOL" && "$LEGS" -lt "$RPOOL_MIN_LEGS" ]]; then
            alert "${CRITICAL_POOL} has ${LEGS} leaf device(s), expected >= ${RPOOL_MIN_LEGS} - the OS is no longer mirrored, so one SSD failure is a full node loss"
        fi
    done
    # Scrub currency: ZFS' only proactive corruption detector. The schedule is
    # /etc/cron.d/zfsutils-linux (second Sunday monthly). A pool that has NEVER
    # been scrubbed is judged against its own age, not failed outright - a pool
    # created yesterday has not missed a scrub yet.
    SCAN="$(zpool status "$SCRUB_POOL" 2>/dev/null | sed -n 's/^[[:space:]]*scan:[[:space:]]*//p' | head -1)"
    POOL_AGE_DAYS="$(awk -v c="$(zfs get -Hp -o value creation "$SCRUB_POOL" 2>/dev/null)" \
        -v n="$(date +%s)" 'BEGIN{ if (c ~ /^[0-9]+$/) printf "%d", (n-c)/86400; else printf "" }')"
    if [[ -n "$SCAN" && "$SCAN" != none* ]]; then
        SCRUB_WHEN="$(printf '%s' "$SCAN" | grep -oE '[A-Z][a-z]{2} [A-Z][a-z]{2} +[0-9]+ [0-9]{2}:[0-9]{2}:[0-9]{2} [0-9]{4}' | tail -1)"
        SCRUB_TS="$(date -d "${SCRUB_WHEN:-}" +%s 2>/dev/null || true)"
        if [[ -z "$SCRUB_TS" ]]; then
            unverified "scrub date unparseable in '${SCAN}' - scrub-age gate not evaluated"
        else
            AGE_DAYS=$(( ( $(date +%s) - SCRUB_TS ) / 86400 ))
            info "Last scrub of ${SCRUB_POOL}: ${AGE_DAYS} day(s) ago"
            (( AGE_DAYS > SCRUB_MAX_AGE_DAYS )) && \
                alert "Pool ${SCRUB_POOL} last scrubbed ${AGE_DAYS} days ago (> ${SCRUB_MAX_AGE_DAYS}) - silent corruption would go undetected past the monthly schedule"
        fi
    elif [[ -n "$POOL_AGE_DAYS" ]] && (( POOL_AGE_DAYS > SCRUB_MAX_AGE_DAYS )); then
        alert "Pool ${SCRUB_POOL} has NEVER been scrubbed in ${POOL_AGE_DAYS} days - the monthly cron (/etc/cron.d/zfsutils-linux) is not firing"
    else
        info "No scrub recorded for ${SCRUB_POOL} yet (pool age ${POOL_AGE_DAYS:-?} d, inside the ${SCRUB_MAX_AGE_DAYS} d window) - monthly cron is the schedule"
    fi
else
    probe_missing zpool 3
fi

# --- 4. Backup job registered vs scheduler (hv01 gate 9 class) ---------------
if have pvesh; then
    CFG_SECTIONS="$(grep -c '^vzdump:' /etc/pve/jobs.cfg 2>/dev/null || true)"
    CFG_SECTIONS="${CFG_SECTIONS:-0}"
    API_JOBS="$(pvesh get /cluster/backup --output-format json 2>/dev/null || true)"
    API_COUNT=0
    [[ -n "$API_JOBS" && "$API_JOBS" != "[]" ]] && \
        API_COUNT="$(printf '%s' "$API_JOBS" | grep -o '"schedule"' | wc -l | tr -d ' ')"
    info "Backup jobs: jobs.cfg sections=${CFG_SECTIONS} scheduler entries=${API_COUNT}"
    [[ "$CFG_SECTIONS" != "$API_COUNT" ]] && \
        alert "Backup job drift: ${CFG_SECTIONS} section(s) in jobs.cfg but ${API_COUNT} registered - the difference NEVER RUNS"
    # A registered job that writes only to node-local storage is not a backup.
    if [[ "$API_COUNT" != 0 ]] && ! printf '%s' "$API_JOBS" | grep -q 'pbs'; then
        alert "Backup job(s) registered with no PBS storage - VZDump would write onto the node only (3-2-1 unmet)"
    fi
else
    probe_missing pvesh 4
fi

# --- 4b. PBS datastore ONLINE (active, not merely declared) ------------------
# The datastore must be reachable AND active, not just present in storage.cfg.
# NOTE the column order of `pvesm status` is Name Type Status ... — a naive
# `grep '^pbs .*active'` NEVER matches (the line starts with the storage NAME,
# e.g. "jol-pbs01  pbs  active"), so it false-alerted on a healthy node until
# 2026-12-21. The awk below keys on the Type and Status FIELDS, not position-in-line.
if have pvesm; then
    if pvesm status 2>/dev/null | awk '$2=="pbs" && $3=="active"{f=1} END{exit !f}'; then
        info "PBS datastore online"
    else
        alert "No active PBS datastore - off-host backup gate (STEP 2A) unmet for this node"
    fi
else
    probe_missing pvesm 4
fi


# --- 5. Last vzdump outcome (STEP 4 alert class 4) ---------------------------
if have pvesh; then
    if LAST_VZDUMP="$(pvesh get "/nodes/${NODE_ACTUAL}/tasks" --typefilter vzdump --limit 10 --output-format json 2>/dev/null)"; then
        if [[ -z "$LAST_VZDUMP" || "$LAST_VZDUMP" == "[]" ]]; then
            alert "No vzdump task recorded on this node in the last ${VZDUMP_MAX_AGE_HOURS}h window - backups not running"
        elif printf '%s' "$LAST_VZDUMP" | grep -q '"status":"ERROR"'; then
            alert "Last vzdump task ended ERROR - check /var/log/jol-hv02 and the PBS datastore"
        else
            info "Last vzdump tasks present, no ERROR in the returned window"
        fi
    else
        unverified "/nodes/${NODE_ACTUAL}/tasks query failed - backup-failure gate not evaluated (do NOT read as a backup finding)"
    fi
else
    probe_missing pvesh 5
fi

# --- 6. Guest census vs the approved register --------------------------------
if have qm; then
    RUNNING="$(qm list 2>/dev/null | awk 'NR>1{print $1}' | sort | tr '\n' ' ')"
    info "Guests present: ${RUNNING:-none}"
    if [[ -n "$EXPECTED_VMS" ]]; then
        for id in $EXPECTED_VMS; do
            ST="$(qm status "$id" 2>/dev/null | awk '{print $2}')"
            [[ -z "$ST" ]] && alert "VM $id status unreadable - not assuming stopped"
            [[ -n "$ST" && "$ST" != "running" ]] && alert "VM $id is $ST"
        done
    elif [[ -n "$RUNNING" ]]; then
        info "UNVERIFIED: EXPECTED_VMS unset - census informational only"
    fi
else
    probe_missing qm 6
fi

# --- 7. Root filesystem (pve-root is also the node-local backup/iso target) ---
ROOT_PCT="$(df -P / | tail -1 | awk '{print $5}' | tr -d '%')"
info "Root FS usage: ${ROOT_PCT:-?}%"
(( ${ROOT_PCT:-0} > ROOT_ALERT_PCT )) && alert "Root filesystem at ${ROOT_PCT}% - log rotation / iso cleanup needed"

# --- 8. SMART (pool members + NVMe wear) -------------------------------------
if have smartctl; then
    DISKS="$SMART_DISKS"
    if [[ -z "$DISKS" ]]; then
        # Derive the target list from the pools' own by-id leaf paths, then resolve
        # to the real device node. Hard-coding /dev/sdX here would repeat the
        # renumbering trap this host already hit (the Seagate moved sda -> sdc).
        DERIVED=""
        while read -r LEAF; do
            [[ -n "$LEAF" ]] || continue
            LEAF="${LEAF%%-part*}"
            REAL="$(readlink -f "$LEAF" 2>/dev/null || printf '%s' "$LEAF")"
            [[ -e "$REAL" ]] || continue
            case " $DERIVED " in
                *" $REAL "*) ;;
                *) DERIVED="${DERIVED} ${REAL}" ;;
            esac
        done < <(for P in $POOLS; do zpool status -P "$P" 2>/dev/null | awk '$1 ~ /^\/dev\//{print $1}'; done)
        DISKS="${DERIVED} ${EXTRA_SMART_DISKS}"
    fi
    if [[ -z "${DISKS// /}" ]]; then
        unverified "no SMART target could be derived from pools '${POOLS}' - gate 8 not evaluated"
    fi
    for DISK in $DISKS; do
        if [[ ! -e "$DISK" ]]; then
            # Deliberately NOT an alert: a spare may legitimately be removed, and
            # redundancy loss is already gated twice (zpool status -x, leaf count).
            unverified "SMART target ${DISK} absent - skipped"
            continue
        fi
        HEALTH="$(smartctl -H "$DISK" 2>/dev/null | grep -i 'overall' | awk '{print $NF}')"
        info "SMART $DISK: ${HEALTH:-no response}"
        case "$HEALTH" in
            PASSED) ;;
            FAILED) alert "SMART $DISK verdict: FAILED - replace immediately" ;;
            *)      alert "SMART $DISK returned no verdict (device missing or unreadable)" ;;
        esac
        ATTRS="$(smartctl -A "$DISK" 2>/dev/null)"
        if grep -qi 'Available Spare' <<<"$ATTRS"; then
            SPARE="$(awk -F: '/^Available Spare:/ {gsub(/[^0-9]/,"",$2); print $2}' <<<"$ATTRS")"
            WEAR="$(awk -F: '/^Percentage Used:/ {gsub(/[^0-9]/,"",$2); print $2}' <<<"$ATTRS")"
            [[ -n "$SPARE" ]] && info "NVMe $DISK available spare: ${SPARE}% (used ${WEAR:-?}%)"
            [[ -n "$SPARE" ]] && (( SPARE < NVME_SPARE_MIN )) && \
                alert "NVMe $DISK spare blocks at ${SPARE}% (< ${NVME_SPARE_MIN}%) - drive wearing out"
            [[ -n "$WEAR" ]] && (( WEAR > NVME_WEAR_MAX )) && \
                alert "NVMe $DISK percentage-used ${WEAR}% (> ${NVME_WEAR_MAX}%) - past rated endurance"
        else
            # ATA/SATA: 5 reallocated, 196 reallocated events, 197 pending,
            # 198 offline-uncorrectable. A model may not expose every id.
            for ID in 5 196 197 198; do
                RAW="$(awk -v i="$ID" '$1==i {print $NF}' <<<"$ATTRS")"
                [[ -n "$RAW" ]] || continue
                info "SMART $DISK attr ${ID}=${RAW}"
                (( RAW > SATA_BAD_SECTOR_MAX )) && \
                    alert "SMART $DISK attribute ${ID} raw=${RAW} (> ${SATA_BAD_SECTOR_MAX}) - bad sectors on a pool member"
            done
        fi
    done
else
    probe_missing smartctl 8
fi

# --- 9. Time sync ------------------------------------------------------------
NTP_SYNC="$(chronyc tracking 2>/dev/null | grep 'Leap status' | awk '{print $NF}')"
info "NTP sync: ${NTP_SYNC:-unknown}"
[[ "$NTP_SYNC" == "Normal" ]] || alert "NTP not synced - log timestamps unreliable (SOC 2 CC7.2)"

# --- 10. Outward alert-transport proof (positive proof, not absence) --------
if [[ -r "$PROOF_FILE" ]]; then
    PROOF_AGE=$(( ( $(date +%s) - $(stat -c %Y "$PROOF_FILE") ) / 86400 ))
    info "Alert transport proof age: ${PROOF_AGE} days"
    (( PROOF_AGE > TRANSPORT_PROOF_MAX_AGE_DAYS )) && \
        alert "No verified outward alert delivery in ${PROOF_AGE} days - this watchdog may be screaming into a void"
else
    alert "Alert transport never proven: $PROOF_FILE absent - alerts are generated but no delivery to the operator has been demonstrated"
fi

# --- 11. Hardware virtualization (AMD-V/SVM) ---------------------------------
# Regression guard for issue #264: on this consumer board AMD-V can revert to
# DISABLED IN BIOS (dmesg "SVM disabled (by BIOS) in MSR_VM_CR") across a power
# event. When it does, NO guest can start and a snapshot-mode vzdump aborts at the
# kvm-start step - i.e. nightly backups fail SILENTLY at schedule time while every
# other gate stays green. This gate asserts the OS-visible evidence of
# virtualization so the loss ALERTS instead of degrading unnoticed. Read-only.
# Paths are overridable (defaults = the real node paths) so the fixture can prove
# the branch fires without touching the live host.
VIRT_FLAGS="$(grep -oEw 'svm|vmx' "${CPUINFO:-/proc/cpuinfo}" 2>/dev/null | sort -u | tr '\n' ' ')"
info "CPU virt flags: ${VIRT_FLAGS:-none}"
if [[ -z "${VIRT_FLAGS// /}" ]]; then
    alert "Hardware virtualization flag ABSENT from /proc/cpuinfo (no svm/vmx) - BIOS AMD-V/VT-x reverted (see #264); no guest can start and vzdump --mode snapshot aborts at kvm-start, so nightly backups fail silently"
elif [[ ! -e "${KVM_DEV:-/dev/kvm}" ]]; then
    alert "/dev/kvm absent although CPU exposes '${VIRT_FLAGS}' - kvm module not loaded (modprobe kvm_amd); guests and vzdump snapshot mode will fail"
else
    info "/dev/kvm present and virt flag set - virtualization gate OK"
fi

# --- 12. Completion marker (fleet-health-pull contract) ----------------------
# The marker string MUST contain "HEALTH CHECK COMPLETE" and MUST reach stdout:
# fleet-health-pull.sh sanity-checks its captured output for that exact substring,
# and info() writes only to the log file. hv01/pbs01 satisfy it with a direct
# stdout printf (same shape); without it a registered hv02 would be permanently
# reported "no completion marker -> gate coverage UNVERIFIED" (a dead alert branch).
info "=== HEALTH CHECK COMPLETE (alerts=$ALERTS) ==="
printf '[%s] === HEALTH CHECK COMPLETE (alerts=%s) ===\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$ALERTS"
[[ "$ALERTS" -gt 0 ]] && exit 1
exit 0
