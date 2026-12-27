#!/usr/bin/env bash
# shellcheck disable=SC1091,SC2329,SC2317
# Fixture test for pbs01-health-check.sh gate 5 + 5b (frozen-group retention mode).
#
# WHY A FIXTURE: the real script has a host guard (EXPECTED_HOST=pbs01) so it cannot run
# from the custodian workstation, and running it on pbs01 would write $FROZEN_STATE into
# /var/log/jol-pbs01 — a production-host mutation for a test. The fixture reproduces the
# exact on-disk shape (each backup-group dir holds N timestamped snapshot dirs PLUS an
# `owner` entry, which is what makes a naive `ls | wc -l` over-report by one) and runs
# the ACTUAL committed gate region extracted from the script, not a copy of it.
#
# The decisive assertion is negative: the fixture's snapshots are ~26 days old, so the
# OLD logic would emit 5 STALE CRITICALs. The new logic must emit ZERO staleness alerts
# for frozen groups while still catching absence, zero-snapshot and shrink.
set -uo pipefail

# The script under test is resolved RELATIVE TO THIS FILE, with an optional positional
# override — the same convention as test-pbs01-gate10.sh. A hardcoded absolute path was the
# first version's defect: it works on this workstation and breaks in any other checkout, so
# the fixture would have gone red in CI for a reason unrelated to the gate it tests.
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SRC="${1:-$HERE/../pbs01-health-check.sh}"
if [[ ! -r "$SRC" ]]; then
    printf 'FATAL: script under test not readable at %s — the fixture would test nothing\n' "$SRC" >&2
    exit 2
fi
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

FAIL=0
PASS=0
pass() { PASS=$((PASS + 1)); printf '  PASS  %s\n' "$1"; }
fail() { printf '  FAIL  %s\n' "$1"; FAIL=$((FAIL + 1)); }

# --- Extract the real gate region ------------------------------------------
# Gate 5 + 5b only (STOP before 5c): 5c re-scans the whole ns/ tree against the lists,
# so if it were included it would react to the mutation fixtures T4-T8 and make the
# baseline "alerts=0" assertions about 5/5b meaningless. 5c gets its own isolated root below.
awk '/^# --- 5\. Freshness per group/,/^# --- 5c\./' "$SRC" \
    | sed '$d' > "$WORK/gate.sh"
if [[ ! -s "$WORK/gate.sh" ]]; then
    printf 'FATAL: could not extract gate 5/5b from %s — the fixture would test nothing\n' "$SRC" >&2
    exit 2
fi
printf 'extracted %s lines of gate 5/5b from %s\n' "$(wc -l < "$WORK/gate.sh")" "$SRC"

# --- Build the fixture: real counts, real shape -----------------------------
# Real measured counts on pbs01 (2026-12-06, read-only):
#   vm/100=9  vm/101=9  vm/102=9  host/pve-prod-hv01=9  ns/jol-llm/host/llm-prod-lt01=11
declare -A COUNTS=(
    ["ns/jol-hv01/vm/100"]=9
    ["ns/jol-hv01/vm/101"]=9
    ["ns/jol-hv01/vm/102"]=9
    ["ns/jol-hv01/host/pve-prod-hv01"]=9
    ["ns/jol-llm/host/llm-prod-lt01"]=11
)
BACKUP_ROOT="$WORK/backup-pool/pbs-store"
for grp in "${!COUNTS[@]}"; do
    mkdir -p "$BACKUP_ROOT/$grp"
    : > "$BACKUP_ROOT/$grp/owner"          # the entry that inflates a naive count
    for i in $(seq 1 "${COUNTS[$grp]}"); do
        mkdir -p "$BACKUP_ROOT/$grp/2026-11-$(printf '%02d' "$i")T00:00:0${i}Z"
    done
done

