#!/usr/bin/env bash
# =============================================================================
# pbs01-health-check.sh — watchdog for the fleet's backup custodian
#
# WHY THIS EXISTS: pbs01 holds every off-host copy of VMIDs 100/101/102 and the
# llm model store, and had NO monitoring of its own — `monitoring_enabled` is
# false in inventory (node_exporter runs but is unreachable: no 9100 accept rule
# and the fleet Prometheus was the retired admin01). A silent failure here means
# backups stop landing while every consumer still reports "Backup Enabled".
#
# HOST GUARD (280544fa-class defect: commands pasted into the wrong shell mimic
# real failures): this script aborts loudly unless it is running on pbs01.
#
# GATES (all read-only; no credentials anywhere):
#   0  host identity + PATH                                   — precondition
#   1  time source: chrony leap status, offset, ≥3 sources    — CC7.2 / A.8.16
#   2  datastore pool usage > POOL_ALERT_PCT                 — A.8.13 availability
#   3  garbage collection: scheduled? pending-bytes over cap — orphan growth
#   4  prune + verify jobs exist                              — retention / integrity
#   5  freshness per group: newest snapshot name vs now (UTC)  — RPO
#   6  ACL row for the hv01 namespace still present            — drift detection
#   7  auditd active + plugin count (off-host shipping known gap, WARN only)
#   8  fail2ban: anything currently banned on sshd              — admin lockout
#   9  services: proxmox-backup + nftables + chrony active
#  10  BMC/chassis: IPMI event flags + SEL growth and SEL durability
#
# TIME TRAP (evidence §19b): `proxmox-backup-manager task list` prints LOCAL
# (EEST) time while `date -u` and the snapshot directory NAMES are UTC. Gate 5
# therefore parses directory NAMES (UTC ISO-8601) and never the task table.
#
# Evidence is written to the root filesystem ONLY — never into /backup-pool,
# because writing a watchdog's proof onto the very datastore it monitors is the
# self-referential blindness already fixed on hv01 (GDPR Art. 5(2), CC7.2).
#
# Exit: 0 = all gates pass, 1 = at least one CRITICAL.
# Install (from the operator workstation, over the ADR-008 SSH path):
#   ssh pbs01 'install -m 750 -o root -g root /dev/stdin /usr/local/bin/jol-pbs01-health-check.sh' \
#     < scripts/maintenance/pbs01-health-check.sh
#   ssh pbs01 'printf "PATH=/usr/sbin:/usr/bin:/sbin:/bin\n15 6 * * * root /usr/local/bin/jol-pbs01-health-check.sh >/dev/null 2>&1\n" > /etc/cron.d/jol-pbs01-health'
# =============================================================================
set -uo pipefail

PATH="/usr/sbin:/usr/bin:/sbin:/bin"
export PATH

EXPECTED_HOST="${EXPECTED_HOST:-pbs01}"
DATASTORE="${DATASTORE:-pbs-store}"
BACKUP_ROOT="${BACKUP_ROOT:-/backup-pool/${DATASTORE}}"
# TWO POPULATIONS, TWO DIFFERENT QUESTIONS. Gate 5 asks FRESH_GROUPS "is the nightly
# landing here?" — an RPO assertion. Gate 5b asks FROZEN_GROUPS "is the retained copy
# still present, and did it shrink?" — a retention assertion.
#
# WHY FRESH_GROUPS IS EMPTY BY DEFAULT (2026-12-06). Every producer that ever wrote to
# this datastore is gone:
#   ns/jol-hv01/vm/{100,101,102} + ns/jol-hv01/host/pve-prod-hv01
#       -> pve-prod-hv01 DELETED 2026-12-06 (single-node cluster; VMIDs gone with it)
#   ns/jol-llm/host/llm-prod-lt01
#       -> bare-metal llm-prod-lt01 RETIRED; 10.30.30.10 unreachable, N2048 Gi1/0/4 SHUT
# No group on pbs-store has a live writer, so there is nothing an RPO can be asserted
# against. Leaving these five in FRESH_GROUPS makes gate 5 emit a guaranteed CRITICAL on
# every single run forever — the cry-wolf mode this repo already paid for (hv01's 415
# false alerts), which trains operators to ignore the channel that carries real alarms.
# That is a monitoring regression, not a stricter control.
#
# EMPTY IS NOT SILENT. An empty FRESH_GROUPS would otherwise make gate 5 a dead branch
# that reads GREEN while measuring nothing — the exact defect class this file documents
# (gate 3's dead branch, gate 13's decay-to-zero, "an absence of measurement rendered as
# a number"). Gate 5 therefore WARNs when the list is empty, so the gap is visible until a
# new host's group is added here.
FRESH_GROUPS="${FRESH_GROUPS:-}"

# Groups whose producer no longer exists and can never write again. These are retained
# evidence, not a backup schedule: the assertion is EXISTENCE + NON-SHRINK, never age.
FROZEN_GROUPS="${FROZEN_GROUPS:-ns/jol-hv01/vm/100 ns/jol-hv01/vm/101 ns/jol-hv01/vm/102 ns/jol-hv01/host/pve-prod-hv01 ns/jol-llm/host/llm-prod-lt01}"
# Snapshot counts are recorded between runs so a SHRINK is detectable. Age is reported
# as info only. Limitation, stated rather than hidden: deleting this state file resets
# shrink detection to "no baseline" until the next run re-establishes it.
FROZEN_STATE="${LOG_DIR}/frozen-groups.state"

