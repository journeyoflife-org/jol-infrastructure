#!/usr/bin/env bash
# =============================================================================
# test-pbs01-gate10.sh — fixtures for gate 10 of pbs01-health-check.sh (IPMI/BMC).
#
# WHY THIS FILE EXISTS. pbs01 holds every off-host copy in the fleet and its watchdog
# had ten gates, all of them PBS/application, and no hardware coverage at all — while
# in-band IPMI worked. pbs01 itself then died for 21 h 47 m (journalctl boot -1 ends
# 2026-11-10 13:59:23 EET, boot 0 starts 2026-11-11 11:46:28 EET, `last -x` marks the session
# `crash`), leaving a SEL entry `Power Supply #0x09 | Failure detected | Asserted` stamped
# ~27 s AFTER its journal stopped. No existing gate could have seen it. Gate 10 must therefore
# be proven to react to a NEW SEL event, to a CLEARED SEL, and to a BMC that has stopped
# answering — and to stay quiet about the nine historical entries it will meet on its first run.
#
# THE CENTRAL HONESTY REQUIREMENT, which is what most of these cases test: an absence
# must never be rendered as a pass. The SEL/chassis path is the reliable one (measured
# 2026-11-12: `chassis status` 2 s, `sel info` 2 s, `sel list` 8 s all rc=0; `sel elist`,
# `sdr list`, `sdr elist` rc=124 at 45 s and `sensor list` streams 33 rows then never exits
# even at 120 s), so 10a-10c never touch the SDR walk, and 10d reads numeric values from the
# collector's cache FILE rather than from the BMC. A chassis line that is simply NOT PRESENT
# must alert rather than be read as `false`. Gate 3 learned the same lesson from
# `pending-bytes` printing 0 for "never measured".
#
# Convention (same as test-pbs01-gate3.sh): the gate body is EXTRACTED from the real
# script between its `# --- 10.` marker and the completion marker, then SOURCED, so a
# fixture can never drift from what ships. Empty extraction aborts rc=2 rather than
# passing on nothing. `ipmitool`/`timeout` are stubbed with shell functions.
#
#   ./test-pbs01-gate10.sh                      # against the working tree
#   ./test-pbs01-gate10.sh /path/to/other.sh    # negative control (pre-fix)
#
# Exit: 0 all cases behaved, 1 a case failed, 2 the gate could not be extracted.
# Read-only; no host access, no ipmitool, no credentials (CI-safe).
# =============================================================================
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TARGET="${1:-$HERE/../pbs01-health-check.sh}"
[[ -f "$TARGET" ]] || { echo "FAIL: watchdog under test not found: $TARGET"; exit 2; }

PASS=0; FAIL=0
ok()  { printf '  ok   %s\n' "$1"; PASS=$((PASS+1)); }
bad() { printf '  FAIL %s\n' "$1"; FAIL=$((FAIL+1)); }
check(){ # <description> <expected> <actual>
    if [[ "$2" == "$3" ]]; then ok "$1"; else bad "$1 — want [$2] got [$3]"; fi
}

# -----------------------------------------------------------------------------
# extract gate 10 exactly as shipped
# -----------------------------------------------------------------------------
GATE="$(awk '
    /^# --- 10\. / { f=1 }
    f && /^info "=== PBS01 HEALTH CHECK COMPLETE/ { exit }
    f { print }' "$TARGET")"

[[ -n "$GATE" ]] || { echo "FAIL: extracted an EMPTY gate 10 — the fixture would be testing nothing"; exit 2; }
printf 'gate 10 extracted: %s lines\n' "$(printf '%s\n' "$GATE" | grep -c '')"
(( $(printf '%s\n' "$GATE" | grep -c '') >= 20 )) || { echo "FAIL: gate 10 extraction is implausibly short"; exit 2; }

# The extraction must be the gate itself, not prose that happens to mention it.
printf '%s\n' "$GATE" | grep -q 'ipmitool -I open chassis status' \
    || { echo "FAIL: extraction does not contain the live chassis probe"; exit 2; }