# --- Harness reproducing the script's own helpers ---------------------------
LOG_DIR="$WORK/log"
mkdir -p "$LOG_DIR"
LOG="$LOG_DIR/run.log"
ALERT_LOG="$LOG_DIR/ALERTS.log"
: > "$LOG"; : > "$ALERT_LOG"
ALERTS=0
alert() { ALERTS=$((ALERTS + 1)); printf 'CRITICAL: %s\n' "$1" | tee -a "$ALERT_LOG" "$LOG" >/dev/null; }
warn()  { printf 'WARN: %s\n' "$1" | tee -a "$LOG" >/dev/null; }
info()  { printf '%s\n' "$1" >> "$LOG"; }

RPO_MAX_HOURS=26
DATASTORE="pbs-store"
FRESH_GROUPS=""
FROZEN_GROUPS="ns/jol-hv01/vm/100 ns/jol-hv01/vm/101 ns/jol-hv01/vm/102 ns/jol-hv01/host/pve-prod-hv01 ns/jol-llm/host/llm-prod-lt01"
FROZEN_STATE="$LOG_DIR/frozen-groups.state"
export BACKUP_ROOT LOG_DIR LOG ALERT_LOG RPO_MAX_HOURS FRESH_GROUPS FROZEN_GROUPS FROZEN_STATE DATASTORE

# VACUOUS-PASS GUARD. The first version of this harness did not export DATASTORE, so the
# gate region aborted on `set -u` at the new empty-FRESH_GROUPS WARN — and every check that
# asserts the ABSENCE of an alert then "passed" while the gate had executed nothing at all.
# An absence-of-alert assertion is worthless without proof the code ran, so stderr is now
# captured and any output from the gate region is a hard failure.
GATE_ERR="$WORK/gate.err"
: > "$GATE_ERR"
run_gate() { : > "$GATE_ERR"; ( set -uo pipefail; . "$WORK/gate.sh" ) 2>>"$GATE_ERR"; }
gate_ran_clean() {
    if [[ -s "$GATE_ERR" ]]; then
        fail "gate region emitted errors — every assertion in this run is VACUOUS:"
        sed -n '1,10p' "$GATE_ERR" | sed 's/^/        /'
        return 1
    fi
    return 0
}

# === T1: baseline — no staleness alert, correct counts, owner excluded ======
printf '\n== T1 baseline: frozen groups must NOT alert on staleness ==\n'
ALERTS=0; : > "$ALERT_LOG"; : > "$LOG"
run_gate
gate_ran_clean
if grep -q 'STALE' "$ALERT_LOG"; then
    fail "T1 staleness alert fired on a frozen group (the cry-wolf regression)"
else
    pass "T1 zero STALE alerts on ~26-day-old frozen snapshots"
fi
if [[ "$ALERTS" -eq 0 ]]; then pass "T1 alerts=0 on a healthy frozen fleet"
else fail "T1 expected alerts=0, got $ALERTS"; sed -n '1,20p' "$ALERT_LOG"; fi

for grp in "${!COUNTS[@]}"; do
    want="${COUNTS[$grp]}"
    got="$(grep -o "frozen ${grp}: snapshots=[0-9]*" "$LOG" | head -1 | sed 's/.*=//')"
    if [[ "$got" == "$want" ]]; then
        pass "T1 ${grp} counted ${got} (owner entry correctly excluded)"
    else
        fail "T1 ${grp} counted '${got}', expected '${want}'"
    fi
done

if grep -q 'FRESH_GROUPS is EMPTY' "$LOG"; then
    pass "T1 empty FRESH_GROUPS emits a visible WARN (not a silent green dead branch)"
else
    fail "T1 empty FRESH_GROUPS did not warn — gate 5 became a silent dead branch"
fi

# === T2: state file written, shrink detection armed ========================
printf '\n== T2 state file persisted ==\n'
if [[ -s "$FROZEN_STATE" ]]; then
    pass "T2 frozen-groups.state written ($(wc -l < "$FROZEN_STATE") rows)"
else
    fail "T2 frozen-groups.state missing — shrink detection cannot persist"
fi

