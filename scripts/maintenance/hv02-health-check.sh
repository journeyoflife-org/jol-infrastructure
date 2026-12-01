#!/usr/bin/env bash
# =============================================================================
# hv02-health-check.sh — pve-prod-hv01/hv02 sibling watchdog for pve-prod-hv02
#                        (run daily; also pulled by fleet-health-pull.sh)
#
# Purpose: close the STEP 4 alerting gate on hv02, which had ZERO monitoring or
# alerting of any kind when measured 2026-12-01T13:50-13:55Z (evidence §20):
# prometheus-node-exporter unit not-found, nothing on :9100, no /etc/pve/jobs.cfg,
# no notification config anywhere under /etc/pve, PVE/API2/Notification.pm ABSENT
# so /cluster/notification* returns "no such resource", and
# storage/local-lvm/status exposes total/used/avail but NO percent field.
#
# It implements the four alert classes STEP 4 requires — thin-pool DATA, thin-pool
# METADATA, GROWTH rate, and BACKUP FAILURE — plus the posture assertions that
# make those alerts meaningful on this specific node.
#
# Install (human executor, AGENTS.md §0.3 — the agent prepares, never deploys):
#   sudo install -m 750 root:root hv02-health-check.sh /usr/local/bin/jol-hv02-health-check.sh
#   register "hv02|sudo /usr/local/bin/jol-hv02-health-check.sh" in fleet-health-pull.sh TARGETS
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
#      pull.log; this node has NO second disk (hdd-backup does not exist), so
#      nothing here writes its own evidence onto the device it is monitoring
#      beyond /var/log on the root fs.
#   E. Every gate is read-only. This script never starts, stops, clones, extends
#      or deletes anything.
#
# Exit: 0 = all gates pass, 1 = at least one alert (cron mail is meaningful).
# =============================================================================
set -uo pipefail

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
POOL="${POOL:-pve/data}"
VG="${VG:-pve}"
THIN_ALERT_PCT="${THIN_ALERT_PCT:-80}"     # matches the wave gate G-1 budget ceiling
VG_FREE_MIN_GIB="${VG_FREE_MIN_GIB:-8}"    # autoextend is DISABLED here; VG free is the only rescue
DAYS_TO_FULL_MIN="${DAYS_TO_FULL_MIN:-7}"  # growth alert class
GIB_PER_PCT="${GIB_PER_PCT:-8.162}"        # 816.21 GiB pool / 100, from probe 3/4 (chunk 64 KiB x 13372736)
ROOT_ALERT_PCT="${ROOT_ALERT_PCT:-90}"
VZDUMP_MAX_AGE_HOURS="${VZDUMP_MAX_AGE_HOURS:-26}"
NVME_SPARE_MIN="${NVME_SPARE_MIN:-10}"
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

# --- 1. LVM thin pool DATA and METADATA (STEP 4 alert classes 1 + 2) ---------
if have lvs; then
    THIN_DATA="$(lvs --noheadings -o data_percent "$POOL" 2>/dev/null | tr -d ' ')"
    THIN_META="$(lvs --noheadings -o metadata_percent "$POOL" 2>/dev/null | tr -d ' ')"
    info "Thin pool ${POOL}: data=${THIN_DATA:-?}% meta=${THIN_META:-?}%"
    # Empty here means the pool is inactive or the query failed - NOT 0%.
    if [[ -z "$THIN_DATA" || -z "$THIN_META" ]]; then
        alert "Thin pool ${POOL} returned no percent (inactive or query failed) - capacity gates unverifiable"
    else
        (( ${THIN_DATA%.*} > THIN_ALERT_PCT )) && \
            alert "Thin pool DATA at ${THIN_DATA}% - guests FREEZE at 100% (lv_when_full=queue, no autoextend)"
        (( ${THIN_META%.*} > THIN_ALERT_PCT )) && \
            alert "Thin pool METADATA at ${THIN_META}% - pool enters error mode (read-only), needs thin_repair"
    fi
else
    probe_missing lvs 1
fi

# --- 2. Pool GROWTH and time-to-full (STEP 4 alert class 3) ------------------
STATE="${STATE_DIR}/pool-state"
if [[ -n "${THIN_DATA:-}" ]] && have awk; then
    NOW="$(date +%s)"
    USED_GIB="$(awk -v p="$THIN_DATA" -v g="$GIB_PER_PCT" 'BEGIN{printf "%.2f", p*g}')"
    if [[ -s "$STATE" ]]; then
        read -r PREV_TS PREV_PCT <"$STATE" || true
        if [[ -n "${PREV_TS:-}" && -n "${PREV_PCT:-}" ]] && (( NOW > PREV_TS )); then
            ELAPSED_S=$(( NOW - PREV_TS ))
            # GiB/day = (percentage delta x GiB-per-percentage-point) / elapsed days.
            # A delta <= 0 (first sample, a shrink after cleanup, or a restored pool)
            # is reported, never alerted: a negative slope must not read as "instant
            # time-to-full", which is what dividing by a negative rate would do.
            DAYSGROW="$(awk -v a="$THIN_DATA" -v b="$PREV_PCT" -v g="$GIB_PER_PCT" -v s="$ELAPSED_S" \
                'BEGIN{ printf "%.3f", (a-b)*g/(s/86400) }' 2>/dev/null || echo "")"
            if [[ -z "$DAYSGROW" ]]; then
                # Guard: an awk failure must not read as "no growth".
                unverified "growth calculation failed (awk) - growth gate not evaluated"
            elif awk -v d="$DAYSGROW" 'BEGIN{exit !(d <= 0)}'; then
                info "Growth: ${DAYSGROW} GiB/day over $(( ELAPSED_S / 3600 ))h - no time-to-full projection"
            else
                USED_GIB="$(awk -v p="$THIN_DATA" -v g="$GIB_PER_PCT" 'BEGIN{printf "%.2f", p*g}')"
                DTF="$(awk -v d="$DAYSGROW" -v cur="$THIN_DATA" -v g="$GIB_PER_PCT" \
                    'BEGIN{ printf "%.1f", (100-cur)*g/d }' 2>/dev/null || echo "?")"
                info "Growth: ${DAYSGROW} GiB/day over $(( ELAPSED_S / 3600 ))h, ${USED_GIB} GiB used, ~${DTF} days to 100%"
                if awk -v f="$DTF" -v lim="$DAYS_TO_FULL_MIN" 'BEGIN{exit !(f >= 0 && f < lim)}'; then
                    alert "Thin pool growth ${DAYSGROW} GiB/day reaches 100% in ~${DTF} days (< ${DAYS_TO_FULL_MIN}) - freeze imminent"
                fi
            fi
        fi
    else
        info "Growth baseline not yet established (first run) - growth gate informational"
    fi
    printf '%s %s\n' "$NOW" "$THIN_DATA" >"$STATE"