RPO_MAX_HOURS="${RPO_MAX_HOURS:-26}"
POOL_ALERT_PCT="${POOL_ALERT_PCT:-70}"
GC_PENDING_ALERT_G="${GC_PENDING_ALERT_G:-50}"
CHRONY_MAX_SOURCES_OFFLINE="${CHRONY_MAX_SOURCES_OFFLINE:-0}"
CHRONY_MAX_OFFSET_S="${CHRONY_MAX_OFFSET_S:-1}"
LOG_DIR="/var/log/jol-pbs01"
ALERTS=0

# --- 0. Host guard ----------------------------------------------------------
HOSTNAME_SHORT="$(hostname -s 2>/dev/null || echo unknown)"
if [[ "$HOSTNAME_SHORT" != "$EXPECTED_HOST" ]]; then
    printf 'ABORT: this script must run on %s (this host is %s). PBS verbs and /backup-pool do not exist elsewhere.\n' \
        "$EXPECTED_HOST" "$HOSTNAME_SHORT" >&2
    exit 2
fi

mkdir -p "$LOG_DIR"
chmod 700 "$LOG_DIR" 2>/dev/null || true
LOG="${LOG_DIR}/$(date +%Y-%m-%d)-health.log"
ALERT_LOG="${LOG_DIR}/ALERTS.log"

alert() {
    ALERTS=$((ALERTS + 1))
    printf '[%s] CRITICAL: %s\n' "$(date -u '+%Y-%m-%d %H:%M:%SZ')" "$1" | tee -a "$ALERT_LOG" "$LOG"
}
warn() { printf '[%s] WARN: %s\n' "$(date -u '+%Y-%m-%d %H:%M:%SZ')" "$1" | tee -a "$LOG"; }
info() { printf '[%s] %s\n' "$(date -u '+%H:%M:%SZ')" "$1" >>"$LOG"; }
have() { command -v "$1" >/dev/null 2>&1; }
probe_missing() { alert "probe unavailable: $1 not found (PATH=$PATH) — gate $2 not evaluated"; }

info "=== PBS01 HEALTH CHECK START ==="

# --- 1. Time source --------------------------------------------------------
# Audit timestamps on the custodian are only as good as this; it was found
# +65.657 s fast with a single dead peer on 2026-10-22.
if have chronyc; then
    LEAP="$(chronyc tracking 2>/dev/null | awk -F: '/Leap status/{gsub(/ /,"",$2);print $2}')"
    OFFSET="$(chronyc tracking 2>/dev/null | awk -F: '/System time/{print $2}' | grep -oE '[0-9.]+' | head -1)"
    [[ -n "$LEAP" ]] || LEAP="unknown"
    info "chrony: leap=${LEAP} offset=${OFFSET:-?}s"
    [[ "$LEAP" == "Normal" ]] || alert "chrony leap status is '${LEAP}' — clock not synced, audit timestamps unreliable (CC7.2/A.8.16)"
    if [[ -n "$OFFSET" ]]; then
        awk -v o="$OFFSET" -v m="$CHRONY_MAX_OFFSET_S" 'BEGIN{ if (o+0 > m+0) exit 1 }' || \
            alert "chrony offset ${OFFSET}s exceeds ${CHRONY_MAX_OFFSET_S}s — prune/verify boundaries and snapshot ordering drift"
    fi
    ACTIVITY="$(chronyc activity 2>/dev/null | tail -1)"
    OFF_N="$(printf '%s' "$ACTIVITY" | grep -oE '^[0-9]+' || echo '')"
    ON_N="$(chronyc activity 2>/dev/null | grep -oE '^[0-9]+ sources online' | grep -oE '^[0-9]+' || echo 0)"
    info "chrony sources: online=${ON_N:-0} offline=${OFF_N:-?}"
    # Fewer than 3 sources cannot reject a falseticker (RFC 5905 §10).
    (( ${ON_N:-0} >= 3 )) || alert "only ${ON_N:-0} chrony source(s) online — <3 cannot outvote a falseticker (RFC 5905 §10)"
else
    probe_missing chronyc 1
fi

# --- 2. Pool usage ---------------------------------------------------------
if have df; then
    PCT="$(df "$BACKUP_ROOT" 2>/dev/null | tail -1 | awk '{print $5}' | tr -d '%')"
    info "Datastore pool usage: ${PCT:-?}%"
    [[ -n "$PCT" ]] || alert "cannot read df for ${BACKUP_ROOT} — pool usage UNVERIFIED"
    [[ -n "$PCT" ]] && (( PCT > POOL_ALERT_PCT )) && \
        alert "backup pool at ${PCT}% (>${POOL_ALERT_PCT}%) — a full pool stops every backup AND every restore read"
else
    probe_missing df 2
fi

