#!/usr/bin/env bash
# =============================================================================
# test-fleet-health-pull-count.sh — fixtures for the CRITICAL record counter in
# fleet-health-pull.sh (the workstation layer that turns host alerts into pop-ups).
#
# WHY THIS FILE EXISTS. Measured 2026-11-12: the pull logged `ALERT pbs01: 6
# CRITICAL(s)` while pbs01's ALERTS.log held exactly 5 CRITICAL lines per run. The
# count was built with `grep -cE 'CRITICAL'` over merged stdout+stderr, which also
# matches the watchdog's own human summary line —
#     `pbs01 watchdog: 5 CRITICAL — see /var/log/jol-pbs01/ALERTS.log`
# That line is a COUNT of records, not a record. So the fleet's alerting surface
# reported an alert that no gate raised, on the host holding every off-host copy.
# A wrong number is not cosmetic here: the operator triages by the number.
#
# THE FIXTURES ARE TRANSCRIBED VERBATIM from the real pbs01 output captured
# 2026-11-12T13:24:5xZ (/tmp/r68.out + /tmp/r68.err, retrieved from the host; the
# pull sees the two streams merged because it runs `ssh … 2>&1`). Punctuation, the
# em dashes, and label spacing are preserved — the parser is keyed on them.
#
# TWO THINGS THESE CASES PROTECT AGAINST IN THE FUTURE:
#   1. Regression to the naive pattern -> case "the bug is still reproducible on
#      this fixture" keeps the OLD expression pinned at 6, so the fixture can never
#      quietly stop reproducing the defect it was written for.
#   2. A zero that is really a format drift. Both directions are covered: counting
#      is narrowed to the record shape `[<ts>] CRITICAL: <text>`, and group 4 asserts
#      that every fleet watchdog still emits that shape. If an emitter changes its
#      prefix, the count silently becomes 0 — which the pull now reports as its own
#      failure class instead of printing "0 CRITICAL(s)".
#
# Convention (same as test-pbs01-gate10.sh): the helper block is EXTRACTED from the
# shipped script between its pinned marker comments and SOURCED, so a fixture can
# never drift from what runs. Empty extraction or an unparsable extraction aborts
# rc=2 rather than passing on nothing.
#
#   ./test-fleet-health-pull-count.sh                       # against the working tree
#   ./test-fleet-health-pull-count.sh /path/to/old-pull.sh  # negative control
#
# Exit: 0 all cases behaved, 1 a case failed, 2 the block could not be extracted.
# Read-only; no host access, no credentials (CI-safe).
# =============================================================================
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TARGET="${1:-$HERE/../fleet-health-pull.sh}"
[[ -f "$TARGET" ]] || { echo "FAIL: pull script under test not found: $TARGET"; exit 2; }

PASS=0; FAIL=0
ok()  { printf '  ok   %s\n' "$1"; PASS=$((PASS+1)); }
bad() { printf '  FAIL %s\n' "$1"; FAIL=$((FAIL+1)); }
check(){ # <description> <expected> <actual>
    if [[ "$2" == "$3" ]]; then ok "$1"; else bad "$1 — want [$2] got [$3]"; fi
}

# -----------------------------------------------------------------------------
# extract the pinned helper block exactly as shipped
# -----------------------------------------------------------------------------
BLOCK="$(awk '
    /^# --- CRITICAL record counting/ { f=1; next }
    /^# --- end CRITICAL record counting ---/ { exit }
    f { print }' "$TARGET")"

[[ -n "$BLOCK" ]] || { echo "FAIL: extracted an EMPTY CRITICAL-counting block — the fixture would be testing nothing"; exit 2; }
BLINES="$(printf '%s\n' "$BLOCK" | grep -c '')"
(( BLINES >= 3 )) || { echo "FAIL: extraction is implausibly short (${BLINES} lines)"; exit 2; }

# The extraction must be the definition itself, not prose that happens to mention it.
printf '%s\n' "$BLOCK" | grep -qF "CRITICAL_RECORD='CRITICAL: '" \
    || { echo "FAIL: extraction does not contain the pinned record needle"; exit 2; }
