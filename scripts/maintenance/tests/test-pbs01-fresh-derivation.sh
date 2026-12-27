#!/bin/bash
# shellcheck disable=SC1091,SC2329,SC2317,SC2034,SC2015,SC2016
# SC2317/SC2329: alert/warn/info and derive_fresh_groups are invoked only through the
# source'd gate text, so shellcheck cannot see the call edge; same convention as
# test-pbs01-gate5b.sh. SC1091: the source path is built at runtime.
# SC2034: PRODUCER_NAMESPACES / ERASURE_LOGGED_GROUPS are read BY the sourced code, not
# by this file, so the assignment looks unused.
# SC2015: the `cond && pass || fail` idiom is safe here only because pass() and fail()
# both end in printf / arithmetic assignment with status 0; if either ever gains a
# failing command the fail branch would fire on a PASS. Converted to if/else if that changes.
# SC2016: the $ in the D7 grep patterns is deliberate - those are literal-text checks.
# SC2317/SC2329: alert/warn/info and derive_fresh_groups are invoked only through the
# source'd gate text, so shellcheck cannot see the call edge; same convention as
# test-pbs01-gate5b.sh. SC1091: the source path is built at runtime.
# Fixture test for pbs01-health-check.sh: derivation of FRESH_GROUPS from archived presence,
# and gate 5d (declared producer plane must still be represented).
#
# WHY THIS FIXTURE EXISTS. The hand-maintained per-guest list left ns/jolarca-hv02/{312,313,314}
# unmonitored for ~68 hours while their backups landed normally, because coverage depended on a
# human remembering to edit a script. Derivation removes that step, and removes it silently:
# a regression here re-creates exactly that failure with no visible symptom. So the decisive
# assertion is the POSITIVE one — a guest that appears on the store with nobody editing this
# file must end up under an RPO assertion.
#
# Literal-content checks use grep -F: without it a pattern containing [[ starts a BRE
# bracket expression and matches ONE character from a set, so an assertion can pass or
# fail for reasons unrelated to the text it claims to check.
# Style follows test-pbs01-gate5b.sh: exercise the ACTUAL committed region (extracted by awk,
# never copied), and treat any stderr from the extracted code as a hard failure, because an
# absence-of-alert assertion is worthless unless the code demonstrably ran.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SRC="${1:-$HERE/../pbs01-health-check.sh}"
[[ -r "$SRC" ]] || { printf 'FATAL: %s not readable\n' "$SRC" >&2; exit 2; }
WORK="$(mktemp -d)"; trap 'rm -rf "$WORK"' EXIT
FAIL=0
PASS=0
pass() { PASS=$((PASS + 1)); printf '  PASS  %s\n' "$1"; }
fail() { printf '  FAIL  %s\n' "$1"; FAIL=$((FAIL + 1)); }

awk '/^derive_fresh_groups\(\) \{/,/^\}/' "$SRC" > "$WORK/derive.sh"
[[ -s "$WORK/derive.sh" ]] || { printf 'FATAL: derive_fresh_groups not extractable from %s\n' "$SRC" >&2; exit 2; }
awk '/^# --- 5d\./,/^# --- 6\./' "$SRC" > "$WORK/gate5d.sh"
[[ -s "$WORK/gate5d.sh" ]] || { printf 'FATAL: gate 5d not extractable from %s\n' "$SRC" >&2; exit 2; }
printf 'extracted %s lines of derive_fresh_groups and %s lines of gate 5d\n' \
    "$(wc -l < "$WORK/derive.sh")" "$(wc -l < "$WORK/gate5d.sh")"