# -----------------------------------------------------------------------------
# the two fixtures, transcribed from the MEASURED pbs01 output of 2026-11-12.
# Label spacing is preserved exactly, because the parser is keyed on it.
# -----------------------------------------------------------------------------
read -r -d '' CHASSIS_OK <<'EOF'
System Power         : on
Power Overload       : false
Power Interlock      : inactive
Main Power Fault     : false
Power Control Fault  : false
Power Restore Policy : previous
Last Power Event     : 
Chassis Intrusion    : inactive
Front-Panel Lockout  : inactive
Drive Fault          : false
Cooling/Fan Fault    : false
Front Panel Control  : none
EOF

read -r -d '' CHASSIS_PSU_DEAD <<'EOF'
System Power         : on
Power Overload       : false
Main Power Fault     : true
Power Restore Policy : previous
Drive Fault          : false
Cooling/Fan Fault    : false
EOF

# Same shape, but the Drive Fault line is simply gone. A naive parser that defaults
# missing labels to false reports this as healthy while asserting nothing.
read -r -d '' CHASSIS_TRIMMED <<'EOF'
System Power         : on
Power Overload       : false
Main Power Fault     : false
Cooling/Fan Fault    : false
EOF

read -r -d '' SELINFO_BASE <<'EOF'
SEL Information
Version          : 1.5 (v1.5, v2 compliant)
Entries          : 9
Free Space       : 1015 bytes 
Percent Used     : 12%
Last Add Time    : 11/10/2026 01:59:50 PM EET
Last Del Time    : 06/30/2026 07:04:53 PM EEST
Overflow         : false
Supported Cmds   : 'Reserve' 
EOF

read -r -d '' SELINFO_GREW <<'EOF'
SEL Information
Entries          : 10
Percent Used     : 14%
Last Add Time    : 11/12/2026 09:04:11 AM EET
Last Del Time    : 06/30/2026 07:04:53 PM EEST
Overflow         : false
EOF

read -r -d '' SELINFO_CLEARED <<'EOF'
SEL Information
Entries          : 1
Percent Used     : 2%
Last Add Time    : 11/12/2026 09:10:00 AM EET
Last Del Time    : 11/12/2026 09:12:00 AM EET
Overflow         : false
EOF

read -r -d '' SELINFO_WRAPPED <<'EOF'
SEL Information
Entries          : 2
Percent Used     : 100%
Last Add Time    : 11/12/2026 09:20:00 AM EET
Last Del Time    : 06/30/2026 07:04:53 PM EEST
Overflow         : true
EOF

read -r -d '' SEL_LIST <<'EOF'
   1 | 05/07/2011 | 12:47:14 AM EEST | Power Supply #0x08 | Failure detected | Asserted
   2 | 05/07/2011 | 01:56:45 AM EEST | Power Supply #0x09 | Failure detected | Asserted
   9 | 11/10/2026 | 01:59:50 PM EET | Power Supply #0x09 | Failure detected | Asserted
  10 | 11/12/2026 | 09:04:11 AM EET | Power Supply #0x09 | Failure detected | Asserted
EOF

# -----------------------------------------------------------------------------
# run_gate — source the shipped gate against a stubbed environment.
#   $1 = chassis text ("" = BMC silent)   $2 = sel info text   $3 = sel list text
# State is preserved between calls the same way the real /var/log dir preserves it.
# SC2317: every stub below IS called, from the gate body that gets sourced a few lines
# down — shellcheck cannot follow `source <(...)`. Same suppression the other fixtures use.
# shellcheck disable=SC2317
run_gate() {
    local c_out="$1" s_out="$2" l_out="$3"
    (
        ALERTS=0; WARNINGS=0
        # shellcheck disable=SC2034  # read by the sourced gate as IPMI_STATE="${LOG_DIR}/..."
        LOG_DIR="$STATE_HOME"
        # shellcheck disable=SC2034  # read by the sourced gate as PROM_CACHE="${PROM_CACHE:-...}"
        PROM_CACHE="$CACHE"
        alert() { ALERTS=$((ALERTS+1)); printf 'CRITICAL: %s\n' "$1" >>"$RUN_LOG"; }
        warn()  { WARNINGS=$((WARNINGS+1)); printf 'WARN: %s\n'   "$1" >>"$RUN_LOG"; }
        info()  { printf 'INFO: %s\n' "$1"  >>"$RUN_LOG"; }
        have()  { [[ "$1" == ipmitool || "$1" == timeout ]]; }
        probe_missing() { alert "probe unavailable: $1"; }
        # `timeout` is stubbed to discard its duration and exec the real command, so the
        # gate keeps its production call shape verbatim.
        timeout() { shift; "$@"; }
        ipmitool() {
            case "$*" in
                *chassis*status*) [[ -n "$c_out" ]] && printf '%s\n' "$c_out"; return 0 ;;
                *"sel info"*)     [[ -n "$s_out" ]] && printf '%s\n' "$s_out"; return 0 ;;
                *"sel list"*)     [[ -n "$l_out" ]] && printf '%s\n' "$l_out"; return 0 ;;
            esac
            return 0
        }
        # shellcheck disable=SC1090  # the gate is sourced on purpose, from the real file
        source <(printf '%s\n' "$GATE")
        printf '%s %s\n' "$ALERTS" "$WARNINGS" >>"$RUN_LOG"
    )
    # last line of the run log is the "<alerts> <warns>" tally
    tail -1 "$RUN_LOG"
}

