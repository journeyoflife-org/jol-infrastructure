#!/usr/bin/env bash
# shellcheck disable=SC2034,SC2329,SC2317
# =============================================================================
# test-hv02-alert-rules.sh — negative-control fixtures for the STEP 4 alert
#                            classes in hv02-health-check.sh.
#
# WHY THIS FILE EXISTS (issue #177, STEP 4; re-expressed for ZFS by #181): the
# wave plan is gated on four alert classes — storage CAPACITY, loss of
# REDUNDANCY (the thin-pool METADATA/error-mode analogue on a mirror), GROWTH
# and BACKUP FAILURE — being proven to FIRE before any capacity expansion is
# authorised. Firing on the live node (evidence §21) shows they can light up; it
# does NOT show they cannot silently pass. This repo's recurring failure class is
# a dead branch that reports green (hv01 gate 10, gate 13's bounce-count bug):
# only a fixture that MUST fail proves the branch. Each case below asserts a
# verdict the gate owes, including the ones where a naive gate would say
# "healthy" — and, since 2026-12-06, the one where a probe returns NOTHING and
# must be reported unverifiable rather than as 0% used.
#
# The stubs below mirror the parsers as measured on the live node
# (2026-12-06T18:5xZ): `zpool list -Hp -o name,health,capacity P` emits a
# TAB-separated "name health <bare-int>" row, and `zpool status -x` emits exactly
# "all pools are healthy" when every vdev is ONLINE. `zfs list -Hp -o used,avail
# DS` emits a TAB-separated byte pair.
#
# The gate text is EXTRACTED FROM THE SCRIPT UNDER TEST and sourced — never
# copied. A harness holding a copy drifts into proving nothing (test-hv01-gate13
# lesson). The `# --- N. ...` section headers are the extraction anchors.
#
# Exit: 0 all cases behaved, 1 a case failed, 2 a gate could not be extracted.
# Read-only; writes only into its own mktemp workdir. No host access, no creds.
# =============================================================================
set -uo pipefail

MAINT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC="${1:-$MAINT_DIR/hv02-health-check.sh}"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT

if [[ ! -r "$SRC" ]]; then
    echo "FATAL: script under test not readable: $SRC" >&2
    exit 2
fi

# extract_gate <section-number> <next-section-number> <outfile>
# Prints the body between the two `# --- N.` headers, dropping the trailing
# header. Fails (rc 2) if the region is empty — a fixture that extracted
# nothing must not be able to report a pass.
extract_gate() {
    local from="$1" to="$2" out="$3"
    awk "/^# --- ${from}\./{f=1} f{print} /^# --- ${to}\./{exit}" "$SRC" | sed '$d' \
        | awk 'NR==1 && /^# --- /{next} {print}' >"$out"
    if [[ ! -s "$out" ]]; then
        echo "FATAL: could not extract gate ${from} from $SRC — the fixture is testing nothing" >&2
        exit 2
    fi
}
extract_gate 1 2 "$WORK/gate1.sh"
extract_gate 2 3 "$WORK/gate2.sh"
extract_gate 5 6 "$WORK/gate5.sh"
extract_gate 4b 5 "$WORK/gate4b.sh"
extract_gate 11 12 "$WORK/gate11.sh"
echo "extracted gates 1/2/5/4b/11 from $SRC ($(grep -c '' "$WORK/gate1.sh")/$(grep -c '' "$WORK/gate2.sh")/$(grep -c '' "$WORK/gate5.sh")/$(grep -c '' "$WORK/gate4b.sh")/$(grep -c '' "$WORK/gate11.sh") lines)"

pass=0
fail=0
report_ok() { pass=$((pass + 1)); printf 'ok   %s\n' "$1"; }
report_bad() {
    fail=$((fail + 1))
    printf 'FAIL %s\n     want: %s\n     got:  %s\n' "$1" "$2" "$3"
}
expect_text() { # $1=label $2=required substring $3=output
    if grep -qF -- "$2" <<<"$3"; then report_ok "$1"; else report_bad "$1" "$2" "$3"; fi
}
expect_not() { # $1=label $2=forbidden substring $3=output
    if grep -qF -- "$2" <<<"$3"; then report_bad "$1" "no '$2'" "$3"; else report_ok "$1"; fi
}