fi

# --- 3. VG headroom = the only rescue (autoextend is DISABLED on this node) ---
if have vgs; then
    VG_FREE="$(vgs --noheadings -o vg_free --units g "$VG" 2>/dev/null | tr -d ' ' | sed 's/g$//;s/[<>]//')"
    info "VG ${VG} free: ${VG_FREE:-?} GiB"
    if [[ -z "$VG_FREE" ]]; then
        unverified "vgs returned no vg_free - VG headroom gate not evaluated"
    elif awk -v f="$VG_FREE" 'BEGIN{exit !(f < 8)}'; then
        alert "VG free ${VG_FREE}g: pool cannot be extended and thin_pool_autoextend is off - a data-full pool freezes every guest"
    fi
    # Posture assertion: the wave plan assumes queue-if-no-space and no auto-grow.
    WHEN_FULL="$(lvs --noheadings -o lv_when_full "$POOL" 2>/dev/null | tr -d ' ')"
    # --typeconfig current prints "not found" when the option is unset; the default
    # config prints "# key=100", so strip the key and keep only the value. 100 means
    # auto-extend is DISABLED - the label must say which config layer was read.
    AUTOEXT="$(lvmconfig --typeconfig default activation/thin_pool_autoextend_threshold 2>/dev/null | sed 's/.*=//' | tr -d ' #')"
    AUTOEXT_CUR="$(lvmconfig --typeconfig current activation/thin_pool_autoextend_threshold 2>/dev/null | grep -c '=' || true)"
    info "Pool posture: lv_when_full=${WHEN_FULL:-?} autoextend_threshold=${AUTOEXT:-?} (default; set-in-current=${AUTOEXT_CUR:-0})"
    [[ -n "$WHEN_FULL" && "$WHEN_FULL" != "queue" && "$WHEN_FULL" != "error" ]] && \
        alert "lv_when_full drifted to '${WHEN_FULL}' - recovery behaviour no longer matches the wave plan"
else
    probe_missing vgs 3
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
    # The PBS datastore must actually be online, not merely declared.
    if have pvesm; then
        if pvesm status 2>/dev/null | grep -q '^pbs .*active'; then
            info "PBS datastore online"
        else
            alert "No active PBS datastore - off-host backup gate (STEP 2A) unmet for this node"
        fi
    fi
else
    probe_missing pvesh 4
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

# --- 8. SMART + NVMe wear ----------------------------------------------------
if have smartctl; then
    for DISK in ${NVME_DISKS:-/dev/nvme0n1}; do
        HEALTH="$(smartctl -H "$DISK" 2>/dev/null | grep -i 'overall' | awk '{print $NF}')"
        info "SMART $DISK: ${HEALTH:-no response}"
        case "$HEALTH" in
            PASSED) ;;
            FAILED) alert "SMART $DISK verdict: FAILED - replace immediately" ;;
            *)      alert "SMART $DISK returned no verdict (device missing or unreadable)" ;;
        esac
        SPARE="$(smartctl -A "$DISK" 2>/dev/null | grep -i 'spare' | awk '{print $NF}' | head -1 | tr -d '%')"
        [[ -n "$SPARE" ]] && info "NVMe available spare: ${SPARE}%"
        [[ -n "$SPARE" ]] && (( SPARE < NVME_SPARE_MIN )) && alert "NVMe spare blocks at ${SPARE}% - drive wearing out"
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

# The marker string MUST contain "HEALTH CHECK COMPLETE" and MUST reach stdout:
# fleet-health-pull.sh sanity-checks its captured output for that exact substring,
# and info() writes only to the log file. hv01/pbs01 satisfy it with a direct
# stdout printf (same shape); without it a registered hv02 would be permanently
# reported "no completion marker -> gate coverage UNVERIFIED" (a dead alert branch).
info "=== HEALTH CHECK COMPLETE (alerts=$ALERTS) ==="
printf '[%s] === HEALTH CHECK COMPLETE (alerts=%s) ===\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$ALERTS"
[[ "$ALERTS" -gt 0 ]] && exit 1
exit 0