tally() { run_gate "$1" "$2" "$3" | awk '{print $1" "$2}'; }

TMPROOT="$(mktemp -d)"
trap 'rm -rf "$TMPROOT"' EXIT
STATE_HOME="$TMPROOT"; RUN_LOG="$TMPROOT/run.log"

# 10d consumes the collector's cache, so the fixture supplies one. Content is transcribed
# from the real /var/lib/prometheus/node-exporter/ipmitool_sensor.prom captured on pbs01
# 2026-11-12T13:12Z (two supplies delivering, four fan blocks, seven zeroed temperature
# sensors). It is written fresh for every group so that 10d is a silent no-op unless a case
# deliberately changes it — a gate under test must not perturb the other groups' tallies.
CACHE="$TMPROOT/ipmitool_sensor.prom"
make_cache() {
    cat >"$CACHE" <<'EOF'
# TYPE node_ipmi_power_watts gauge
node_ipmi_power_watts{sensor="Power Supply 1"} 35.000000
node_ipmi_power_watts{sensor="Power Supply 2"} 60.000000
node_ipmi_power_watts{sensor="Power Meter"} 196.000000
# TYPE node_ipmi_percent gauge
node_ipmi_percent{sensor="Fan Block 1"} 47.432000
node_ipmi_percent{sensor="Fan Block 2"} 47.040000
node_ipmi_percent{sensor="Fan Block 3"} 47.040000
node_ipmi_percent{sensor="Fan Block 4"} 47.040000
# TYPE node_ipmi_temperature_celsius gauge
node_ipmi_temperature_celsius{sensor="Temp 1"} 9.000000
node_ipmi_temperature_celsius{sensor="Temp 2 (CPU 1)"} 40.000000
node_ipmi_temperature_celsius{sensor="Temp 27"} 0.000000
EOF
}
make_cache

printf '\ngroup 1: arming must not cry wolf, and must not silently pass either\n'
# First run against the nine historical entries: the known PSU fault is a change-
# controlled finding, not a perpetual CRITICAL that trains the operator to ignore gate 10.
r="$(tally "$CHASSIS_OK" "$SELINFO_BASE" "$SEL_LIST")"
check "first run raises no CRITICAL for historical SEL entries" "0 1" "$r"
grep -q 'armed' "$RUN_LOG" || bad "first run did not record that it was arming a baseline"
check "baseline persisted" "sel_entries=9" "$(grep '^sel_entries=' "$STATE_HOME/ipmi.state")"

printf '\ngroup 2: a healthy chassis is a pass, not a warning\n'
: >"$RUN_LOG"; rm -f "$STATE_HOME/ipmi.state"
tally "$CHASSIS_OK" "$SELINFO_BASE" "$SEL_LIST" >/dev/null     # arm
r="$(tally "$CHASSIS_OK" "$SELINFO_BASE" "$SEL_LIST")"          # then evaluate
check "all-false flags with unchanged SEL" "0 0" "$r"

