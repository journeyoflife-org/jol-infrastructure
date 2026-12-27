#!/usr/bin/env bash
# =============================================================================
# test-hv02-erase-proof.sh — offline fixtures for hv02-erase-proof.sh.
#
# WHY: CR-20261201-01 §6a (SA-6) stalled Phase C on `grep -qx 'rc=0'`, a rule a
# whole-device dd can never satisfy (it ends rc=1 on ENOSPC). The replacement
# rule must be proven to (a) ACCEPT the real end-of-device completion and
# (b) REJECT a genuinely incomplete erase. This repo's recurring failure class
# is a dead branch reporting green, so the truncated and unexpected cases are
# NEGATIVE CONTROLS that must fail the build — a parser that accepts a short
# fill is unsafe, and a parser that can be green while matching nothing proves
# nothing. Every fixture feeds a synthetic log + device facts; NO host, NO
# dd, NO /sys access, NO credentials. Read-only; writes only its own mktemp.
#
# The script under test is located RELATIVE TO THIS FILE (test-gates invokes
# fixtures with no argument), so it works from any checkout.
#
# Exit: 0 all cases behaved, 1 a case failed, 2 parser not found.
# =============================================================================
set -uo pipefail

MAINT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
PARSER="${1:-$MAINT_DIR/hv02-erase-proof.sh}"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

if [[ ! -r "$PARSER" ]]; then
    echo "FATAL: parser under test not readable: $PARSER" >&2
    exit 2
fi
bash -n "$PARSER" || { echo "FATAL: parser fails bash -n" >&2; exit 2; }

# Facts shared by the positive cases (the real device, from evidence SA-1/SA-3).
DEV="sda"
SERIAL="S30CJ9CF783401"
SIZE="1000204886016"          # /sys/block/sda/size 1953525168 * 512

pass=0
fail=0
# check <label> <want-verdict> <want-rc> <log-file> [extra parser args...]
check() {
    local label="$1" want_v="$2" want_rc="$3" log="$4"; shift 4
    local out rc got_v
    out="$("$PARSER" --log "$log" --dev "$DEV" --size "$SIZE" --serial "$SERIAL" "$@" 2>&1)"
    rc=$?
    got_v="$(sed -n 's/^VERDICT=\([A-Z_]*\).*/\1/p' <<<"$out" | head -1)"
    if [[ "$got_v" == "$want_v" && "$rc" == "$want_rc" ]]; then
        pass=$((pass + 1)); printf 'ok   %s  [%s rc=%s]\n' "$label" "$got_v" "$rc"
    else
        fail=$((fail + 1))
        printf 'FAIL %s\n     want: %s rc=%s\n     got:  %s rc=%s\n     out:  %s\n' \
            "$label" "$want_v" "$want_rc" "${got_v:-<none>}" "$rc" "$out"
    fi
}

# -----------------------------------------------------------------------------
# 1. COMPLETE — the real, exact Phase B log from evidence SA-3 (verbatim).
#    This is the case the old rc=0 gate aborted on, and it must now PASS.
# -----------------------------------------------------------------------------
cat >"$WORK/complete.log" <<'EOF'
dd: error writing '/dev/sda': No space left on device
59617+0 records in
59616+0 records out
1000204886016 bytes (1.0 TB, 932 GiB) copied, 12254.1 s, 81.6 MB/s
rc=1
EOF
echo "--- c1: real end-of-device fill (rc=1 on ENOSPC, full bytes) -> COMPLETE"
check "whole-device fill accepted" "COMPLETE_END_OF_DEVICE" "0" "$WORK/complete.log"

# -----------------------------------------------------------------------------
# 2. COMPLETE — an ordinary rc=0 that also covered the device (e.g. sparse or a
#    file target). The rule must still accept a genuine rc=0.
# -----------------------------------------------------------------------------
cat >"$WORK/rc0.log" <<'EOF'
59616+0 records in
59616+0 records out
1000204886016 bytes (1.0 TB, 932 GiB) copied, 12250.0 s, 81.7 MB/s
rc=0
EOF
echo "--- c2: rc=0 with full coverage -> COMPLETE"
check "rc=0 full coverage accepted" "COMPLETE" "0" "$WORK/rc0.log"

# -----------------------------------------------------------------------------
# 3. TRUNCATED (NEGATIVE CONTROL) — dd stopped mid-pass on an I/O error.
#    bytes < size -> unsafe no matter what rc says. This is the branch the old
#    gate existed to catch; the new rule must still catch it.
# -----------------------------------------------------------------------------
cat >"$WORK/truncated.log" <<'EOF'
dd: error writing '/dev/sda': Input/output error
29808+0 records in
29808+0 records out
500000000000 bytes (500 GB, 466 GiB) copied, 6100.2 s, 82.0 MB/s
rc=1
EOF
echo "--- c3 (NEGATIVE): short fill with I/O error -> TRUNCATED (must block build)"
check "mid-pass I/O stop rejected" "TRUNCATED" "2" "$WORK/truncated.log"

