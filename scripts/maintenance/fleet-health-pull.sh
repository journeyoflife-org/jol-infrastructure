#!/usr/bin/env bash
# =============================================================================
# fleet-health-pull.sh — operator-workstation alert PULL (layer 3 of 3)
#
# WHY: the fleet's push transport is PROVEN DEAD — PVE's only notification target
# (`mail-to-root`) bounces at Gmail with `550-5.7.1 The IP … is not authorized`
# (measured 2026-10-23T19:43Z, evidence §21b), and pbs01 has no monitoring path at
# all (its node_exporter is unscrapeable). Until a push channel with credentials is
# configured (runbook §7.2 — Telegram is the recommended fix), this is the layer
# that needs NO secret and uses only the SSH keys already in ~/.ssh/config.
#
# WHAT IT DOES: runs each host's own watchdog over SSH and raises a desktop
# notification + local log line when any of them reports CRITICAL.
#
# FAILURE MODES DESIGNED FOR (the two ways silent monitoring dies):
#   1. A host that cannot be reached is an ALERT, never a silent pass — an
#      unreachable monitor is indistinguishable from a healthy one if you treat
#      missing data as good data (this is exactly the class that hid hv01's inert
#      vzdump job for 10 weeks and pbs01's dead chrony peer).
#   2. A watchdog that returns rc=0 WITHOUT having evaluated its gates is not
#      trusted: gate coverage is sanity-checked by requiring the "HEALTH CHECK
#      COMPLETE" line in stdout (the 2026-10-23 `/cluster/tasks` bug produced a
#      permanent false CRITICAL *and* a dead staleness branch at the same time —
#      both directions must be provable).
#
# NOTIFICATION POLICY (added same day, after the first live run): notify on CHANGE of
# the alert SET, not on every run — a sticky critical stays in the log every 15 min but
# only pops once, because 96 identical dialogs a day train the operator to ignore the
# one that matters. Recovery is announced too, so "fixed" is distinguishable from
# "the monitor stopped". Digits are masked in the signature (bounce count 81 -> 82 is
# the same failure).
#
# Read-only on the remote hosts apart from their own watchdog log files.
# Exit: 0 = all hosts healthy, 1 = at least one alert or unreachable host.
# =============================================================================
set -uo pipefail

SSH_OPTS="${SSH_OPTS:--o BatchMode=yes -o ConnectTimeout=12 -o ServerAliveInterval=5}"
LOG_DIR="${LOG_DIR:-$HOME/.local/share/jol-fleet-health}"
mkdir -p "$LOG_DIR"
chmod 700 "$LOG_DIR" 2>/dev/null || true
LOG="$LOG_DIR/pull.log"
STATE="$LOG_DIR/state"           # last known-GREEN run per host -> age shown on every alert
SIG_FILE="$LOG_DIR/last-alert-signature"
NOTIFY="${NOTIFY:-1}"
ONLY="${ONLY:-}"                 # optional: run one host alias only (proof/triage)

# host alias (from ~/.ssh/config) : remote command
# The alias MUST exist in ~/.ssh/config or ssh exits 255 ("Could not resolve
# hostname") and this script reports the node permanently unreachable. Measured
# 2026-12-06: the `pve` stanza had been lost from ~/.ssh/config while the
# deployed pull binary and user timer were absent altogether, i.e. layer 3 was
# not degraded but GONE — restoring the stanzas is part of the same change as
# registering hv02. `hv02` carries no `sudo` because that node has no sudo
# binary (see hv02-health-check.sh header); a sudo-prefixed command there exits
# 127 and would read as a gate-coverage failure rather than what it is.
TARGETS=(
    # "pve" (pve-prod-hv01) REMOVED 2026-12-21: the host was fully wiped (source + the PBS
    # copies + the physical drives) and never returns — erasure-log D-4. Leaving it here would
    # fire "No route to host — monitoring blind, not green" on every 15-min cycle forever, i.e.
    # the permanent cry-wolf this file's empty-branch discipline exists to prevent. Re-add ONLY
    # if a same-named host is genuinely brought back (and re-pin its host key).
    "pbs01|/usr/local/bin/jol-pbs01-health-check.sh"
    "hv02|/usr/local/bin/jol-hv02-health-check.sh"
)

FAILURES=0
NOTES=""
FAIL_SIGS=""

log() { printf '[%s] %s\n' "$(date -u '+%Y-%m-%dT%H:%M:%SZ')" "$*" | tee -a "$LOG"; }