# === T3: second run with an unchanged tree must stay silent ================
printf '\n== T3 idempotence: unchanged tree, second run ==\n'
ALERTS=0; : > "$ALERT_LOG"; : > "$LOG"
run_gate
gate_ran_clean
if [[ "$ALERTS" -eq 0 ]]; then pass "T3 second run alerts=0 (no false shrink)"; else fail "T3 second run alerted: $(cat "$ALERT_LOG")"; fi
if grep -q 'no previous baseline' "$LOG"; then fail "T3 baseline was not read back"; else pass "T3 baseline read back from state file"; fi

# === T4: shrink must CRITICAL ==============================================
printf '\n== T4 shrink detection ==\n'
rmdir "$BACKUP_ROOT/ns/jol-hv01/vm/101/2026-11-09T00:00:09Z"
ALERTS=0; : > "$ALERT_LOG"; : > "$LOG"
run_gate
gate_ran_clean
if grep -q 'FROZEN group ns/jol-hv01/vm/101 SHRANK: 9 -> 8' "$ALERT_LOG"; then
    pass "T4 shrink 9 -> 8 raised CRITICAL with both counts"
else
    fail "T4 shrink not detected; ALERTS.log:"; sed -n '1,20p' "$ALERT_LOG"
fi

# === T5: growth must NOT alert (a producer writing to a frozen group) =====
printf '\n== T5 growth is info, not alert ==\n'
mkdir -p "$BACKUP_ROOT/ns/jol-hv01/vm/102/2026-11-10T00:00:01Z"
ALERTS=0; : > "$ALERT_LOG"; : > "$LOG"
run_gate
gate_ran_clean
if grep -q 'SHRANK' "$ALERT_LOG"; then fail "T5 growth misreported as shrink"; else pass "T5 growth raised no CRITICAL"; fi
if grep -q 'grew' "$LOG"; then pass "T5 growth reported as info"; else fail "T5 growth not reported at all"; fi

# === T6: absence must CRITICAL =============================================
printf '\n== T6 absent group ==\n'
rm -rf "$BACKUP_ROOT/ns/jol-llm/host/llm-prod-lt01"
ALERTS=0; : > "$ALERT_LOG"; : > "$LOG"
run_gate
gate_ran_clean
if grep -q 'FROZEN group ns/jol-llm/host/llm-prod-lt01 is ABSENT' "$ALERT_LOG"; then
    pass "T6 absent frozen group raised CRITICAL"
else
    fail "T6 absence not detected; ALERTS.log:"; sed -n '1,20p' "$ALERT_LOG"
fi

# === T7: zero-snapshot group must CRITICAL =================================
printf '\n== T7 zero snapshots ==\n'
mkdir -p "$BACKUP_ROOT/ns/jol-llm/host/llm-prod-lt01"
: > "$BACKUP_ROOT/ns/jol-llm/host/llm-prod-lt01/owner"
ALERTS=0; : > "$ALERT_LOG"; : > "$LOG"
run_gate
gate_ran_clean
if grep -q 'holds 0 snapshots' "$ALERT_LOG"; then pass "T7 zero-snapshot group raised CRITICAL"
else fail "T7 zero-snapshot not detected; ALERTS.log:"; sed -n '1,20p' "$ALERT_LOG"; fi

# === T8: a FRESH group still gets its RPO assertion ========================
printf '\n== T8 fresh-group RPO still enforced ==\n'
mkdir -p "$BACKUP_ROOT/ns/jol-hv02/vm/399/2026-10-01T00:00:01Z"
: > "$BACKUP_ROOT/ns/jol-hv02/vm/399/owner"
FRESH_GROUPS="ns/jol-hv02/vm/399"
ALERTS=0; : > "$ALERT_LOG"; : > "$LOG"
run_gate
gate_ran_clean
if grep -q 'STALE: newest snapshot in ns/jol-hv02/vm/399' "$ALERT_LOG"; then
    pass "T8 a genuinely stale FRESH group still raises STALE (RPO not silently dropped)"
else
    fail "T8 fresh-group RPO assertion lost"; sed -n '1,20p' "$ALERT_LOG"
fi