BACKUP_ROOT="$WORK/store"
LOG_DIR="$WORK/log"; mkdir -p "$LOG_DIR"
LOG="$LOG_DIR/run.log"; ALERT_LOG="$LOG_DIR/ALERTS.log"; : > "$LOG"; : > "$ALERT_LOG"
ALERTS=0
alert() { ALERTS=$((ALERTS + 1)); printf 'CRITICAL: %s\n' "$1" | tee -a "$ALERT_LOG" "$LOG" >/dev/null; }
warn()  { printf 'WARN: %s\n' "$1" | tee -a "$LOG" >/dev/null; }
info()  { printf '%s\n' "$1" >> "$LOG"; }
DATASTORE="pbs-store"
export BACKUP_ROOT LOG LOG_DIR ALERT_LOG DATASTORE

mkgroup() { # $1 = ns/type/guest
    local g="$BACKUP_ROOT/ns/$1"
    mkdir -p "$g/2026-12-24T02:10:07Z"
    : > "$g/owner"
}

run_derive() {
    ( set -uo pipefail
      PRODUCER_NAMESPACES="$1"
      ERASURE_LOGGED_GROUPS="${2:-}"
      . "$WORK/derive.sh"
      derive_fresh_groups )
}

# === D1: a guest nobody listed is still covered ============================
printf '\n== D1 born-protected: an unlisted new guest is derived ==\n'
mkgroup jol-hv02/vm/301
mkgroup jol-hv02/vm/399            # created after the fact; no file was edited for it
mkgroup jolarca-hv03/vm/210
OUT="$(run_derive "jol-hv02 jolarca-hv03")"
printf '%s\n' "$OUT" | tr ' ' '\n' | sort | sed '/^$/d' > "$WORK/d1.txt"
if grep -qxF 'ns/jol-hv02/vm/399' "$WORK/d1.txt"; then
    pass "D1 brand-new guest ns/jol-hv02/vm/399 is under assertion with no edit to the script"
else
    fail "D1 new guest NOT derived — this is the 68-hour failure mode returning; got: $OUT"
fi
[[ "$(wc -l < "$WORK/d1.txt")" -eq 3 ]] && pass "D1 exactly 3 groups derived" || fail "D1 expected 3, got $(wc -l < "$WORK/d1.txt")"

# === D2: undeclared namespace is not swept in ==============================
printf '\n== D2 namespace scoping ==\n'
mkgroup somedeleted-tenant/vm/900
OUT2="$(run_derive "jol-hv02 jolarca-hv03")"
if printf '%s' "$OUT2" | grep -q 'somedeleted-tenant'; then
    fail "D2 an undeclared namespace leaked into FRESH_GROUPS (it must be reported by gate 5c instead)"
else
    pass "D2 undeclared namespace excluded from the derivation"
fi

# === D3: erasure-logged groups are excluded =================================
printf '\n== D3 erasure-log exclusion ==\n'
mkgroup jol-hv01/vm/100
OUT3="$(run_derive "jol-hv02 jolarca-hv03 jol-hv01" "ns/jol-hv01/vm/100")"
if printf '%s' "$OUT3" | grep -q 'ns/jol-hv01/vm/100'; then
    fail "D3 an erasure-logged group is still asserted fresh (would fire STALE forever = cry-wolf)"
else
    pass "D3 erasure-logged group excluded while its archive still exists"
fi
OUT4="$(run_derive "jol-hv02 jolarca-hv03 jol-hv01")"
printf '%s' "$OUT4" | grep -q 'ns/jol-hv01/vm/100' \
    && pass "D3b without the exclusion the same group IS derived (proves the filter, not the tree)" \
    || fail "D3b positive control broken: exclusion had no effect on the outcome"

# === D4: host/ groups are derived like vm/ groups ==========================
printf '\n== D4 host-type groups ==\n'
mkgroup jol-hv02/host/pve-prod-hv02
OUT5="$(run_derive "jol-hv02")"
printf '%s' "$OUT5" | grep -q 'ns/jol-hv02/host/pve-prod-hv02' \
    && pass "D4 host/<name> group derived (counting only vm/ would understate coverage)" \
    || fail "D4 host group missed: $OUT5"

