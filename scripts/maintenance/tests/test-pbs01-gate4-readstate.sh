#!/usr/bin/env bash
# shellcheck disable=SC1091,SC2329,SC2317
# Fixture test for pbs01-health-check.sh gate 4 (prune/verify job READ STATE).
#
# WHY A FIXTURE: the real script refuses to run off pbs01 (EXPECTED_HOST guard) and writes
# /var/log/jol-pbs01 when it does run, so a test must not execute it for real. Like
# test-pbs01-gate5b.sh, this runs the ACTUAL committed gate region extracted from the shipped
# file, with proxmox-backup-manager replaced by a stub, so the fixture cannot drift from the
# artefact it protects.
#
# THE POINT: a failed query must be reported as UNVERIFIED, never as "no prune job". Before the
# fix, `... 2>/dev/null | grep -o | wc -l` turned any verb failure into the string 0, and the
# watchdog raised CRITICAL claiming the retention job did not exist — a confident wrong answer
# about backup retention, on the backup host.
set -uo pipefail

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
awk '/^# --- 4\. Retention/,/^# --- 5\. Freshness/' "$SRC" | sed '$d' > "$WORK/gate.sh"
if [[ ! -s "$WORK/gate.sh" ]]; then
    printf 'FATAL: could not extract gate 4 from %s — the fixture would test nothing\n' "$SRC" >&2
    exit 2
fi
# Anti-vacuous-pass guard: if the classifier is not in what was extracted, every assertion
# below would run against the wrong text and could only ever report success.
grep -q 'classify_job_list' "$WORK/gate.sh" || {
    printf 'FATAL: extracted region has no classify_job_list — gate 4 was not captured\n' >&2
    exit 2
}
printf 'extracted %s lines of gate 4 from %s\n' "$(wc -l < "$WORK/gate.sh")" "$SRC"

# --- Harness: the helpers gate 4 depends on --------------------------------
# shellcheck disable=SC2034  # consumed by the sourced gate region, not by this file
DATASTORE="pbs-store"
ALERT_LOG="$WORK/alerts.log"
INFO_LOG="$WORK/info.log"
ALERTS=0
MODE="present"
alert() { ALERTS=$((ALERTS + 1)); printf 'CRITICAL: %s\n' "$1" >>"$ALERT_LOG"; }
warn()  { printf 'WARN: %s\n' "$1" >>"$ALERT_LOG"; }
info()  { printf '%s\n' "$1" >>"$INFO_LOG"; }
have()  { return 0; }

proxmox-backup-manager() {
    local verb="$1"
    case "$MODE" in
        present)
            if [[ "$verb" == "prune-job" ]]; then
                printf '[{"id":"pbs-store-prune","schedule":"*-*-* 03:00"},{"id":"x"}]\n'
            else
                printf '[{"id":"pbs-store-verify"}]\n'
            fi ;;
        absent)       printf '[ ]\n' ;;
        verb-fails)   printf 'boom\n' >&2; return 1 ;;
        silent-ok)    return 0 ;;
        not-json)     printf 'Error: unable to read job configuration\n'; return 0 ;;
        schema-drift) printf '[{"name":"pbs-store-prune","schedule":"*-*-* 03:00"}]\n'; return 0 ;;
        *)            return 2 ;;
    esac
}

run_case() {
    MODE="$1"; ALERTS=0; : >"$ALERT_LOG"; : >"$INFO_LOG"
    # shellcheck disable=SC1090
    source "$WORK/gate.sh"
}
has()    { grep -qF "$1" "$ALERT_LOG"; }
hasnt()  { ! grep -qF "$1" "$ALERT_LOG"; }
infohas() { grep -qF "$1" "$INFO_LOG"; }

PRUNE_ABSENT='no prune job on pbs-store'
VERIFY_ABSENT='no verify job on pbs-store'

# --- T1: healthy — counts parsed, no alert ---------------------------------
run_case present
if infohas 'jobs: prune=2'  ; then pass "T1 prune count parsed as 2"; else fail "T1 prune count wrong: $(tr '\n' ';' <"$INFO_LOG")"; fi
if infohas 'jobs: verify=1' ; then pass "T1 verify count parsed as 1"; else fail "T1 verify count wrong"; fi
if (( ALERTS == 0 )); then pass "T1 healthy list raises no CRITICAL"; else fail "T1 raised $ALERTS alerts on a healthy datastore"; fi