# === T9: retired-empty FROZEN_GROUPS documents the disposition, not silence ===
printf '\n== T9 retired-empty FROZEN_GROUPS (2026-12-21 full-wipe) ==\n'
FRESH_GROUPS=""
FROZEN_GROUPS=""
ALERTS=0; : > "$ALERT_LOG"; : > "$LOG"; rm -f "$FROZEN_STATE"
run_gate
gate_ran_clean
if grep -q 'no groups under a frozen-retention assertion' "$LOG"; then
    pass "T9 empty FROZEN_GROUPS emits the documented disposition (not a silent green dead branch)"
else
    fail "T9 empty FROZEN_GROUPS was silent — dead-branch regression"
fi
if [[ "$ALERTS" -eq 0 ]]; then pass "T9 retirement raises no CRITICAL (authorized erasure, not a gap)"
else fail "T9 unexpected alerts=$ALERTS: $(cat "$ALERT_LOG")"; fi

# === T10: gate 5c coverage cross-check (isolated tree) =====================
# 5c lists what is on the datastore and flags any group in neither FRESH_GROUPS nor
# FROZEN_GROUPS. Isolated root so it never collides with the T1-T8 mutation tree.
printf '\n== T10 gate 5c: archived group must be in one of the lists ==\n'
awk '/^# --- 5c\./,/^# --- 6\./' "$SRC" | sed '$d' > "$WORK/gate5c.sh"
if [[ ! -s "$WORK/gate5c.sh" ]]; then
    fail "T10 could not extract gate 5c — fixture would test nothing"
else
    BS5C="$WORK/bs5c/pbs-store"
    mkdir -p "$BS5C/ns/testplane/vm/301"
    run_gate5c() { # $1=FRESH_GROUPS $2=FROZEN_GROUPS
        (
            ALERTS=0
            BACKUP_ROOT="$BS5C"
            DATASTORE="pbs-store"
            FRESH_GROUPS="$1"
            FROZEN_GROUPS="$2"
            alert() { ALERTS=$((ALERTS + 1)); printf 'CRITICAL: %s\n' "$1"; }
            info() { :; }
            . "$WORK/gate5c.sh"
            echo "alerts=$ALERTS"
        )
    }
    G5C="$(run_gate5c 'ns/testplane/vm/301' '')"
    if [[ "$G5C" == *"alerts=0"* ]]; then pass "T10 present group IN FRESH_GROUPS -> silent (positive control)"; else fail "T10 asserted group still alerted: $G5C"; fi
    G5C="$(run_gate5c '' '')"
    if printf '%s' "$G5C" | grep -q 'in NEITHER FRESH_GROUPS nor FROZEN_GROUPS'; then
        pass "T10 present group in NEITHER list -> CRITICAL (negative control)"
    else
        fail "T10 unasserted group NOT detected: $G5C"
    fi
fi

printf '\n=========================================\n'

# Executed-count gate. An aborted assertion runs NEITHER its pass nor its
# fail branch -- a bad expansion inside `cmd && pass "..." || fail "..."`
# aborts the whole AND-OR list before either call -- so a vanished check
# lowers the tally silently and the fixture still exits 0. The number below
# is what this fixture executes today (see changes/CHG-fixture-executed-count-gates.md);
# adding or removing an assertion must change it deliberately, and the
# failure message names the cause rather than reporting a green run.
EXPECTED_ASSERTIONS=21
executed=$((PASS + FAIL))
if (( executed != EXPECTED_ASSERTIONS )); then
    printf '  FAIL  vanished-assertion: %d of %d assertions executed (pass=%d fail=%d)\n' "$executed" "$EXPECTED_ASSERTIONS" "$PASS" "$FAIL"
    FAIL=$((FAIL + 1))
fi
printf 'assertions: %d/%d executed\n' "$executed" "$EXPECTED_ASSERTIONS"

if [[ "$FAIL" -eq 0 ]]; then printf 'ALL FIXTURE CHECKS PASSED\n'; else printf '%d FIXTURE CHECK(S) FAILED\n' "$FAIL"; fi
exit "$FAIL"