printf '\ngroup 3: SEL growth must be read from the ID column and classified\n'
r="$(tally "$CHASSIS_OK" "$SELINFO_GREW" "$SEL_LIST")"
check "a new Power Supply assert is CRITICAL" "1 0" "$r"
grep -q 'grew by 1 entry' "$RUN_LOG" || bad "growth was not reported with its size"
grep -q '#0x09' "$RUN_LOG" || bad "the alert does not quote the offending SEL line"
# The other half of the classification, and the half this gate's documentation promises:
# a new record OUTSIDE the power/failure class must still be VISIBLE. Without this check
# the code could drop every non-PSU event silently and still pass the assertion above — a
# WARN is what turns "an unknown event class is never silent" from intention into claim.
: >"$RUN_LOG"; rm -f "$STATE_HOME/ipmi.state"
read -r -d '' SEL_LIST_OTHER <<'EOF'
   1 | 05/07/2011 | 12:47:14 AM EEST | Power Supply #0x08 | Failure detected | Asserted
   9 | 11/10/2026 | 01:59:50 PM EET | Power Supply #0x09 | Failure detected | Asserted
  10 | 11/12/2026 | 09:04:11 AM EET | Event Logging Disabled #0x0c | Log area reset/cleared | Asserted
EOF
tally "$CHASSIS_OK" "$SELINFO_BASE" "$SEL_LIST" >/dev/null
r="$(tally "$CHASSIS_OK" "$SELINFO_GREW" "$SEL_LIST_OTHER")"
check "a non-power new SEL record warns instead of staying silent" "0 1" "$r"
grep -q 'no power/failure class' "$RUN_LOG" || bad "the WARN does not name its class"

printf '\ngroup 4: SEL shrinkage must distinguish deletion from wrap\n'
: >"$RUN_LOG"; rm -f "$STATE_HOME/ipmi.state"
tally "$CHASSIS_OK" "$SELINFO_BASE" "$SEL_LIST" >/dev/null
r="$(tally "$CHASSIS_OK" "$SELINFO_CLEARED" "$SEL_LIST")"
check "a cleared SEL is CRITICAL" "1 0" "$r"
grep -q 'CLEARED' "$RUN_LOG" || bad "a cleared SEL was not named as a clear"
: >"$RUN_LOG"; rm -f "$STATE_HOME/ipmi.state"
tally "$CHASSIS_OK" "$SELINFO_BASE" "$SEL_LIST" >/dev/null
r="$(tally "$CHASSIS_OK" "$SELINFO_WRAPPED" "$SEL_LIST")"
# 2 CRITICAL (count fell with no delete = wrap, plus the Overflow flag) and 1 WARN
# (Percent Used 100 >= 90). The WARN is correct behaviour, so it is asserted, not hidden.
check "an overflowed SEL is CRITICAL and near-full is flagged" "2 1" "$r"
grep -q 'OVERFLOW' "$RUN_LOG" || bad "the overflow flag was not reported"
grep -q 'wrapped' "$RUN_LOG" || bad "the entry-count fall was not reported as a wrap"

printf '\ngroup 5: live chassis fault flags must alert, including the exact labels\n'
: >"$RUN_LOG"; rm -f "$STATE_HOME/ipmi.state"
tally "$CHASSIS_PSU_DEAD" "$SELINFO_BASE" "$SEL_LIST" >/dev/null
r="$(tally "$CHASSIS_PSU_DEAD" "$SELINFO_BASE" "$SEL_LIST")"
check "Main Power Fault true is CRITICAL" "1 0" "$r"
# The label on this ESM is `Cooling/Fan Fault`, NOT Cooling-Fan Fault. Getting this
# wrong is a silent never-matching parser, so it is asserted with a live true value.
: >"$RUN_LOG"; rm -f "$STATE_HOME/ipmi.state"
read -r -d '' CHASSIS_FAN_FAIL <<'EOF'
System Power         : on
Main Power Fault     : false
Drive Fault          : false
Cooling/Fan Fault    : true
EOF
tally "$CHASSIS_FAN_FAIL" "$SELINFO_BASE" "$SEL_LIST" >/dev/null
r="$(tally "$CHASSIS_FAN_FAIL" "$SELINFO_BASE" "$SEL_LIST")"
check "Cooling/Fan Fault true is CRITICAL (exact ESM label)" "1 0" "$r"
: >"$RUN_LOG"; rm -f "$STATE_HOME/ipmi.state"
read -r -d '' CHASSIS_INTRUSION <<'EOF'
System Power         : on
Main Power Fault     : false
Drive Fault          : false
Cooling/Fan Fault    : false
Chassis Intrusion    : active
EOF
tally "$CHASSIS_INTRUSION" "$SELINFO_BASE" "$SEL_LIST" >/dev/null
r="$(tally "$CHASSIS_INTRUSION" "$SELINFO_BASE" "$SEL_LIST")"
check "an open chassis is CRITICAL (A.7 physical security)" "1 0" "$r"

