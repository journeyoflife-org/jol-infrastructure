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
# ⚠ SUPERSEDED 2026-12-21 — live producers now EXIST again, and SUPERSEDED AGAIN 2026-12-24
# (this change). The hand-maintained 11-group list that replaced the empty default is the
# DIRECT CAUSE of the ~68 h unanswered alert of 2026-12-24: ns/jolarca-hv02/{312,313,314}
# were receiving nightly snapshots the whole time and appeared in NEITHER list, so nothing
# watched them. The list was maintained by a human remembering to edit a script, and it was
# wrong within weeks of being written. See changes/CHG-pbs01-fresh-groups-jolarca-hv02.md.
#
# DERIVATION, NOT ENUMERATION (2026-12-24). FRESH_GROUPS is now derived from the datastore
# below, scoped to the namespaces that are declared to have live producers. Adding a guest to
# a vzdump job creates its group on pbs-store, and it is now under an RPO assertion from the
# first snapshot onward — no edit to this file required. The hand-maintained surface shrinks
# from one entry PER GUEST (14 and growing) to one entry PER PRODUCER PLANE (3, stable).
#
# WHY NOT DERIVE FROM SNAPSHOT RECENCY. Gate 5 below asserts "the newest snapshot is younger
# than RPO_MAX_HOURS". If membership were derived from that same age test, a producer that
# stopped writing would simply LEAVE FRESH_GROUPS and gate 5 would go quiet — the assertion
# would be circular and the exact failure it exists to catch would be unobservable. Presence
# of the group is therefore the trigger; arrival time stays the verdict.
#
# WHY NOT DERIVE FROM THE VZDUMP JOB SET ITSELF. That is the authoritative source of intent,
# and it is UNREACHABLE from here: pbs01 has no SSH path to the nodes (measured rc=255 on
# hv02 / 10.60.60.21), no /etc/proxmox-backup/remote.cfg and no sync_job — the dataflow is
# push-only, node -> pbs01. Deriving from jobs.cfg would need a new credential and a node-side
# publisher, which is a different change class. Presence under a declared producer namespace is
# the strongest intent signal obtainable on this host without inventing access.
PRODUCER_NAMESPACES="${PRODUCER_NAMESPACES:-jol-hv02 jolarca-hv02 jolarca-hv03 custos-hv02}"
# Groups present on the store that are deliberately NOT under an RPO assertion because they were
# authorized for erasure (docs/compliance/erasure-log.md). Excluded from the derivation; if one
# of these still holds data it is reported by gate 5c as retired-but-present, not as fresh.
ERASURE_LOGGED_GROUPS="${ERASURE_LOGGED_GROUPS:-}"
# Declared-but-not-yet-landed groups. The derivation can only see what HAS arrived, so it loses
# gate 5's "group is absent — that entity has NO off-host copy" verdict for a producer whose
# FIRST backup has not happened yet. Add such a group here at job-creation time and remove it
# once it lands; unlike the old list this is a temporary, self-clearing entry, not steady state.
FRESH_EXTRA_GROUPS="${FRESH_EXTRA_GROUPS:-}"
# Set to 0 to fall back to a hand-supplied FRESH_GROUPS (fixtures and incident triage do this).
FRESH_DERIVE="${FRESH_DERIVE:-1}"
FRESH_GROUPS="${FRESH_GROUPS-}"

# Groups whose producer no longer exists BUT whose archive is retained as evidence: the
# assertion is EXISTENCE + NON-SHRINK, never age.
# ⚠ RETIRED-EMPTY 2026-12-21. All five former entries (ns/jol-hv01/vm/{100,101,102},
#   ns/jol-hv01/host/pve-prod-hv01, ns/jol-llm/host/llm-prod-lt01) were DESTROYED by the
#   operator's full-wipe disposition of pve-prod-hv01 and llm-prod-lt01 — source, the
#   custodian's retained copies, AND the physical drives removed ("it will never exist
#   again"). With the archives intentionally gone, keeping them here would fire
#   "FROZEN group ABSENT — retained evidence deleted" on every run = permanent cry-wolf.
#   This is an AUTHORIZED erasure, not an unauthorized retention gap; the disposition and
#   its SOC 2 CC7.2 / GDPR Art.9 consequence are recorded in docs/compliance/erasure-log.md.
#   Re-populate ONLY if a NEW plane is decommissioned while its archive is deliberately kept.
FROZEN_GROUPS="${FROZEN_GROUPS:-}"
# Snapshot counts are recorded between runs so a SHRINK is detectable. Age is reported
# as info only. Limitation, stated rather than hidden: deleting this state file resets
# shrink detection to "no baseline" until the next run re-establishes it.
# LOG_DIR is defined HERE (before FROZEN_STATE) because `set -u` aborts on any
# forward reference — the previous ordering read LOG_DIR before assignment and killed
# the script at line 86 the first time it actually ran on pbs01 (it had only ever been
# exercised by the fixture, which pre-exports LOG_DIR). Honour an env override.
LOG_DIR="${LOG_DIR:-/var/log/jol-pbs01}"
FROZEN_STATE="${LOG_DIR}/frozen-groups.state"