# --- T2: genuine absence — original text must survive verbatim -------------
# Verbatim matters: the workstation puller dedupes on alert signature, so rewording an
# existing alert silently resets every operator's last-OK bookkeeping.
run_case absent
if has "$PRUNE_ABSENT" ; then pass "T2 empty array still alerts 'no prune job' (text unchanged)"; else fail "T2 lost the genuine-absence alert"; fi
if has "$VERIFY_ABSENT"; then pass "T2 empty array still alerts 'no verify job' (text unchanged)"; else fail "T2 lost the verify absence alert"; fi
if hasnt 'UNVERIFIED'  ; then pass "T2 a real answer is not relabelled as unread"; else fail "T2 mislabelled [] as unread"; fi

# --- T3: the regression this fixture exists to prevent ---------------------
run_case verb-fails
if hasnt "$PRUNE_ABSENT"; then pass "T3 a FAILED query no longer claims 'no prune job'"; else fail "T3 REGRESSION: failure reported as absence"; fi
if has 'prune-job list failed' ; then pass "T3 reason names the verb that failed"; else fail "T3 no reason recorded"; fi
if has 'retention state UNVERIFIED'; then pass "T3 retention reported UNVERIFIED"; else fail "T3 retention not UNVERIFIED"; fi
if has 'integrity state UNVERIFIED'; then pass "T3 integrity reported UNVERIFIED"; else fail "T3 integrity not UNVERIFIED"; fi
if (( ALERTS == 2 )); then pass "T3 unreadable state still escalates (2 CRITICALs, never silent)"; else fail "T3 expected 2 alerts, got $ALERTS"; fi

# --- T4: exit 0 but no output ----------------------------------------------
run_case silent-ok
if has 'retention state UNVERIFIED'; then pass "T4 empty stdout is UNVERIFIED, not absence"; else fail "T4 empty stdout mishandled"; fi
if hasnt "$PRUNE_ABSENT"; then pass "T4 no false absence claim from silence"; else fail "T4 claimed absence from silence"; fi

# --- T5: verb answers with prose (service down, auth broken) ---------------
run_case not-json
if has 'is not a JSON array'; then pass "T5 non-array output labelled unread"; else fail "T5 non-array output mishandled"; fi
if hasnt "$PRUNE_ABSENT"; then pass "T5 prose output not read as absence"; else fail "T5 prose output read as 'no prune job'"; fi

# --- T6: schema change — array present, "id" gone --------------------------
run_case schema-drift
if has 'carries no id field'; then pass "T6 renamed field detected as parser blindness"; else fail "T6 schema change not detected"; fi
if hasnt "$PRUNE_ABSENT"; then pass "T6 parser blindness not reported as job absence"; else fail "T6 schema change read as 'no prune job'"; fi

# Executed-count gate. An aborted assertion runs NEITHER its pass nor its
# fail branch -- a bad expansion inside `cmd && pass "..." || fail "..."`
# aborts the whole AND-OR list before either call -- so a vanished check
# lowers the tally silently and the fixture still exits 0. The number below
# is what this fixture executes today (see changes/CHG-fixture-executed-count-gates.md);
# adding or removing an assertion must change it deliberately, and the
# failure message names the cause rather than reporting a green run.
EXPECTED_ASSERTIONS=17
executed=$((PASS + FAIL))
if (( executed != EXPECTED_ASSERTIONS )); then
    printf '  FAIL  vanished-assertion: %d of %d assertions executed (pass=%d fail=%d)\n' "$executed" "$EXPECTED_ASSERTIONS" "$PASS" "$FAIL"
    FAIL=$((FAIL + 1))
fi
printf 'assertions: %d/%d executed\n' "$executed" "$EXPECTED_ASSERTIONS"

printf '\ngate 4 read-state fixture: %s\n' "$([[ $FAIL -eq 0 ]] && echo 'ALL PASS' || printf '%s FAILURE(S)\n' "$FAIL")"
if [[ $FAIL -gt 0 ]]; then exit 1; fi
exit 0