# --- 3. Garbage collection -------------------------------------------------
# PBS 4.2 has NO `garbage-collection create` verb: GC is a datastore property
# (`datastore update <store> --gc-schedule <calendar>`). Verified on-host 2026-10-23.
# There is also no --max-used-percent on a datastore in 4.2, which is why gate 2
# must exist here instead.
# ⚠ FIXED 2026-10-31 (issue #129, finding F-5): this gate used to read `pending-bytes`
#   from `garbage-collection status` alone and alert only above the threshold. That field
#   is the tally OF THE LAST GC RUN: on a datastore where GC has never completed the whole
#   payload is zeros (measured on pbs01 after prunes had already deleted groups — each VMID
#   holds exactly 7 under keep-daily=7), so the gate printed "GC pending-bytes: 0 GiB" and the
#   run read GREEN. An absence of measurement rendered as a number — hv01 watchdog gate 10's
#   dead branch and hv01 gate 13's decay-to-zero in a third costume (those gate numbers are the
#   hv01 script's, not this file's; this file's gate 10 is the BMC gate below). `status`
#   carries NO timestamp at all, so it
#   cannot answer "did GC ever run"; `list` does (last-run-state / last-run-endtime / duration),
#   so the question is asked of the endpoint that can answer it. "never ran" is WARN (the
#   schedule exists, first run pending) and "ran, nothing pending" stays a plain 0 GiB info —
#   the two states must not be conflated in either direction.
if have proxmox-backup-manager; then
    GC_LIST_JSON="$(proxmox-backup-manager garbage-collection list --output-format json 2>/dev/null || true)"
    if [[ -z "$GC_LIST_JSON" ]]; then
        alert "cannot read garbage-collection list for ${DATASTORE} — GC state UNVERIFIED (not assumed scheduled)"
    else
        GC_SCHED="$(printf '%s' "$GC_LIST_JSON" | grep -o "\"schedule\":\"[^\"]*\"" | head -1)"
        if [[ -z "$GC_SCHED" ]]; then
            warn "garbage collection is NOT scheduled on ${DATASTORE} — orphaned chunks from prunes are never reclaimed (see runbook §7.1 to schedule)"
        else
            info "GC schedule: ${GC_SCHED}"
        fi
        LAST_STATE="$(printf '%s' "$GC_LIST_JSON" | grep -o "\"last-run-state\":\"[^\"]*\"" | head -1 | cut -d'"' -f4)"
        PENDING="$(proxmox-backup-manager garbage-collection status "$DATASTORE" --output-format json 2>/dev/null | grep -o "\"pending-bytes\":[0-9]*" | grep -oE '[0-9]+$' || echo '')"
        if [[ -z "$LAST_STATE" ]]; then
            # No GC has ever completed here, so there is no measurement to report.
            warn "no garbage collection has EVER run on ${DATASTORE} — pending-bytes is not a measurement yet (orphan growth UNVERIFIED until the first scheduled run reports a state)"
        elif [[ -z "$PENDING" ]]; then
            alert "cannot read GC pending-bytes for ${DATASTORE} — orphan growth UNVERIFIED"
        else
            PENDING_G=$(( PENDING / 1073741824 ))
            info "GC last-run-state=${LAST_STATE}; pending-bytes: ${PENDING_G} GiB"
            (( PENDING_G > GC_PENDING_ALERT_G )) && \
                alert "${PENDING_G} GiB of orphaned chunks pending GC (> ${GC_PENDING_ALERT_G} GiB) — run garbage collection now (last run: ${LAST_STATE})"
        fi
    fi
else
    probe_missing proxmox-backup-manager 3
fi

# --- 4. Retention + integrity jobs exist -----------------------------------
if have proxmox-backup-manager; then
    PRUNE_N="$(proxmox-backup-manager prune-job list --output-format json 2>/dev/null | grep -o "\"id\"" | wc -l | tr -d ' ')"
    VERIFY_N="$(proxmox-backup-manager verify-job list --output-format json 2>/dev/null | grep -o "\"id\"" | wc -l | tr -d ' ')"
    info "jobs: prune=${PRUNE_N:-0} verify=${VERIFY_N:-0}"
    (( ${PRUNE_N:-0} > 0 )) || alert "no prune job on ${DATASTORE} — snapshots accumulate until the pool fills (retention undefined)"
    (( ${VERIFY_N:-0} > 0 )) || alert "no verify job on ${DATASTORE} — backup readability is never proven, only assumed (A.8.13)"
fi

# --- 5. Freshness per group (UTC from directory names) ---------------------
NOW_EPOCH="$(date -u +%s)"
for grp in $FRESH_GROUPS; do
    dir="${BACKUP_ROOT}/${grp}"
    if [[ ! -d "$dir" ]]; then
        alert "backup group ${grp} is absent — that entity has NO off-host copy"
        continue
    fi
    newest_name="$(find "$dir" -mindepth 1 -maxdepth 1 -type d -name '2*' -printf '%f\n' 2>/dev/null | sort | tail -1)"
    if [[ -z "$newest_name" ]]; then
        alert "backup group ${grp} has no snapshots — nothing to restore"
        continue
    fi
    # Names are UTC ISO-8601 (YYYY-MM-DDTHH:MM:SSZ) — parse explicitly, never `date -d`
    # on a locale-dependent format.
    e="$(date -u -d "${newest_name/T/ }" +%s 2>/dev/null || echo '')"
    if [[ -z "$e" ]]; then
        alert "cannot parse snapshot name '${newest_name}' in ${grp} — freshness UNVERIFIED"
        continue
    fi
    age_h=$(( (NOW_EPOCH - e) / 3600 ))
    info "fresh ${grp}: newest=${newest_name} age=${age_h}h"
    (( age_h > RPO_MAX_HOURS )) && \
        alert "STALE: newest snapshot in ${grp} is ${age_h} h old (> ${RPO_MAX_HOURS} h) — the nightly backup is not landing here"
done
if [[ -z "${FRESH_GROUPS// /}" ]]; then
    warn "gate 5: FRESH_GROUPS is EMPTY — no backup group on ${DATASTORE} is under an RPO assertion (no live producer writes here today); add the new host's group when its first backup lands"
fi