# -----------------------------------------------------------------------------
# gate 1 — ZFS pool CAPACITY + REDUNDANCY (STEP 4 alert classes 1 + 2)
# Stub zpool: the gate calls `list -Hp -o name,health,capacity <pool>` once per
# pool in $POOLS and then `status -x` once as the redundancy oracle. The pool
# name is the LAST argument in both shapes, so the stub keys off that.
# -----------------------------------------------------------------------------
run_gate1() { # $1=rpool health $2=rpool capacity% $3=`zpool status -x` output
              # ($1 and $2 both empty = the list probe returned nothing at all)
    (
        ALERTS=0
        # shellcheck disable=SC2034
        LOG="$WORK/log"
        POOLS="rpool vmdata"
        ZFS_CAP_ALERT_PCT=80
        alert() { ALERTS=$((ALERTS + 1)); printf 'CRITICAL: %s\n' "$1"; }
        info() { printf 'INFO: %s\n' "$1"; }
        have() { [[ "$1" == zpool ]]; }
        probe_missing() { alert "probe unavailable: $1"; }
        unverified() { printf 'UNVERIFIED: %s\n' "$1"; }
        zpool() {
            local sub="$1" last="" a
            shift
            for a in "$@"; do last="$a"; done
            case "$sub" in
                status)
                    [[ "$last" == "-x" ]] && printf '%s' "$G1_ZX"
                    ;;
                list)
                    case "$last" in
                        # vmdata stays healthy in every case: the assertion under
                        # test is always about rpool.
                        vmdata) printf 'vmdata\tONLINE\t4\n' ;;
                        rpool)
                            if [[ -n "$G1_RH" && -n "$G1_RC" ]]; then
                                printf 'rpool\t%s\t%s\n' "$G1_RH" "$G1_RC"
                            fi
                            ;;
                    esac
                    ;;
            esac
            return 0
        }
        export G1_RH="$1" G1_RC="$2" G1_ZX="$3"
        # shellcheck disable=SC1090,SC1091
        . "$WORK/gate1.sh"
        echo "alerts=$ALERTS"
    )
}

HEALTHY_ZX='all pools are healthy'

echo "--- g1.1: healthy pools (rpool ONLINE 2%, vmdata ONLINE 4%) fire nothing"
G1="$(run_gate1 'ONLINE' '2' "$HEALTHY_ZX")"
expect_not 'rpool ONLINE 2% -> no alert' 'CRITICAL' "$G1"
expect_text 'capacity is actually reported' 'capacity=2%' "$G1"

echo "--- g1.2 (NEGATIVE CONTROL): pool capacity above the ceiling must fire"
G1="$(run_gate1 'ONLINE' '85' "$HEALTHY_ZX")"
expect_text 'capacity 85% -> headroom alert' 'at 85%' "$G1"

echo "--- g1.3 (NEGATIVE CONTROL): a vdev leaving ONLINE must fire (redundancy loss)"
G1="$(run_gate1 'DEGRADED' '2' 'pool rpool is degraded')"
expect_text 'health DEGRADED -> health alert' 'health is DEGRADED' "$G1"
expect_text 'status -x sick -> redundancy alert' 'redundancy/health degraded' "$G1"

echo "--- g1.4: threshold is strict > (80 does not fire, 81 does)"
expect_not 'capacity 80 == ceiling -> not yet firing' 'CRITICAL' \
    "$(run_gate1 'ONLINE' '80' "$HEALTHY_ZX")"
expect_text 'capacity 81 -> fires' 'at 81%' "$(run_gate1 'ONLINE' '81' "$HEALTHY_ZX")"

echo "--- g1.5 (NEGATIVE CONTROL): an empty probe must NOT read as 0% used"
# This is the exact case the retired LVM version could not express: a pool that
# vanished returns an empty row, and an empty row parsed as 0% would report a
# destroyed pool as an empty, healthy one.
G1="$(run_gate1 '' '' "$HEALTHY_ZX")"
expect_text 'zpool list returned nothing -> unverifiable, not green' 'returned no state' "$G1"
expect_not 'empty probe must not report a capacity' 'capacity=0%' "$G1"