BLK_TMP="$(mktemp)"; trap 'rm -f "$BLK_TMP"' EXIT
printf '%s\n' "$BLOCK" >"$BLK_TMP"
bash -n "$BLK_TMP" || { echo "FAIL: extracted block does not parse — a broken harness reports nothing"; exit 2; }
# shellcheck disable=SC1090  # the block is sourced on purpose, from the real file
source "$BLK_TMP"

# -----------------------------------------------------------------------------
# fixtures — verbatim real output
# -----------------------------------------------------------------------------
# pbs01, 2026-11-12T13:24Z, exactly as the pull receives it (stdout merged with the
# stderr summary). Five records + completion marker + summary banner.
read -r -d '' PBS01_REAL <<'EOF' || true
[2026-11-12 13:24:51Z] CRITICAL: STALE: newest snapshot in ns/jol-hv01/vm/100 is 61 h old (> 26 h) — the nightly backup is not landing here
[2026-11-12 13:24:51Z] CRITICAL: STALE: newest snapshot in ns/jol-hv01/vm/101 is 61 h old (> 26 h) — the nightly backup is not landing here
[2026-11-12 13:24:51Z] CRITICAL: STALE: newest snapshot in ns/jol-hv01/vm/102 is 61 h old (> 26 h) — the nightly backup is not landing here
[2026-11-12 13:24:51Z] CRITICAL: STALE: newest snapshot in ns/jol-hv01/host/pve-prod-hv01 is 59 h old (> 26 h) — the nightly backup is not landing here
[2026-11-12 13:24:51Z] CRITICAL: STALE: newest snapshot in ns/jol-llm/host/llm-prod-lt01 is 60 h old (> 26 h) — the nightly backup is not landing here
[2026-11-12 13:24:55Z] === PBS01 HEALTH CHECK COMPLETE (alerts=5) ===
pbs01 watchdog: 5 CRITICAL — see /var/log/jol-pbs01/ALERTS.log
EOF
[[ -n "$PBS01_REAL" ]] || { echo "FAIL: pbs01 fixture came in empty — harness broken, not the code"; exit 2; }

# hv01/pve watchdog, same record shape, local (non-UTC) timestamps, 3 records.
read -r -d '' HV01_THREE <<'EOF' || true
[2026-11-12 15:24:51] CRITICAL: archive: no successful sync in the last 48 h
[2026-11-12 15:24:51] CRITICAL: backup job hv01-nightly-pbs is not enabled
[2026-11-12 15:24:52] CRITICAL: chrony: no reachable time source
[2026-11-12 15:24:52] === HV01 HEALTH CHECK COMPLETE (alerts=3) ===
EOF

# A summary banner with nothing behind it: the failure mode that was counted as an alert.
read -r -d '' BANNER_ONLY <<'EOF' || true
[2026-11-12 13:24:55Z] === PBS01 HEALTH CHECK COMPLETE (alerts=0) ===
pbs01 watchdog: 0 CRITICAL — see /var/log/jol-pbs01/ALERTS.log
EOF

echo "== 1. the measured defect, and its absence in the shipped code =="
# Positive control: the fixture MUST still reproduce the old bug, or it tests nothing.
NAIVE="$(printf '%s' "$PBS01_REAL" | grep -cE 'CRITICAL' || true)"
check "old naive 'grep -cE CRITICAL' still over-counts this fixture at 6" "6" "$NAIVE"
check "count_criticals reports the 5 records the watchdog actually raised" "5" \
    "$(count_criticals "$PBS01_REAL" || true)"
check "count_criticals is NOT equal to the naive count (the bug is not reintroduced)" "yes" \
    "$([[ "$(count_criticals "$PBS01_REAL" || true)" != "$NAIVE" ]] && echo yes || echo no)"
check "hv01-format 3 records count as 3 (marker line excluded)" "3" \
    "$(count_criticals "$HV01_THREE" || true)"
check "a summary banner alone counts as 0 — it is a count, not an alert" "0" \
    "$(count_criticals "$BANNER_ONLY" || true)"
check "a green run with no records counts as 0" "0" \
    "$(count_criticals '[2026-11-12 13:24:55Z] === PBS01 HEALTH CHECK COMPLETE (alerts=0) ===' || true)"