# --- 5b. Frozen groups: retention, never freshness -------------------------
# The only failure still possible for these groups is that someone deletes them. They
# cannot go stale, because nothing writes to them; asserting an RPO would be asserting
# that a dead host runs a nightly job. Absence and zero-snapshot are CRITICAL (the copy
# cannot be recreated), a count DROP is CRITICAL (something deleted retained evidence),
# and age is reported as info and never judged.
declare -A PREV_COUNT=()
if [[ -r "$FROZEN_STATE" ]]; then
    while IFS='=' read -r k v; do
        [[ -n "$k" && -n "$v" ]] && PREV_COUNT["$k"]="$v"
    done < "$FROZEN_STATE"
fi
FROZEN_TMP="${FROZEN_STATE}.tmp.$$"
: > "$FROZEN_TMP" 2>/dev/null || FROZEN_TMP=""

for grp in $FROZEN_GROUPS; do
    dir="${BACKUP_ROOT}/${grp}"
    if [[ ! -d "$dir" ]]; then
        alert "FROZEN group ${grp} is ABSENT — retained evidence deleted; it has no producer and cannot be recreated"
        continue
    fi
    # Count only snapshot directories. Every backup-group dir also holds an `owner`
    # entry, so a naive `ls | wc -l` over-reports by exactly one (measured on this host).
    n="$(find "$dir" -mindepth 1 -maxdepth 1 -type d -name '2*' -printf 'x\n' 2>/dev/null | wc -l | tr -d ' ')"
    if (( n == 0 )); then
        alert "FROZEN group ${grp} holds 0 snapshots — retained evidence is gone and cannot be recreated"
    else
        newest_name="$(find "$dir" -mindepth 1 -maxdepth 1 -type d -name '2*' -printf '%f\n' 2>/dev/null | sort | tail -1)"
        e="$(date -u -d "${newest_name/T/ }" +%s 2>/dev/null || echo '')"
        if [[ -n "$e" ]]; then
            age_h=$(( (NOW_EPOCH - e) / 3600 ))
            info "frozen ${grp}: snapshots=${n} newest=${newest_name} age=${age_h}h (no RPO asserted — producer gone)"
        else
            warn "frozen ${grp}: cannot parse snapshot name '${newest_name}' — age not reported (the retention verdict above still stands)"
        fi
        prev="${PREV_COUNT[$grp]:-}"
        if [[ -n "$prev" ]]; then
            if (( n < prev )); then
                alert "FROZEN group ${grp} SHRANK: ${prev} -> ${n} snapshots — something deleted retained evidence"
            elif (( n > prev )); then
                info "frozen ${grp}: grew ${prev} -> ${n} — a producer wrote to a frozen group; revisit FROZEN_GROUPS"
            fi
        else
            info "frozen ${grp}: no previous baseline — shrink detection for this group starts next run"
        fi
    fi
    [[ -n "$FROZEN_TMP" ]] && printf '%s=%s\n' "$grp" "$n" >> "$FROZEN_TMP"
done

if [[ -n "$FROZEN_TMP" && -s "$FROZEN_TMP" ]]; then
    mv -f "$FROZEN_TMP" "$FROZEN_STATE" 2>/dev/null || warn "could not update ${FROZEN_STATE} — frozen-group shrink detection is not persisted"
elif [[ -n "$FROZEN_TMP" ]]; then
    rm -f "$FROZEN_TMP" 2>/dev/null || true
fi

# --- 6. ACL drift on the hv01 namespace ------------------------------------
if [[ -r /etc/proxmox-backup/acl.cfg ]]; then
    grep -q 'jol-hv01' /etc/proxmox-backup/acl.cfg || \
        alert "no ACL row mentions jol-hv01 in /etc/proxmox-backup/acl.cfg — the backup token has lost its grants (pushes will fail with \"Cannot find datastore\")"
    grep -q 'pve-backup@pbs!pve-token' /etc/proxmox-backup/acl.cfg || \
        alert "pve-backup@pbs!pve-token has no ACL row — NOTE: 'user delete-token' PRUNES a token's grants, so any rotation must be followed by a re-grant"
else
    alert "cannot read /etc/proxmox-backup/acl.cfg — permission drift UNVERIFIED"
fi

# --- 7. auditd (off-host shipping is a KNOWN open gap: WARN, not CRITICAL) --
if have systemctl; then
    [[ "$(systemctl is-active auditd 2>/dev/null)" == "active" ]] || \
        alert "auditd is not active — the custodian records nothing about itself"
    PLUGIN_ON="$(grep -c '^\s*active\s*=\s*yes' /etc/audit/auditd.conf 2>/dev/null || echo 0)"
    [[ "${PLUGIN_ON:-0}" == "0" ]] && \
        warn "no auditd plugin active: the audit trail is LOCAL-ONLY, so a compromised pbs01 can erase its own record (open since 2026-08-01)"
fi

# --- 8. fail2ban -----------------------------------------------------------
if have fail2ban-client; then
    BANNED="$(fail2ban-client status sshd 2>/dev/null | grep -oE 'Currently banned:[[:space:]]*[0-9]+' | grep -oE '[0-9]+$' || echo '')"
    info "fail2ban sshd currently banned: ${BANNED:-?}"
    [[ -n "$BANNED" ]] && (( BANNED > 0 )) && \
        alert "fail2ban has ${BANNED} active SSH ban(s) — check it is not the operator workstation (the ADR-008 /32 is deliberately bannable)"
fi

# --- 9. Services -----------------------------------------------------------
for svc in proxmox-backup nftables chrony; do
    if have systemctl; then
        [[ "$(systemctl is-active "$svc" 2>/dev/null)" == "active" ]] || \
            alert "service ${svc} is not active — backup service interrupted"
    fi