printf '\ngroup 6: ABSENCE must never be rendered as a pass\n'
# Drive Fault is missing from this response. The gate must say it did not evaluate.
: >"$RUN_LOG"; rm -f "$STATE_HOME/ipmi.state"
tally "$CHASSIS_TRIMMED" "$SELINFO_BASE" "$SEL_LIST" >/dev/null
r="$(tally "$CHASSIS_TRIMMED" "$SELINFO_BASE" "$SEL_LIST")"
check "a missing Drive Fault line alerts instead of reading false" "1 0" "$r"
grep -q 'DriveFault' "$RUN_LOG" || bad "the gate did not name which flag it could not read"
# sel info answers but without an Entry Count — the gate 3 pending-bytes failure mode.
: >"$RUN_LOG"; rm -f "$STATE_HOME/ipmi.state"
tally "$CHASSIS_OK" "$SELINFO_BASE" "$SEL_LIST" >/dev/null
r="$(tally "$CHASSIS_OK" 'SEL Information
Version          : 1.5' "$SEL_LIST")"
check "sel info with no Entry Count alerts as UNVERIFIED" "1 0" "$r"

printf '\ngroup 7: a BMC that stops answering is blindness, and must be counted\n'
# Arm on a good read FIRST, because the point of this group is that the baseline
# SURVIVES the blind window: if a silent run erases sel_entries, the next good read
# re-arms as if for the first time and every event inside the outage is lost silently.
: >"$RUN_LOG"; rm -f "$STATE_HOME/ipmi.state"
tally "$CHASSIS_OK" "$SELINFO_BASE" "$SEL_LIST" >/dev/null
check "baseline armed before the blind window" "sel_entries=9" "$(grep '^sel_entries=' "$STATE_HOME/ipmi.state")"
check "miss 1 is a WARN, not an alert (known KCS contention)" "0 1" "$(tally '' '' '')"
check "miss 2 is still a WARN" "0 1" "$(tally '' '' '')"
r="$(tally '' '' '')"
check "miss 3 is CRITICAL — hardware state is unmonitored" "1 0" "$r"
check "SEL baseline survives a blind run" "sel_entries=9" "$(grep '^sel_entries=' "$STATE_HOME/ipmi.state")"
check "the blind streak resets on a good read" "bmc_fails=0" "$(grep '^bmc_fails=' <(tally "$CHASSIS_OK" "$SELINFO_BASE" "$SEL_LIST" >/dev/null; cat "$STATE_HOME/ipmi.state"))"

printf '\ngroup 8: the gate must not call the probes that are known to hang\n'
# Strip comment lines first. The gate DOCUMENTS `sel elist` and `sdr list` in its header
# precisely because they hang, and matching prose would report the documentation as a
# call site — a false positive that trains whoever runs this to distrust group 8.
GATE_CODE="$(printf '%s\n' "$GATE" | grep -vE '^[[:space:]]*#')"
for doomed in 'sel elist' 'sdr list' 'sdr elist' 'sensor' 'sensor reading'; do
    if printf '%s\n' "$GATE_CODE" | grep -qE "ipmitool .*${doomed}"; then
        bad "gate 10 calls '${doomed}' — measured to hang on this ESM (rc=124)"
    else
        ok "gate 10 never calls '${doomed}'"
    fi