echo "--- g1.6 (NEGATIVE CONTROL): an empty \`status -x\` is UNVERIFIED, not an alert"
# Conflating these two would make a transient zpool failure look like a disk
# failure (design note B).
G1="$(run_gate1 'ONLINE' '2' '')"
expect_text 'status -x empty -> UNVERIFIED' 'UNVERIFIED' "$G1"
expect_not 'status -x empty -> not a redundancy finding' 'redundancy/health degraded' "$G1"

# -----------------------------------------------------------------------------
# gate 2 — dataset GROWTH / time-to-full
# The gate reads absolute BYTES from `zfs list -Hp -o used,avail` and derives its
# own per-dataset state path (${STATE_DIR}/growth-<ds-with-slashes-flattened>),
# so the fixture seeds that exact path and never pre-sets STATE. Four shapes
# matter: first run (no baseline -> informational), a negative/zero slope (must
# NOT divide-by-negative into a fake "instant full"), a real positive slope that
# projects under DAYS_TO_FULL_MIN, and a slope that projects OUTSIDE it (proving
# the branch is not simply always-on).
# -----------------------------------------------------------------------------
GIB=1073741824
run_gate2() { # $1=used bytes $2=avail bytes $3='prev_ts prev_gib' baseline ('' = none)
    (
        ALERTS=0
        # shellcheck disable=SC2034
        LOG="$WORK/log"
        GROWTH_DATASETS="vmdata"
        DAYS_TO_FULL_MIN=7
        STATE_DIR="$WORK/g2-$$"
        mkdir -p "$STATE_DIR"
        STATE="${STATE_DIR}/growth-vmdata"
        if [[ -n "$3" ]]; then printf '%s\n' "$3" >"$STATE"; else rm -f "$STATE"; fi
        alert() { ALERTS=$((ALERTS + 1)); printf 'CRITICAL: %s\n' "$1"; }
        info() { printf 'INFO: %s\n' "$1"; }
        have() { [[ "$1" == zfs || "$1" == awk ]]; }
        probe_missing() { alert "probe unavailable: $1"; }
        unverified() { printf 'UNVERIFIED: %s\n' "$1"; }
        zfs() {
            local last="" a
            for a in "$@"; do last="$a"; done
            [[ "$last" == vmdata && -n "$G2_USED" ]] && printf '%s\t%s\n' "$G2_USED" "$G2_AVAIL"
            return 0
        }
        export G2_USED="$1" G2_AVAIL="$2"
        # shellcheck disable=SC1090,SC1091
        . "$WORK/gate2.sh"
        echo "alerts=$ALERTS"
    )
}

NOW="$(date +%s)"
DAY2=$((NOW - 2 * 86400))

echo "--- g2.1: first run (no baseline) is informational, never alerts"
G2="$(run_gate2 "$((10 * GIB))" "$((500 * GIB))" '')"
expect_not 'no baseline -> no alert' 'CRITICAL' "$G2"
expect_text 'no baseline -> says so' 'baseline not yet established' "$G2"

echo "--- g2.2 (NEGATIVE CONTROL): a shrinking/restoring dataset must NOT fake time-to-full"
# 10 GiB now vs 90 GiB two days ago = -40 GiB/day. Dividing 500 GiB of free
# space by a negative rate would print a bogus small day count; the branch must
# take the no-projection path instead.
G2="$(run_gate2 "$((10 * GIB))" "$((500 * GIB))" "$DAY2 90.00")"
expect_not 'negative slope -> no time-to-full alert' 'CRITICAL' "$G2"
expect_text 'negative slope -> no-projection branch' 'no time-to-full projection' "$G2"

echo "--- g2.3 (POSITIVE CONTROL): a real growth slope under the horizon must alert"
# 400 GiB now vs 380 GiB two days ago = 10 GiB/day; 20 GiB free / 10 = ~2.0
# days < 7 -> must fire.
G2="$(run_gate2 "$((400 * GIB))" "$((20 * GIB))" "$DAY2 380.00")"
expect_text 'fast growth -> time-to-full alert' 'fills its' "$G2"