# -----------------------------------------------------------------------------
# 4. TRUNCATED (NEGATIVE CONTROL) — short coverage but a benign rc=0. Proves
#    byte coverage DOMINATES the exit status: a producer that returns 0 having
#    written less than the device is still unsafe. A parser that keyed only on
#    rc would wrongly accept this.
# -----------------------------------------------------------------------------
cat >"$WORK/short-rc0.log" <<'EOF'
4000+0 records in
4000+0 records out
67108864000 bytes (67 GB, 62 GiB) copied, 800.0 s, 83.9 MB/s
rc=0
EOF
check "rc=0 but short coverage -> TRUNCATED (coverage dominates)" "TRUNCATED" "2" "$WORK/short-rc0.log"

# -----------------------------------------------------------------------------
# 5. WRONG_DEVICE — the log is about a different disk (/dev/sdb, the Toshiba)
#    than the one we intend to format. Its byte count would look "complete" for
#    sdb but proves nothing about sda.
# -----------------------------------------------------------------------------
cat >"$WORK/wrongdev.log" <<'EOF'
dd: error writing '/dev/sdb': No space left on device
29000+0 records in
29000+0 records out
500107862016 bytes (500 GB, 466 GiB) copied, 6000.0 s, 83.0 MB/s
rc=1
EOF
check "log for /dev/sdb -> WRONG_DEVICE" "WRONG_DEVICE" "3" "$WORK/wrongdev.log"

# -----------------------------------------------------------------------------
# 6. WRONG_DEVICE — same name, but the live serial disagrees with the recorded
#    target (disk was swapped under the name after the erase).
# -----------------------------------------------------------------------------
check "live serial != target serial -> WRONG_DEVICE" "WRONG_DEVICE" "3" "$WORK/complete.log" \
    --actual-serial "S30CJ9CF999999"

# -----------------------------------------------------------------------------
# 7. UNEXPECTED_ERROR — the device was fully covered but dd failed for a reason
#    other than end-of-device ENOSPC (here rc=1 on an I/O error yet bytes ==
#    size, e.g. a write-back anomaly). Must NOT be treated as clean completion.
# -----------------------------------------------------------------------------
cat >"$WORK/ioerr-full.log" <<'EOF'
dd: error writing '/dev/sda': Input/output error
59616+0 records in
59616+0 records out
1000204886016 bytes (1.0 TB, 932 GiB) copied, 12254.1 s, 81.6 MB/s
rc=1
EOF
check "full coverage but I/O error (not ENOSPC) -> UNEXPECTED_ERROR" "UNEXPECTED_ERROR" "5" "$WORK/ioerr-full.log"

# -----------------------------------------------------------------------------
# 8. UNEXPECTED_ERROR — an rc other than 0/1 with full coverage (e.g. killed).
# -----------------------------------------------------------------------------
cat >"$WORK/rc2.log" <<'EOF'
59616+0 records out
1000204886016 bytes (1.0 TB, 932 GiB) copied, 12254.1 s, 81.6 MB/s
rc=2
EOF
check "rc=2 with full coverage -> UNEXPECTED_ERROR" "UNEXPECTED_ERROR" "5" "$WORK/rc2.log"

# -----------------------------------------------------------------------------
# 9. UNVERIFIABLE — no rc line (log truncated / producer never finished).
#    Absence of proof is NOT proof of completion.
# -----------------------------------------------------------------------------
cat >"$WORK/norc.log" <<'EOF'
dd: error writing '/dev/sda': No space left on device
59616+0 records out
1000204886016 bytes (1.0 TB, 932 GiB) copied, 12254.1 s, 81.6 MB/s
EOF
check "no rc line -> UNVERIFIABLE" "UNVERIFIABLE" "4" "$WORK/norc.log"

# -----------------------------------------------------------------------------
# 10. UNVERIFIABLE — rc present but no "bytes copied" line (cannot measure).
# -----------------------------------------------------------------------------
cat >"$WORK/nobytes.log" <<'EOF'
dd: error writing '/dev/sda': No space left on device
59616+0 records out
rc=1
EOF
check "no bytes line -> UNVERIFIABLE" "UNVERIFIABLE" "4" "$WORK/nobytes.log"

# -----------------------------------------------------------------------------
# 11. UNVERIFIABLE — log file does not exist.
# -----------------------------------------------------------------------------
check "missing log -> UNVERIFIABLE" "UNVERIFIABLE" "4" "$WORK/does-not-exist.log"

echo

# Executed-count gate. An aborted assertion runs NEITHER its pass nor its
# fail branch -- a bad expansion inside `cmd && pass "..." || fail "..."`
# aborts the whole AND-OR list before either call -- so a vanished check
# lowers the tally silently and the fixture still exits 0. The number below
# is what this fixture executes today (see changes/CHG-fixture-executed-count-gates.md);
# adding or removing an assertion must change it deliberately, and the
# failure message names the cause rather than reporting a green run.
EXPECTED_ASSERTIONS=11
executed=$((pass + fail))
if (( executed != EXPECTED_ASSERTIONS )); then
    printf '  FAIL  vanished-assertion: %d of %d assertions executed (pass=%d fail=%d)\n' "$executed" "$EXPECTED_ASSERTIONS" "$pass" "$fail"
    fail=$((fail + 1))
fi
printf 'assertions: %d/%d executed\n' "$executed" "$EXPECTED_ASSERTIONS"

echo "hv02-erase-proof fixtures: $pass passed, $fail failed"
if (( fail > 0 )); then exit 1; fi
exit 0