# Per-line semantics: one record mentioning the word twice is still one alert.
check "two occurrences inside one record still count as one" "1" \
    "$(count_criticals '[ts] CRITICAL: gate says CRITICAL: twice' || true)"

echo "== 2. list_criticals — what the operator is shown =="
LIST="$(list_criticals "$PBS01_REAL" || true)"
check "list_criticals returns exactly the 5 records" "5" "$(printf '%s\n' "$LIST" | grep -c '')"
check "the summary banner is not among them" "0" "$(printf '%s\n' "$LIST" | grep -c '^pbs01 watchdog')"
check "timestamps are stripped for display (no line starts with '[')" "0" "$(printf '%s\n' "$LIST" | grep -c '^\[')"
check "the first record survives verbatim after the prefix" \
    "CRITICAL: STALE: newest snapshot in ns/jol-hv01/vm/100 is 61 h old (> 26 h) — the nightly backup is not landing here" \
    "$(printf '%s\n' "$LIST" | head -1)"
check "list_criticals on a banner-only stream yields no records" "0" \
    "$(list_criticals "$BANNER_ONLY" | grep -c . || true)"

echo "== 3. the shipped pull is wired to the pinned helpers (structure, not currency) =="
# The three assertions below match SOURCE TEXT, not values: the quoted strings are
# literal code that must appear verbatim in the shipped pull. SC2016 is suppressed
# because "these do not expand here" is precisely the point.
# shellcheck disable=SC2016
check "n= comes from count_criticals" "1" \
    "$(grep -cF 'n="$(count_criticals "$out")"' "$TARGET" || true)"
# shellcheck disable=SC2016
if grep -qF 'criticals="$(list_criticals "$out" | head -4)"' "$TARGET"; then
    ok "display list comes from list_criticals, capped at 4"
else bad "display list is not built through list_criticals"; fi
# The two expressions that produced the defect, searched as literal fixed strings so no
# regex flavour can make them match something they were not meant to.
check "the over-counting 'grep -cE CRITICAL' is gone from the pull" "0" \
    "$(grep -cF "grep -cE 'CRITICAL'" "$TARGET" || true)"
check "the display pipeline no longer greps CRITICAL outside the helpers" "0" \
    "$(grep -cF "grep -E 'CRITICAL' | sed" "$TARGET" || true)"
# shellcheck disable=SC2016
if grep -qF 'FAIL_SIGS="${FAIL_SIGS}${host}|$(list_criticals "$out" | sed -E' "$TARGET"; then
    ok "dedup signature is built from ALL records, not the 4 displayed"
else bad "dedup signature is not built from the full record list — a 5th distinct alert could be suppressed"; fi
if grep -qF 'rc-no-recognised-record' "$TARGET"; then
    ok "rc!=0 with zero recognised records is its own loud failure class (a 0 is never 'clean')"
else bad "a zero record count on a failing rc is reported as '0 CRITICAL(s)' — format drift would be silent"; fi

echo "== 4. the record-format contract holds across the fleet =="
# The narrowed needle only works while every watchdog emits `[ts] CRITICAL: <text>`.
# hv01-health-check.sh removed from this list 2026-12-22: pve-prod-hv01 is decommissioned
# and its watchdog retired under ADR-010/#253, so the pull no longer counts it.
for w in pbs01-health-check.sh workstation-capacity-check.sh; do
    if grep -qF 'CRITICAL: ' "$HERE/../$w"; then
        ok "$w emits the pinned record shape"
    else bad "$w no longer emits 'CRITICAL: ' — the pull would count its alerts as zero"; fi
done
if grep -qF 'watchdog: %s CRITICAL' "$HERE/../pbs01-health-check.sh"; then
    ok "the pbs01 summary banner is still present, so case group 1 stays a real repro"
else bad "pbs01 summary banner vanished — the fixture no longer reflects production output"; fi

# -----------------------------------------------------------------------------
echo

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

printf 'test-fleet-health-pull-count: %s passed, %s failed\n' "$PASS" "$FAIL"
(( FAIL == 0 )) || exit 1
exit 0