echo "--- g2.4: a growth slope projecting OUTSIDE the horizon stays silent"
# 100 GiB now vs 90 GiB two days ago = 5 GiB/day; 800 GiB free / 5 = 160 days.
# Without this case g2.3 proves nothing: an always-firing gate also "passes" it.
G2="$(run_gate2 "$((100 * GIB))" "$((800 * GIB))" "$DAY2 90.00")"
expect_not 'slow growth -> no alert' 'CRITICAL' "$G2"
expect_text 'slow growth -> projection still logged' 'days to full' "$G2"

echo "--- g2.5 (NEGATIVE CONTROL): an unreadable dataset is UNVERIFIED, not 'no growth'"
G2="$(run_gate2 '' '' "$DAY2 90.00")"
expect_text 'empty zfs list -> growth gate not evaluated' 'growth gate not evaluated' "$G2"
expect_not 'empty zfs list -> no alert' 'CRITICAL' "$G2"

# -----------------------------------------------------------------------------
# gate 5 — last vzdump outcome (BACKUP FAILURE class)
# Stub pvesh: return fixture JSON and rc. The gate distinguishes "no task
# recorded", "ERROR", present-and-clean, and "query failed" (-> UNVERIFIED).
# -----------------------------------------------------------------------------
run_gate5() { # $1=pvesh stdout  $2=pvesh exit rc
    (
        ALERTS=0
        # shellcheck disable=SC2034
        LOG="$WORK/log"
        NODE_ACTUAL="pve-prod-hv02"
        VZDUMP_MAX_AGE_HOURS=26
        alert() { ALERTS=$((ALERTS + 1)); printf 'CRITICAL: %s\n' "$1"; }
        info() { :; }
        have() { [[ "$1" == pvesh ]]; }
        probe_missing() { alert "probe unavailable: $1"; }
        unverified() { printf 'UNVERIFIED: %s\n' "$1"; }
        pvesh() { printf '%s' "$G5_OUT"; return "$G5_RC"; }
        export G5_OUT="$1" G5_RC="$2"
        # shellcheck disable=SC1090,SC1091
        . "$WORK/gate5.sh"
        echo "alerts=$ALERTS"
    )
}

echo "--- g5.1 (NEGATIVE CONTROL): no vzdump task recorded = backups not running"
expect_text 'empty task list -> not running alert' 'backups not running' "$(run_gate5 '[]' 0)"

echo "--- g5.2 (NEGATIVE CONTROL): a last task that ended ERROR must fire"
expect_text 'vzdump ERROR -> alert' 'ended ERROR' \
    "$(run_gate5 '[{"type":"vzdump","status":"ERROR","uptime":10}]' 0)"

echo "--- g5.3: a present, clean vzdump task stays silent"
expect_not 'vzdump OK -> no alert' 'CRITICAL' \
    "$(run_gate5 '[{"type":"vzdump","status":"OK","uptime":10}]' 0)"

echo "--- g5.4 (NEGATIVE CONTROL): a FAILED query must NOT read as a backup finding"
G5="$(run_gate5 '' 255)"
expect_text 'pvesh rc!=0 -> UNVERIFIED' 'query failed' "$G5"
expect_not 'pvesh rc!=0 -> not "backups not running"' 'backups not running' "$G5"

# -----------------------------------------------------------------------------
# gate 4b — PBS datastore ONLINE. Regression guard for the name-first column bug:
# `pvesm status` prints "Name Type Status ..." so the storage line is
# "jol-pbs01  pbs  active", which a naive `grep '^pbs .*active'` NEVER matches and
# so false-alerted on a healthy node until 2026-12-21. g4b.1 feeds that EXACT shape
# (POSITIVE control: must stay silent); g4b.2 has no active pbs row (must fire).
# -----------------------------------------------------------------------------
run_gate4b() { # $1 = pvesm status stdout to emit
    (
        ALERTS=0
        # shellcheck disable=SC2034
        LOG="$WORK/log"
        alert() { ALERTS=$((ALERTS + 1)); printf 'CRITICAL: %s\n' "$1"; }
        info() { printf 'INFO: %s\n' "$1"; }
        have() { [[ "$1" == pvesm ]]; }
        probe_missing() { alert "probe unavailable: $1"; }
        pvesm() { printf '%s\n' "$G4B_OUT"; }
        export G4B_OUT="$1"
        # shellcheck disable=SC1090,SC1091
        . "$WORK/gate4b.sh"
        echo "alerts=$ALERTS"
    )
}