done
# Every external call must be bounded: the workstation pull budgets 180 s in total.
UNCAPPED="$(printf '%s\n' "$GATE_CODE" | grep -E '^\s*(CHASSIS|SELINFO|NEWSEL)=' | grep -vc 'timeout ' || true)"
check "every IPMI probe in gate 10 is wrapped in timeout" "0" "$UNCAPPED"
# ...and the budgets must actually fit the pull, not merely exist.
for v in IPMI_T_SHORT IPMI_T_SEL; do
    n="$(printf '%s\n' "$GATE_CODE" | sed -n "s/^${v}=//p" | head -1)"
    # if/else rather than `[[ ]] && ok || bad`: with the chain, a FAILING ok() would
    # also print bad() and double-count the case.
    if [[ -n "$n" && "$n" -le 60 ]]; then
        ok "${v}=${n}s fits the 180s pull budget"
    else
        bad "${v} is unset or exceeds 60s (got '${n:-unset}')"
    fi
done

printf '\ngroup 9: no temperature may be consumed, and no limit may be invented\n'
# Rewritten 2026-11-12. The first version of this guard rejected ANY `node_ipmi_` string, so
# when 10d began parsing the collector cache for PSU watts it failed on legitimate code — an
# over-broad guard is one edit away from being switched off, which is how gate honesty dies.
# The invariant was never "no numbers"; it is "no number compared to a limit nobody calibrated".
# The SDR walk does not complete under a timeout here, so the collector cache carries values
# WITHOUT their limit columns: `Temp 2 (CPU 1)` reads 40.000 (its own non-critical point per a
# one-off `sensor list`) while coretemp says 13-23 °C. Any °C threshold copied into this gate
# would be fiction, so it is forbidden structurally, in four parts:
if printf '%s\n' "$GATE_CODE" | grep -q 'node_ipmi_temperature_celsius'; then
    bad "gate 10 reads a temperature value at all — this ESM gives no usable limit for it"
else
    ok "gate 10 consumes no temperature metric"
fi
if printf '%s\n' "$GATE_CODE" | grep -qE 'TEMP_ALERT|TEMP_MAX|FAN_MIN|FAN_MAX|threshold_c|°C *[<>]|[0-9]+ *°?C? *(<=|>=)'; then
    bad "gate 10 invents a thermal limit"
else
    ok "gate 10 defines no thermal constant"
fi
# Watts are compared to exactly one number: zero. `> 0` means "this supply is producing output", which
# is the strongest claim the channel supports — the two rails do not sum to this host's `Power Meter`
# reading, so no load-sharing inference is available from them (evidence §23g).
# Any other literal would be a calibrated assumption about power draw, which is not measured.
WATTS_TESTS="$(printf '%s\n' "$GATE_CODE" | grep -E 'x \+ 0 >' | grep -vcE 'x \+ 0 > 0' || true)"
check "the only wattage comparison is against zero" "0" "$WATTS_TESTS"
# Fan duty is INFO: a percent with no calibrated ceiling must not alert or warn.
if printf '%s\n' "$GATE_CODE" | grep -E 'node_ipmi_percent' | grep -qE 'alert|warn'; then
    bad "fan duty is alerted on — no calibrated ceiling exists for it on this host"
else
    ok "fan duty is reported, never judged"
fi