# Desktop notification, decoupled from its own transport: a missing/broken notify-send
# is recorded, never swallowed — otherwise this script would fail silently, the exact
# defect it exists to detect.
#
# ⚠ SUCCESS IS LOGGED TOO (added 2026-12-06). It previously was not, so the only
# evidence that a notification had ever been delivered was the ABSENCE of a failure
# line — which is not evidence, and the dedupe in the caller compounds it: once the
# signature file exists, later runs log "suppressed" and the one run that did notify
# leaves no trace. Measured 2026-12-06: pull.log held a "suppressed" line and ZERO
# delivery lines for every run since the timer was armed, so outward delivery could
# not be attested at all even though it had probably happened. That matters because
# hv02-health-check.sh gate 10 refuses to clear without positive transport proof.
# Wording is deliberately "accepted by the session bus": notify-send rc=0 proves the
# D-Bus call reached a notification daemon, NOT that a human read it — nothing on
# this side can prove the latter (§0.4).
push_note() {
    if [[ "$NOTIFY" != "1" ]]; then
        log "notify disabled (NOTIFY=${NOTIFY:-unset}) — desktop transport not attempted"
        return 0
    fi
    command -v notify-send >/dev/null 2>&1 || { log "notify-send absent — desktop transport unavailable"; return 0; }
    if notify-send -u "$1" -t 0 "$2" "$3" 2>/dev/null; then
        log "desktop notification accepted by the session bus (urgency=$1, rc=0) — a human reading it is NOT provable from here"
    else
        log "notify-send failed — desktop transport also dead"
    fi
}

# How long has this host been NOT green? An alert that cannot be triaged by age is
# usually ignored. `never` is honest: it means this host has never passed a pull.
last_ok_age() {
    local f="$STATE.$1" ts age
    [[ -r "$f" ]] || { printf 'never'; return; }
    ts="$(date -u -d "$(cat "$f")" +%s 2>/dev/null || echo '')"
    [[ -n "$ts" ]] || { printf 'unreadable'; return; }
    age=$(( ($(date -u +%s) - ts) / 3600 ))
    printf '%s h ago' "$age"
}

# --- CRITICAL record counting (pinned by tests/test-fleet-health-pull-count.sh) ---
# A CRITICAL *record* is what a watchdog's alert() prints: `[<ts>] CRITICAL: <text>`. All
# four fleet watchdogs use that shape (hv01:74, pbs01:73, workstation-capacity:187). The
# pbs01 watchdog ALSO prints a human summary — `pbs01 watchdog: 5 CRITICAL — see …` — which
# is a count of records, not a record. Counting it reported one alert that no gate raised:
# measured 2026-11-12, ALERTS.log held exactly 5 CRITICAL lines per run while the pull logged
# "6 CRITICAL(s)". A wrong count on an alerting surface is not cosmetic — the operator
# triages by the number. Matching the colon (fixed string, not regex) keeps every real
# format and excludes every summary line.
CRITICAL_RECORD='CRITICAL: '
count_criticals()  { printf '%s' "$1" | grep -cF "$CRITICAL_RECORD"; }
list_criticals()   { printf '%s' "$1" | grep -F "$CRITICAL_RECORD" | sed 's/^\[[^]]*\] *//'; }
# --- end CRITICAL record counting ---