RPO_MAX_HOURS="${RPO_MAX_HOURS:-26}"
POOL_ALERT_PCT="${POOL_ALERT_PCT:-70}"
GC_PENDING_ALERT_G="${GC_PENDING_ALERT_G:-50}"
CHRONY_MAX_SOURCES_OFFLINE="${CHRONY_MAX_SOURCES_OFFLINE:-0}"
CHRONY_MAX_OFFSET_S="${CHRONY_MAX_OFFSET_S:-1}"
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

# --- Derivation of FRESH_GROUPS from archived presence ---------------------
# Scoped to PRODUCER_NAMESPACES, never the datastore root (walking the root descends into
# .chunks/). Depth is expressed by path construction, not by -mindepth/-maxdepth: those are
# relative to the find START path and silently yield empty sets when the start changes.
derive_fresh_groups() {
    local ns t g grp skip out=""
    for ns in $PRODUCER_NAMESPACES; do
        for t in vm host; do
            [[ -d "${BACKUP_ROOT}/ns/${ns}/${t}" ]] || continue
            for g in "${BACKUP_ROOT}/ns/${ns}/${t}"/*/; do
                [[ -d "$g" ]] || continue
                grp="ns/${ns}/${t}/$(basename "${g%/}")"
                skip=0
                for e in $ERASURE_LOGGED_GROUPS; do
                    [[ "$grp" == "$e" ]] && skip=1
                done
                (( skip )) || out="${out} ${grp}"
            done
        done
    done
    printf '%s' "${out# }"
}

if [[ "$FRESH_DERIVE" == "1" && -z "${FRESH_GROUPS// /}" ]]; then
    FRESH_GROUPS="$(derive_fresh_groups)"
    [[ -n "${FRESH_EXTRA_GROUPS// /}" ]] && FRESH_GROUPS="${FRESH_GROUPS} ${FRESH_EXTRA_GROUPS}"
    info "gate 5: FRESH_GROUPS derived from ${BACKUP_ROOT} over namespaces [${PRODUCER_NAMESPACES}]" \
         "-> $(printf '%s' "$FRESH_GROUPS" | wc -w) group(s)"
fi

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
#   run read GREEN. An absence of measurement rendered as a number — gate 10's dead branch and
#   gate 13's decay-to-zero in a third costume. `status` carries NO timestamp at all, so it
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
# Three states must never collapse into one another:
#   present    — the verb answered a non-empty JSON array carrying "id" fields.
#   absent     — the verb answered [] : the job genuinely does not exist.
#   unverified — the verb failed, printed nothing, or returned something this parser
#                cannot read. We do not know, and "we do not know" is not "there is none".
# The previous form piped the verb through grep -o | wc -l under 2>/dev/null, so a failed
# query produced the string 0 and the watchdog raised CRITICAL "no prune job on pbs-store"
# — a confident wrong answer about retention on a backup host, and the same class of error
# as the 68 h silent window this script exists to prevent. The GC gate above already uses
# the correct discipline ("UNVERIFIED (not assumed scheduled)"); this brings gate 4 in line.
classify_job_list() {
    local verb="$1" out compact
    CL_STATE="unverified"; CL_COUNT=0; CL_REASON="unknown"
    out="$(proxmox-backup-manager "$verb" list --output-format json 2>/dev/null)" || out=""
    if [[ -z "$out" ]]; then CL_REASON="$verb list failed or returned no output"; return; fi
    compact="$(printf "%s" "$out" | tr -d "[:space:]")"
    if [[ "$compact" == "[]" ]]; then CL_STATE="absent"; CL_REASON="$verb list is an empty array"; return; fi
    if [[ "$compact" != "["* ]]; then CL_REASON="$verb list is not a JSON array"; return; fi
    CL_COUNT="$(printf "%s" "$out" | grep -o "\"id\"" | wc -l | tr -d " ")"
    if [[ "$CL_COUNT" =~ ^[0-9]+$ ]] && (( CL_COUNT > 0 )); then CL_STATE="present"; return; fi
    CL_REASON="$verb list is non-empty but carries no id field (schema changed?)"
}
if have proxmox-backup-manager; then
    classify_job_list prune-job
    case "$CL_STATE" in
        present)    info "jobs: prune=${CL_COUNT}" ;;
        absent)     alert "no prune job on ${DATASTORE} — snapshots accumulate until the pool fills (retention undefined)" ;;
        unverified) alert "cannot read prune-job list on ${DATASTORE} — ${CL_REASON}; retention state UNVERIFIED (not assumed absent)" ;;
    esac
    classify_job_list verify-job
    case "$CL_STATE" in
        present)    info "jobs: verify=${CL_COUNT}" ;;
        absent)     alert "no verify job on ${DATASTORE} — backup readability is never proven, only assumed (A.8.13)" ;;
        unverified) alert "cannot read verify-job list on ${DATASTORE} — ${CL_REASON}; integrity state UNVERIFIED (not assumed absent)" ;;
    esac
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
if [[ -z "${FROZEN_GROUPS// /}" ]]; then
    info "gate 5b: no groups under a frozen-retention assertion — every former retained producer (ns/jol-hv01/*, ns/jol-llm/*) was destroyed by the 2026-12-21 full-wipe disposition (source + custodian copies + drives removed; see docs/compliance/erasure-log.md). Intentional erasure, NOT a silent-green gap; re-add a group here only if a future plane is retired while its archive is kept."
fi

# --- 5c. Coverage cross-check: every archived group is asserted ---------------
# Self-audits the FRESH_GROUPS / FROZEN_GROUPS lists against what is ACTUALLY on the
# datastore. A group that has landed (so a producer exists and is writing nightly) but
# appears in NEITHER list is monitored by nobody — its backups could silently stop and no
# gate would notice. This is the mirror of the born-unprotected rule (7d9acfc): a guest
# added to a job creates a group here; if nobody also adds it to FRESH_GROUPS, monitoring
# has a hole. Enumeration is scoped to ns/*/ (never the datastore root — it walks .chunks/).
PRESENT=""
for nsd in "${BACKUP_ROOT}"/ns/*/; do
    [[ -d "$nsd" ]] || continue
    nsn="$(basename "$nsd")"
    for t in vm host; do
        for g in "${nsd}${t}"/*/; do
            [[ -d "$g" ]] || continue
            PRESENT="${PRESENT} ns/${nsn}/${t}/$(basename "$g")"
        done
    done
done
ASSERTED=" ${FRESH_GROUPS} ${FROZEN_GROUPS} "
for grp in $PRESENT; do
    case "$ASSERTED" in
        *" $grp "*) ;;
        *) alert "archived group ${grp} is present on ${DATASTORE} but appears in NEITHER FRESH_GROUPS nor FROZEN_GROUPS — its backups are unmonitored; add it to FRESH_GROUPS (live producer) or retire it via an erasure-log entry" ;;
    esac