printf '\ngroup 10: 10d must read the cache, not the BMC, and must not grade staleness as health\n'
: >"$RUN_LOG"; make_cache; rm -f "$STATE_HOME/ipmi.state"
tally "$CHASSIS_OK" "$SELINFO_BASE" "$SEL_LIST" >/dev/null
r="$(tally "$CHASSIS_OK" "$SELINFO_BASE" "$SEL_LIST")"
check "both supplies delivering 35 W / 60 W is a pass, silently" "0 0" "$r"
grep -q 'BOTH supplies delivering' "$RUN_LOG" || bad "the pass does not name the measured wattage"
# Asserted against the RAW cache field (6 decimals), not a prettified number: $NF is passed
# through untouched, so this line also pins that the gate does not silently reformat a reading.
grep -q '47.432000 47.040000 47.040000 47.040000' "$RUN_LOG" || bad "fan duty was not reported for the operator to weigh"
# One supply at zero watts is the single-rail condition the whole SEL finding is about. It is
# CRITICAL even though the SEL has not grown and no chassis flag is set — 10a-10c cannot see it.
: >"$RUN_LOG"; make_cache
sed -i 's/^node_ipmi_power_watts{sensor="Power Supply 2"}.*/node_ipmi_power_watts{sensor="Power Supply 2"} 0.000000/' "$CACHE"
r="$(tally "$CHASSIS_OK" "$SELINFO_BASE" "$SEL_LIST")"
check "one supply at 0 W is CRITICAL" "1 0" "$r"
grep -q 'single rail' "$RUN_LOG" || bad "the alert does not say what is at risk"
# A supply line that vanished is NOT the same as a supply at 0 W: if BOTH channels are gone the
# metric names changed, which is blindness (WARN), not an outage. Without this case a collector
# upgrade would page every operator in the fleet.
: >"$RUN_LOG"; make_cache; sed -i '/Power Supply/d' "$CACHE"
r="$(tally "$CHASSIS_OK" "$SELINFO_BASE" "$SEL_LIST")"
check "a cache with no PSU channels warns instead of alerting" "0 1" "$r"
grep -q 'UNVERIFIED' "$RUN_LOG" || bad "the missing-metric case does not say it made no verdict"
# The asymmetric case, which the rule above actually governs: ONE channel gone, the other still
# reporting live watts. Deleting both is a rename; deleting one is ALSO what a dead supply looks
# like if the ESM drops the row instead of zeroing it — so no verdict may be claimed in either
# direction. Alerting here pages on an absence (the error this gate's own header forbids); passing
# it would hide a single rail. It must WARN, name which bay went unsighted, and say it cannot tell.
: >"$RUN_LOG"; make_cache; sed -i '/sensor="Power Supply 1"/d' "$CACHE"
r="$(tally "$CHASSIS_OK" "$SELINFO_BASE" "$SEL_LIST")"
check "one vanished PSU channel is neither a page nor a pass" "0 1" "$r"
grep -q 'UNVERIFIED' "$RUN_LOG" || bad "the partial-metric case did not declare which verdict it withheld"
grep -q 'bay1' "$RUN_LOG" || bad "the partial-metric case does not name the unsighted bay"
grep -q 'single rail' "$RUN_LOG" && bad "an absent metric was rendered as a hardware fault"
# And the reverse asymmetry must still be believed: bay 2 measured at 0 W while bay 1 is live is a
# reading, not an absence, so the CRITICAL stays.
: >"$RUN_LOG"; make_cache
sed -i 's/^node_ipmi_power_watts{sensor="Power Supply 2"}.*/node_ipmi_power_watts{sensor="Power Supply 2"} 0.000000/' "$CACHE"
rm -f "$CACHE".tmp 2>/dev/null
r="$(tally "$CHASSIS_OK" "$SELINFO_BASE" "$SEL_LIST")"
check "a measured 0 W on one rail stays CRITICAL alongside a live other rail" "1 0" "$r"
# Freshness: the collector rewrites about every 68 s. An old file is not a current reading, and
# grading it as one is the F-5/#129 failure mode with the sign flipped.
: >"$RUN_LOG"; make_cache; touch -d '11 minutes ago' "$CACHE"
r="$(tally "$CHASSIS_OK" "$SELINFO_BASE" "$SEL_LIST")"
check "an 11-minute-old cache withholds the PSU verdict" "0 1" "$r"
grep -q 'verdict withheld' "$RUN_LOG" || bad "the stale case does not say the verdict was withheld"
# Absent file (package removed / collector never ran) — blindness, never a silent pass.
: >"$RUN_LOG"; rm -f "$CACHE"
r="$(tally "$CHASSIS_OK" "$SELINFO_BASE" "$SEL_LIST")"
check "an absent cache warns instead of passing" "0 1" "$r"
# And the decisive one for the design: 10d must reach its verdict with IPMI completely silent.
# If numeric coverage depended on the BMC it would die every time the KCS bus is contended.
: >"$RUN_LOG"; make_cache; rm -f "$STATE_HOME/ipmi.state"
r="$(tally '' '' '')"
check "10d still evaluates the PSU while the BMC is silent" "0 1" "$r"
grep -q 'BOTH supplies delivering' "$RUN_LOG" || bad "the numeric gate produced no reading during the BMC-blind run — 10d is coupled to the bus it was meant to escape"

printf '\ngate 10 fixtures: %d passed, %d failed\n' "$PASS" "$FAIL"
(( FAIL == 0 )) || exit 1
exit 0