done

# --- 10. BMC / chassis hardware state (IPMI, in-band KCS) ------------------
# WHY THIS GATE EXISTS. Gates 0-9 are all PBS/application state. This host holds every
# off-host copy in the fleet, so a PSU, fan or disk failure IS a backup-availability
# event — yet the watchdog had zero hardware coverage while in-band IPMI worked. The
# evidence that forced it: THIS host — the one holding every off-host copy — was itself dead
# 21 h 47 m. Two independent records agree: `journalctl --list-boots` shows boot -1 ending
# Tue 2026-11-10 13:59:23 EET and boot 0 starting Wed 2026-11-11 11:46:28 EET, and `last -x`
# marks the 2026-11-01 session as `crash` (no shutdown record = power was taken, not issued).
# pve-prod-hv01 went down on the same second and has not come back. The SEL recorded
#   `Power Supply #0x09 | Failure detected | Asserted`  stamped 11/10/2026 13:59:50 EET,
# ~27 s after the journal stops (BMC clock and OS clock are not proven to agree, so read that
# gap as "same event", not as a precise sequence). None of the nine existing gates could have
# seen it: a watchdog that runs on the dead host cannot witness its own death, but the BMC
# stays powered on the standby rail, so the witness was sitting here unread. Found by ear.
#
# MEASURED ON pbs01 2026-11-12, three passes (once before the gate, once after install 1, once
# after install 2 — the table below is the last pass, so it is not a pre-change snapshot).
# Probe before writing a BMC gate, because what is documented and what this ESM does differ:
#   ipmitool -I open chassis status   rc=0    2 s   12 lines, stable labels
#   ipmitool -I open sel info         rc=0    2 s   Entries / Percent Used / Overflow /
#                                                  Last Del Time
#   ipmitool -I open sel list         rc=0    8 s   full readable records — USE THIS
#   ipmitool -I open mc guid          rc=0    1 s   (liveness ping, no SDR walk)
#   ipmitool -I open chassis poh      rc=0    2 s   cumulative, NOT an uptime proxy
#   ipmitool -I open sel elist        rc=124   45 s  never returns — NEVER call it
#   ipmitool -I open sdr list         rc=124   45 s  never returns — NEVER call it
#   ipmitool -I open sdr elist        rc=124   45 s  never returns — NEVER call it
#   ipmitool -I open sensor list      rc=124  120 s  PARTIAL: streams 33 readable rows
#                                                  (fan %, PSU watts, °C) and then never exits,
#                                                  so it can never be a gate under a timeout
# The four failures are the same SDR-repository walk, and KCS contention with the
# package-owned prometheus-node-exporter-ipmitool-sensor collector (which re-runs `ipmitool
# sensor` every 60 s and is still `activating` when the next minute arrives) makes them worse.
#
# WHY 10d READS A FILE INSTEAD OF THE BMC. The collector is broken as a *metric* (nothing
# scrapes it: admin01 is offline) but it is a working *cache*: `ipmitool sensor | awk ->
# sponge /var/lib/prometheus/node-exporter/ipmitool_sensor.prom` refreshed about every 68 s.
# So numeric hardware state IS obtainable on this host — just not by calling IPMI inside a
# timeout. 10d consumes the cache, which costs no KCS traffic at all.
#
# WHY 10d STILL ASSERTS NO TEMPERATURE THRESHOLD. The collector's awk keeps values and drops
# the SDR limit columns, so the cache gives °C without limits. This run's `sensor list` rows
# show `Temp 1` at 9.000 with unc 40.000 / cr 42.000 and `Temp 2 (CPU 1)` pinned at exactly
# 40.000 (its own unc) while coretemp reports 13-23 °C — a firmware sensor-domain artefact, not
# heat. Copying either number into an assertion would be the F-5/#129 defect class reborn
# (gate 3's dead-branch lesson: a threshold nobody calibrated is a false alarm generator).
# 10d therefore asserts only what has an unambiguous meaning: both PSU wattage channels live,
# and the cache itself is fresh. Fan duty is reported, never judged.
IPMI_T_SHORT=25
IPMI_T_SEL=40
IPMI_BMC_FAIL_LIMIT=3
IPMI_STATE="${LOG_DIR}/ipmi.state"

# chassis_flag <text> <label> -> the value, or NOTHING when the label is absent.
# Whitespace is stripped from BOTH the key and the requested label, so `Cooling/Fan Fault`
# and Cooling/FanFault are the same lookup. This is not cosmetic: the first version of
# this helper normalised only the key, so every label containing a space failed to match
# and a live `Drive Fault : true` was silently ignored — caught by
# tests/test-pbs01-gate10.sh group 5, which now pins it. Returning empty for absent is
# deliberate: gate 3 learned that an absence rendered as a value is how a watchdog passes
# while measuring nothing.
chassis_flag() {
    printf '%s\n' "$1" | awk -F: -v want="$2" '
        BEGIN { gsub(/[[:space:]]/, "", want) }
        { k = $1; gsub(/[[:space:]]/, "", k)
          if (k == want) { v = $2; gsub(/^[[:space:]]+|[[:space:]]+$/, "", v); print v; exit } }'
}

if ! have ipmitool || ! have timeout; then
    probe_missing "ipmitool + timeout" 10