# === D5: gate 5d catches the whole plane going silent ======================
# This is the failure the DERIVATION introduces: when every snapshot of a plane is pruned the
# group disappears, so it simply leaves FRESH_GROUPS and gate 5 goes quiet. 5d asserts at
# namespace granularity instead, which needs no per-guest maintenance.
printf '\n== D5 gate 5d: declared plane with no archived groups ==\n'
run_5d() { : > "$ALERT_LOG"; : > "$LOG"; ALERTS=0
    ( set -uo pipefail; PRODUCER_NAMESPACES="$1"; . "$WORK/gate5d.sh" ) 2>>"$WORK/5d.err"; }
: > "$WORK/5d.err"
run_5d "jol-hv02 ghost-plane"
if grep -q 'ghost-plane has ZERO archived groups' "$ALERT_LOG"; then
    pass "D5 a declared producer plane with no data raises CRITICAL"
else
    fail "D5 silent-plane detection did not fire; ALERTS.log: $(cat "$ALERT_LOG")"
fi
grep -q 'jol-hv02 -> ' "$LOG" && pass "D5b populated plane reported as info, not alert" || fail "D5b no info line for the healthy plane"
[[ -s "$WORK/5d.err" ]] && { fail "D5c gate 5d emitted errors (assertions would be vacuous):"; sed -n '1,6p' "$WORK/5d.err"; } || pass "D5c gate 5d ran clean under set -u"

# === D6: an empty derivation never becomes a silent green ===================
printf '\n== D6 empty derivation is visible ==\n'
OUT7="$(run_derive "nonexistent-ns")"
[[ -z "${OUT7// /}" ]] && pass "D6 no namespaces with data -> empty list (gate 5 WARNs on empty by design)" \
                       || fail "D6 expected empty, got: $OUT7"

# === D7: explicit empty / override contract =================================
printf '\n== D7 operator override contract ==\n'
grep -qF 'FRESH_GROUPS="${FRESH_GROUPS-}"' "$SRC" \
    && pass "D7 assignment omits the colon, so an explicitly empty list survives (fixtures depend on it)" \
    || fail "D7 FRESH_GROUPS uses :- ; an intentional empty override would be silently replaced"
grep -qF 'FRESH_DERIVE="${FRESH_DERIVE:-1}"' "$SRC" \
    && pass "D7b derivation can be switched off for incident triage" \
    || fail "D7b no FRESH_DERIVE escape hatch"
grep -qF 'if [[ "$FRESH_DERIVE" == "1" && -z "${FRESH_GROUPS// /}" ]]' "$SRC" \
    && pass "D7c supplied list takes precedence over derivation" \
    || fail "D7c precedence order not as documented"

printf '\n=========================================\n'

# Executed-count gate. An aborted assertion runs NEITHER its pass nor its
# fail branch -- a bad expansion inside `cmd && pass "..." || fail "..."`
# aborts the whole AND-OR list before either call -- so a vanished check
# lowers the tally silently and the fixture still exits 0. The number below
# is what this fixture executes today (see changes/CHG-fixture-executed-count-gates.md);
# adding or removing an assertion must change it deliberately, and the
# failure message names the cause rather than reporting a green run.
EXPECTED_ASSERTIONS=13
executed=$((PASS + FAIL))
if (( executed != EXPECTED_ASSERTIONS )); then
    printf '  FAIL  vanished-assertion: %d of %d assertions executed (pass=%d fail=%d)\n' "$executed" "$EXPECTED_ASSERTIONS" "$PASS" "$FAIL"
    FAIL=$((FAIL + 1))
fi
printf 'assertions: %d/%d executed\n' "$executed" "$EXPECTED_ASSERTIONS"

if (( FAIL == 0 )); then printf 'ALL DERIVATION FIXTURE CHECKS PASSED\n'; exit 0
else printf '%s DERIVATION FIXTURE CHECK(S) FAILED\n' "$FAIL"; exit 1; fi