done
[[ -n "${PRESENT// /}" ]] && info "gate 5c: ${PRESENT## } — cross-checked against FRESH+FROZEN"

# --- 5d. A declared producer plane must still be represented ----------------
# The derivation fixes "born unprotected", but it introduces the opposite failure: a group
# that is DELETED from the store (job removed, then retention prunes it) silently leaves
# FRESH_GROUPS and no gate fires. This gate asserts the only durable claim this host can
# make about intent — that each declared producer namespace still has data here. It is scoped
# per namespace, not per guest, so it costs no maintenance as guests come and go.
# Tolerates PRODUCER_NAMESPACES being unset so the extracted gate region stays runnable in
# fixtures that supply only the gate inputs.
for ns in ${PRODUCER_NAMESPACES:-}; do
    ns_n=0
    for t in vm host; do
        for g in "${BACKUP_ROOT}/ns/${ns}/${t}"/*/; do
            [[ -d "$g" ]] && ns_n=$((ns_n + 1))
        done
    done
    if (( ns_n == 0 )); then
        alert "declared producer namespace ${ns} has ZERO archived groups on ${DATASTORE} — its vzdump jobs are gone or retention pruned everything; no backup from that plane is under an RPO assertion any more"
    else
        info "gate 5d: namespace ${ns} -> ${ns_n} archived group(s) under assertion"
    fi
done

# Cross-check each derived group's recorded owner against a live token. Snapshot arrival is
# evidence a credential WORKS; this asks the converse — whether the principal the data
# attributes itself to still exists. A group written by a principal that has since been
# removed is orphaned data with no owner to triage it. WARN, not CRITICAL: revocation is
# routinely a deliberate act while archived data legitimately outlives it.
if [[ -r /etc/proxmox-backup/token.shadow ]]; then
    for grp in $FRESH_GROUPS; do
        own="$(cat "${BACKUP_ROOT}/${grp}/owner" 2>/dev/null || echo '')"
        [[ -n "$own" ]] || { warn "group ${grp} has no owner file — attribution UNVERIFIED"; continue; }
        grep -qF "\"${own}\"" /etc/proxmox-backup/token.shadow || \
            warn "group ${grp} is attributed to ${own}, which holds no entry in token.shadow — an archived producer with no live credential; confirm it is intended or move it to FROZEN_GROUPS/erasure log"
    done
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