else
    PREV_ENTRIES="" ; PREV_LASTDEL="" ; BMC_FAILS=0
    if [[ -f "$IPMI_STATE" ]]; then
        PREV_ENTRIES="$(sed -n 's/^sel_entries=//p' "$IPMI_STATE" | head -1)"
        PREV_LASTDEL="$(sed -n 's/^sel_last_del=//p' "$IPMI_STATE" | head -1)"
        BMC_FAILS="$(sed -n 's/^bmc_fails=//p' "$IPMI_STATE" | head -1)"
    fi
    BMC_FAILS="${BMC_FAILS:-0}"

    CHASSIS="$(timeout "$IPMI_T_SHORT" ipmitool -I open chassis status 2>/dev/null || true)"
    SELINFO="$(timeout "$IPMI_T_SHORT" ipmitool -I open sel info     2>/dev/null || true)"

    if [[ -z "$CHASSIS" && -z "$SELINFO" ]]; then
        # Not a pass, and not automatically an alarm either: the collector is known to
        # hold the bus, so one miss is expected noise. Only a streak means the BMC died
        # and hardware monitoring is genuinely gone.
        BMC_FAILS=$((BMC_FAILS + 1))
        if (( BMC_FAILS >= IPMI_BMC_FAIL_LIMIT )); then
            alert "IPMI/BMC unreadable for ${BMC_FAILS} consecutive runs — PSU, fan and disk fault state is UNMONITORED on the fleet backup custodian"
        else
            warn "IPMI/BMC did not answer (miss ${BMC_FAILS}/${IPMI_BMC_FAIL_LIMIT}; KCS contention with the ipmitool-sensor collector is the known cause) — no chassis verdict made"
        fi
    else
        BMC_FAILS=0

        # 10a. chassis event flags -------------------------------------------------
        if [[ -z "$CHASSIS" ]]; then
            warn "ipmitool chassis status did not answer — event flags not evaluated this run (SEL still was)"
        else
            MISSING_FLAGS=""
            for f in DriveFault Cooling/FanFault MainPowerFault SystemPower; do
                [[ -n "$(chassis_flag "$CHASSIS" "$f")" ]] || MISSING_FLAGS="${MISSING_FLAGS}${f} "
            done
            [[ -n "$MISSING_FLAGS" ]] && \
                alert "ipmitool chassis status did not report: ${MISSING_FLAGS}— flags NOT evaluated; a missing line is not a false"
            for f in "Power Overload" "Main Power Fault" "Power Control Fault" "Drive Fault" "Cooling/Fan Fault"; do
                v="$(chassis_flag "$CHASSIS" "$f")"
                [[ "$v" == "true" ]] && \
                    alert "IPMI chassis flag '${f}' is TRUE — $(printf '%s' "$f" | tr 'A-Z/' 'a-z '): the BMC is asserting a live hardware fault; inspect the front panel and the SEL"
            done
            [[ "$(chassis_flag "$CHASSIS" "ChassisIntrusion")" == "active" ]] && \
                alert "IPMI chassis intrusion ACTIVE — the enclosure of the backup custodian has been opened (ISO 27001 A.7 physical security)"
            sysp="$(chassis_flag "$CHASSIS" "SystemPower")"
            [[ -n "$sysp" && "$sysp" != "on" ]] && \
                alert "IPMI reports System Power = '${sysp}' while the OS is running — the BMC and the host disagree about power state"
            info "chassis: power=$(chassis_flag "$CHASSIS" "SystemPower") drive=$(chassis_flag "$CHASSIS" "DriveFault") fan=$(chassis_flag "$CHASSIS" "Cooling/FanFault") mainpw=$(chassis_flag "$CHASSIS" "MainPowerFault") intrusion=$(chassis_flag "$CHASSIS" "ChassisIntrusion")"
        fi

        # 10b. SEL: new hardware events, and whether the log is still a record ------
        ENTRIES="" ; OVERFLOW="" ; PCTUSED="" ; LASTDEL=""
        if [[ -n "$SELINFO" ]]; then
            ENTRIES="$(printf '%s\n' "$SELINFO" | sed -n 's/^Entries[[:space:]]*:[[:space:]]*\([0-9]\{1,\}\).*/\1/p' | head -1)"
            OVERFLOW="$(printf '%s\n' "$SELINFO" | sed -n 's/^Overflow[[:space:]]*:[[:space:]]*//p' | head -1 | tr -d '[:space:]')"
            PCTUSED="$(printf '%s\n' "$SELINFO" | sed -n 's/^Percent Used[[:space:]]*:[[:space:]]*\([0-9]\{1,\}\).*/\1/p' | head -1)"
            LASTDEL="$(printf '%s\n' "$SELINFO" | sed -n 's/^Last Del Time[[:space:]]*:[[:space:]]*//p' | head -1)"
        fi

        if [[ -z "$ENTRIES" ]]; then
            # if/else, not `A && alert || warn`: shellcheck SC2015. If alert() ever
            # returns non-zero the warn fires too and one blind SEL becomes two lines
            # with different severities, which is how a log stops being evidence.
            if [[ -n "$SELINFO" ]]; then
                alert "ipmitool sel info answered but carried no Entry Count — SEL state UNVERIFIED"
            else
                warn "ipmitool sel info did not answer — SEL growth not evaluated this run"
            fi
        elif [[ -z "$PREV_ENTRIES" ]]; then
            # Arming run. Pre-existing entries are hardware history, not a new fault;
            # alerting on them would bury the real alert under a wall of known noise and
            # is how new gates get muted. The known PSU fault is raised as a change-
            # controlled issue instead, and ANY further assert now trips 10b.
            warn "IPMI gate armed: SEL baseline recorded at ${ENTRIES} entries. ${ENTRIES} historical entry/entries are NOT alerted retrospectively — export 'ipmitool sel list' to evidence and confirm none is unresolved"
            info "sel baseline: entries=${ENTRIES} overflow=${OVERFLOW:-?} used=${PCTUSED:-?}% last-del=${LASTDEL:-none}"
        else
            if (( ENTRIES > PREV_ENTRIES )); then
                # Filter on the leading ID column, not `tail -n +N`: IDs are what the
                # ESM assigns and a short listing would make a positional tail wrong.
                NEWSEL="$(timeout "$IPMI_T_SEL" ipmitool -I open sel list 2>/dev/null \
                    | awk -F'|' -v m="$PREV_ENTRIES" '{ if (($1 + 0) > m) print }')"
                NEW_N=$(( ENTRIES - PREV_ENTRIES ))
                # CRITICAL families, stated exactly as matched (do not read this list as
                # "all hardware events"): HP ESM wording puts the dangerous ones inside it by
                # construction — a fan trip is `Fan #0xXX | Failure detected`, an over-temp is
                # `Temperature #0xXX | Upper Critical going high`, so `Failure detected` and
                # `Critical` are the real discriminators, not the sensor names. Anything outside
                # these families still prints, as a WARN: an unclassified event must never be
                # silent, and silence is exactly how the KCS blindness hid this PSU for 4 months.
                CRIT_N="$(printf '%s\n' "$NEWSEL" | grep -icE 'Power Supply|Failure detected|Critical|Non-recoverable|Uncorrectable|Voltage|Transient' 2>/dev/null || true)"
                if (( ${CRIT_N:-0} > 0 )); then
                    alert "IPMI SEL grew by ${NEW_N} entry/entries since the last run and ${CRIT_N} are a power/failure class: $(printf '%s\n' "$NEWSEL" | grep -iE 'Power Supply|Failure detected|Critical|Non-recoverable|Uncorrectable|Voltage|Transient' | tail -2 | tr '\n' ' | ')"
                else
                    warn "IPMI SEL grew by ${NEW_N} entry/entries since the last run (no power/failure class): $(printf '%s\n' "$NEWSEL" | head -1)"
                fi
            elif (( ENTRIES < PREV_ENTRIES )); then
                if [[ -n "$PREV_LASTDEL" && -n "$LASTDEL" && "$LASTDEL" != "$PREV_LASTDEL" ]]; then
                    alert "IPMI SEL was CLEARED since the last run ('Last Del Time' moved '${PREV_LASTDEL}' -> '${LASTDEL}') — hardware fault history was deleted on the backup custodian; treat as evidence tampering until explained (CC7.2, ISO 27001 A.8.15)"
                else
                    alert "IPMI SEL entry count FELL (${PREV_ENTRIES} -> ${ENTRIES}) with no delete recorded — the log wrapped and the oldest hardware evidence is gone"
                fi
            else
                info "sel unchanged at ${ENTRIES} entries"
            fi
            [[ "${OVERFLOW:-}" == "true" ]] && \
                alert "IPMI SEL OVERFLOW flag set — the event log wrapped; hardware history is incomplete and cannot be relied on as evidence (A.8.16)"
            [[ -n "$PCTUSED" ]] && (( PCTUSED >= 90 )) && \
                warn "IPMI SEL is ${PCTUSED}% full — export it and clear it under change control, or the oldest entries will be overwritten"
        fi
    fi

    # 10d. numeric hardware state: PSU delivery + cache freshness ------------------
    # Read from the collector's cache file, NOT from the BMC. The SDR walk through IPMI is
    # unusable inside a timeout on this ESM (measured table above), but the package collector
    # has already paid that cost once a minute and written the answer to disk. Consuming the
    # file costs zero KCS traffic, so it cannot starve 10a-10c nor feed the fan contention.
    # Asserts only what has an unambiguous meaning: a supply that delivers 0 W is not carrying
    # the chassis, whatever the SEL says. Fan duty is reported, never judged (no calibrated
    # limit exists on this host), and no temperature number is compared to anything.
    PROM_CACHE="${PROM_CACHE:-/var/lib/prometheus/node-exporter/ipmitool_sensor.prom}"
    PROM_MAX_AGE=600
    if [[ ! -r "$PROM_CACHE" ]]; then
        warn "${PROM_CACHE} absent or unreadable — PSU wattage and fan duty UNMONITORED (the prometheus-node-exporter-ipmitool-sensor collector is not producing a cache). No verdict is substituted for the missing reading."
    else
        PROM_EPOCH="$(stat -c %Y "$PROM_CACHE" 2>/dev/null || echo 0)"
        PROM_AGE=$(( $(date +%s) - ${PROM_EPOCH:-0} ))
        if (( PROM_AGE > PROM_MAX_AGE )); then
            # A stale cache is not a current reading. Grading it as fresh would be gate 3's
            # absence-rendered-as-a-pass error with the sign flipped: "the last thing the
            # collector managed to say" reported as "what the hardware is doing now".
            warn "hardware sensor cache is ${PROM_AGE} s old (> ${PROM_MAX_AGE} s) — the collector is not cycling; PSU/fan verdict withheld this run"
        else
            # Prometheus text lines look like: node_ipmi_power_watts{sensor="Power Supply 1"} 35.000000
            # The label VALUE contains a space, so awk field numbers are useless here — $NF is the
            # only stable position for the sample. Found by reading the file, not the format spec.
            PW1="$(sed -n 's/^node_ipmi_power_watts{sensor="Power Supply 1"} \([0-9.]\{1,\}\).*/\1/p' "$PROM_CACHE" | head -1)"
            PW2="$(sed -n 's/^node_ipmi_power_watts{sensor="Power Supply 2"} \([0-9.]\{1,\}\).*/\1/p' "$PROM_CACHE" | head -1)"
            if [[ -z "$PW1" && -z "$PW2" ]]; then
                # Neither channel exists in a file that IS fresh: the collector's metric names
                # changed, or this ESM stopped reporting them. Blindness, not a fault — WARN.
                # Reserved for the format break so a rename can never page anyone as "PSU dead".
                warn "${PROM_CACHE} carries no 'Power Supply 1/2' wattage channel — PSU delivery UNVERIFIED (collector output format changed?); no alert raised on an absent metric"
            else
                LIVE=0 ; DETAIL="" ; MISSING=0 ; MEASURED_ZERO=0
                for spec in "1:${PW1}" "2:${PW2}"; do
                    bay="${spec%%:*}" ; w="${spec#*:}"
                    if [[ -z "$w" ]]; then
                        MISSING=$((MISSING + 1))
                        DETAIL="${DETAIL} bay${bay}=no-reading"
                    elif awk -v x="$w" 'BEGIN { exit !(x + 0 > 0) }'; then
                        LIVE=$((LIVE + 1)) ; DETAIL="${DETAIL} bay${bay}=${w}W"
                    else
                        MEASURED_ZERO=$((MEASURED_ZERO + 1))
                        DETAIL="${DETAIL} bay${bay}=0W"
                    fi
                done
                if (( LIVE >= 2 )); then
                    FANS="$(awk '/^node_ipmi_percent\{sensor="Fan Block/ { printf "%s ", $NF }' "$PROM_CACHE" | sed 's/ *$//')"
                    # Wording is load-bearing (evidence §23g). "Redundancy is carrying load" was the
                    # first phrasing and it is an inference the data does not support: the two rails
                    # sum to 100 W against this host's own `Power Meter` of 198 W, so these channels
                    # are not one consistent power model. What is genuinely measured is that each bay
                    # is producing non-zero OUTPUT — which is exactly the 0-W test the code makes, and
                    # nothing more. Whether the two are on independent circuits stays UNVERIFIED.
                    info "power: BOTH supplies delivering (${DETAIL# }) — both rails measuring non-zero output, which is presence of output, not proof of load-sharing; fan duty: ${FANS:-none reported}"
                elif (( MISSING > 0 && MEASURED_ZERO == 0 )); then
                    # Exactly ONE channel is in the file while the other is simply not there, and
                    # the one that is there reports live watts. This is the asymmetric form of the
                    # format-break case above, and it is the dangerous one: a vanished row is what
                    # a dead supply looks like on an ESM that drops the sensor instead of zeroing
                    # it, AND what a renamed metric looks like on a collector upgrade. Alerting
                    # would page on an absence; passing would hide a single rail. So: no verdict in
                    # either direction, name the unsighted bay, and say what to look at.
                    warn "PSU delivery UNVERIFIED for ${MISSING} of 2 bays (${DETAIL# }) — an absent metric cannot be told from a dead supply, so no single-rail alert is raised and no redundancy is claimed; check the collector's metric names, then both bays physically"
                else
                    alert "only ${LIVE} of 2 power supplies is delivering non-zero watts (${DETAIL# }) — the backup custodian may be running on a single rail: one more power event loses the only off-host copy in the fleet; check both bays and both feeds before the next nightly window"
                fi
            fi
        fi
    fi

    # State write. Preserve the SEL baseline across a BMC miss: overwriting sel_entries
    # with nothing would silently re-arm the gate on the next good read and hide every
    # event that happened during the outage — the gate would look healthy while blind.
    IPMI_STATE_TMP="${IPMI_STATE}.tmp"
    {
        printf 'sel_entries=%s\n'  "${ENTRIES:-$PREV_ENTRIES}"
        printf 'sel_last_del=%s\n' "${LASTDEL:-$PREV_LASTDEL}"
        printf 'bmc_fails=%s\n'    "$BMC_FAILS"
    } > "$IPMI_STATE_TMP" 2>/dev/null
    if [[ -s "$IPMI_STATE_TMP" ]] && mv -f "$IPMI_STATE_TMP" "$IPMI_STATE" 2>/dev/null; then
        info "gate 10 state: sel_entries=${ENTRIES:-$PREV_ENTRIES} bmc_fails=${BMC_FAILS}"
    else
        rm -f "$IPMI_STATE_TMP" 2>/dev/null
        warn "cannot write ${IPMI_STATE} — SEL growth cannot be detected on the next run (gate 10 is now stateless)"
    fi
fi

info "=== PBS01 HEALTH CHECK COMPLETE (alerts=${ALERTS}) ==="
# STDOUT completion marker — required by the workstation pull (runbook §7.2, layer 3).
# `info` writes to the log file ONLY; without an explicit marker a caller cannot
# distinguish "all gates ran, all green" from "the watchdog aborted midway".
printf '[%s] === PBS01 HEALTH CHECK COMPLETE (alerts=%s) ===\n' "$(date -u '+%Y-%m-%d %H:%M:%SZ')" "$ALERTS"
if (( ALERTS > 0 )); then
    printf 'pbs01 watchdog: %s CRITICAL — see %s\n' "$ALERTS" "$ALERT_LOG" >&2
    exit 1
fi
exit 0