for target in "${TARGETS[@]}"; do
    host="${target%%|*}"
    cmd="${target#*|}"
    [[ -z "$ONLY" || "$host" == "$ONLY" ]] || continue
    # Word-split the options deliberately and safely — no eval (an eval-built ssh
    # command line is an injection habit, and the remote command must stay ONE arg).
    read -r -a ssh_args <<< "$SSH_OPTS"
    # SC2029: the client-side expansion here is intentional and inert — every $cmd is a
    # fixed literal defined in TARGETS ("sudo /usr/local/bin/jol-…-check.sh"), containing
    # no client variables. It must arrive at the far side as one unparsed string so the
    # REMOTE shell resolves it (and its `sudo`). Do not "fix" this by quoting it further:
    # ssh takes everything after the hostname as the remote command, verbatim.
    # shellcheck disable=SC2029
    out="$(ssh "${ssh_args[@]}" "$host" "$cmd" 2>&1)"
    rc=$?
    if [[ $rc -eq 255 ]]; then
        # ssh's own failure code: transport/auth/DNS — and, as of 2026-12-06, also
        # a client-side config refusal. NOT a healthy host either way.
        #
        # The reason is logged with it because a bare rc=255 is undiagnosable from
        # the log alone, and that cost a full investigation: the real cause was ssh
        # refusing /etc/ssh/ssh_config.d/*.conf inside the unit's user namespace
        # ("Bad owner or permissions" — root-owned files appear as uid 65534 there),
        # i.e. the sandbox, not the network. Nothing in pull.log distinguished that
        # from a genuine outage, and the two need opposite responses.
        # First line only, truncated: ssh's errors carry no secret, but a multi-line
        # banner must not flood the alert log or the notification body.
        reason="$(printf '%s' "$out" | head -1 | cut -c1-160)"
        log "ALERT ${host}: unreachable or SSH failed (rc=255) — monitoring blind, not green (last OK: $(last_ok_age "$host"))${reason:+ — ${reason}}"
        NOTES="${NOTES}${host}: unreachable (SSH rc=255), last OK $(last_ok_age "$host")\n"
        # The signature stays `transport-dead` WITHOUT the reason: the text varies
        # with IPs and hostnames, and signing it would re-pop the desktop dialog on
        # every wording change — the churn this dedupe exists to prevent. The reason
        # is in the log, which is where triage reads it.
        FAIL_SIGS="${FAIL_SIGS}${host}|transport-dead;"
        FAILURES=$((FAILURES + 1))
        continue
    fi
    if ! printf '%s' "$out" | grep -q "HEALTH CHECK COMPLETE"; then
        log "ALERT ${host}: watchdog produced no completion marker (rc=$rc) — gate coverage UNVERIFIED (last OK: $(last_ok_age "$host"))"
        NOTES="${NOTES}${host}: watchdog completion marker missing\n"
        FAIL_SIGS="${FAIL_SIGS}${host}|no-completion-marker;"
        FAILURES=$((FAILURES + 1))
        continue
    fi
    if [[ $rc -ne 0 ]]; then
        # Display stays at 4 lines (a notification is not a report), but the DEDUP signature
        # is built from ALL records: signing only the first 4 would suppress the pop-up for a
        # 5th alert that is a different problem in a new class, which is the failure mode the
        # signature exists to prevent.
        criticals="$(list_criticals "$out" | head -4)"
        n="$(count_criticals "$out")"
        if (( n == 0 )); then
            # rc!=0 with NO recognised record means the watchdog failed WITHOUT going through
            # its alert() path, or its record format drifted from the contract pinned above.
            # Logging "0 CRITICAL(s)" here would reintroduce, in a new place, the exact
            # false-negative this rewrite exists to remove — so it is reported as its own
            # failure class and the tail of the raw output is kept as evidence.
            log "ALERT ${host}: rc=$rc produced no CRITICAL record — alert format drift or a non-gate failure (last OK: $(last_ok_age "$host"))"
            printf '%s\n' "$out" | tail -5 | tee -a "$LOG"
            NOTES="${NOTES}${host}: rc=${rc} with no CRITICAL record recognised\n"
            FAIL_SIGS="${FAIL_SIGS}${host}|rc-no-recognised-record;"
            FAILURES=$((FAILURES + 1))
            continue
        fi
        log "ALERT ${host}: ${n} CRITICAL(s) (last OK: $(last_ok_age "$host"))"
        printf '%s\n' "$criticals" | tee -a "$LOG"
        NOTES="${NOTES}${host}: ${n} CRITICAL, last OK $(last_ok_age "$host") — $(printf '%s' "$criticals" | head -1 | cut -c1-90)\n"
        # Signature = gate identity, NOT the full text: digits are masked so a bounce
        # count ticking 81 -> 82 is the SAME problem, not a new one to notify about.
        FAIL_SIGS="${FAIL_SIGS}${host}|$(list_criticals "$out" | sed -E 's/[0-9]+/N/g' | tr '\n;' '  ')"
        FAIL_SIGS="${FAIL_SIGS};"
        FAILURES=$((FAILURES + 1))
    else
        log "OK   ${host}: all gates pass"
        printf '%s\n' "$(date -u +%FT%TZ)" >"$STATE.$host"
    fi
done

if (( FAILURES > 0 )); then
    log "=== fleet health: ${FAILURES} host(s) need attention ==="
    # Notify on CHANGE only. A sticky critical must be impossible to forget but also
    # impossible to tune out: 96 identical pop-ups a day train the operator to ignore
    # the one that matters. Every run is still logged (evidence, CC7.2).
    if [[ "$FAIL_SIGS" != "$(cat "$SIG_FILE" 2>/dev/null || echo '')" ]]; then
        printf '%s\n' "$FAIL_SIGS" >"$SIG_FILE"
        push_note critical "JOL fleet health — ${FAILURES} alert(s)" "$(printf '%b' "$NOTES")"
    else
        log "same alert set as already notified — desktop notification suppressed (log still records this run)"
    fi
    exit 1
fi
if [[ -n "$ONLY" ]]; then
    # A subset run must never claim a fleet-wide result (280544fa-class honesty).
    log "=== fleet health: ${ONLY} OK — SUBSET ONLY, not a fleet-wide green (ONLY=$ONLY) ==="
    exit 0
fi
log "=== fleet health: all hosts OK ==="
# Recovery must be as loud as failure: without it the operator cannot tell "fixed"
# from "the monitor stopped".
if [[ -s "$SIG_FILE" ]]; then
    log "RECOVERED — alert set $(cat "$SIG_FILE") cleared"
    rm -f "$SIG_FILE"
    push_note normal "JOL fleet health — recovered" "All watchdog gates green (previous alert set cleared)."
fi
exit 0