echo "--- g4b.1 (POSITIVE CONTROL): name-first 'jol-pbs01 pbs active' -> silent (the old bug fired here)"
expect_not 'active pbs (name-first) -> no alert' 'CRITICAL' \
    "$(run_gate4b 'local             dir     active      115994240   1213312   114780928   1.05%
jol-pbs01         pbs     active     2262705792   4430592  2258275200   0.20%')"

echo "--- g4b.2 (NEGATIVE CONTROL): no active pbs row -> off-host gate unmet"
expect_text 'no pbs active -> alert' 'No active PBS datastore' \
    "$(run_gate4b 'local             dir     active      115994240   1213312   114780928   1.05%
local-zfs         zfspool active     114781032        96   114780936   0.00%')"

# -----------------------------------------------------------------------------
# gate 11 — hardware virtualization (AMD-V/SVM), regression guard for #264
# The gate reads a CPU flags file and checks a kvm device node path, both made
# overridable (CPUINFO / KVM_DEV). Three shapes: present-and-OK (silent), the
# #264 fault (no svm/vmx flag -> must alert), and flag-set-but-node-missing.
# -----------------------------------------------------------------------------
run_gate11() { # $1=cpuinfo contents  $2=kvm_present (yes|no)
    (
        ALERTS=0
        # shellcheck disable=SC2034
        LOG="$WORK/log"
        alert() { ALERTS=$((ALERTS + 1)); printf 'CRITICAL: %s\n' "$1"; }
        info() { printf 'INFO: %s\n' "$1"; }
        CPUINFO="$WORK/cpuinfo11"; printf '%s\n' "$1" >"$CPUINFO"
        if [[ "$2" == "yes" ]]; then KVM_DEV="$WORK/kvm11"; : >"$KVM_DEV"; else KVM_DEV="$WORK/no_kvm11"; fi
        export CPUINFO KVM_DEV
        # shellcheck disable=SC1090,SC1091
        . "$WORK/gate11.sh"
        echo "alerts=$ALERTS"
    )
}

echo "--- g11.1: svm flag present + /dev/kvm exists -> no alert"
expect_not 'svm + kvm node -> no alert' 'CRITICAL' "$(run_gate11 'flags : fpu vme de svm nx' 'yes')"

echo "--- g11.2 (NEGATIVE CONTROL, #264 fault): no svm/vmx flag must fire"
expect_text 'no virt flag -> BIOS-revert alert' 'Hardware virtualization flag ABSENT' \
    "$(run_gate11 'flags : fpu vme de nx' 'no')"

echo "--- g11.3 (NEGATIVE CONTROL): flag present but /dev/kvm absent must fire"
expect_text 'svm but no /dev/kvm -> kvm-absent alert' '/dev/kvm absent' \
    "$(run_gate11 'flags : fpu svm nx' 'no')"

echo

# Executed-count gate. An aborted assertion runs NEITHER its pass nor its
# fail branch -- a bad expansion inside `cmd && pass "..." || fail "..."`
# aborts the whole AND-OR list before either call -- so a vanished check
# lowers the tally silently and the fixture still exits 0. The number below
# is what this fixture executes today (see changes/CHG-fixture-executed-count-gates.md);
# adding or removing an assertion must change it deliberately, and the
# failure message names the cause rather than reporting a green run.
EXPECTED_ASSERTIONS=30
executed=$((pass + fail))
if (( executed != EXPECTED_ASSERTIONS )); then
    printf '  FAIL  vanished-assertion: %d of %d assertions executed (pass=%d fail=%d)\n' "$executed" "$EXPECTED_ASSERTIONS" "$pass" "$fail"
    fail=$((fail + 1))
fi
printf 'assertions: %d/%d executed\n' "$executed" "$EXPECTED_ASSERTIONS"

echo "hv02 alert-rule fixtures: $pass passed, $fail failed"
if (( fail > 0 )); then exit 1; fi
exit 0
