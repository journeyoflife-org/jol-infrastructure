#!/usr/bin/env bash
# =============================================================================
# test-gate-coverage.sh — fixtures for the Makefile `test-gates` zero-coverage guard.
#
# WHY THIS EXISTS: `make test-gates` is the enforcement point for the entire watchdog
# fixture suite (infra-validate.yml runs it in the changelog-guard job). A target that
# guards others had no guard of its own: an empty or renamed scripts/maintenance/tests/
# left the bash glob unexpanded, so the loop ran once over the literal pattern and the
# suite reported a FAILED FIXTURE instead of a suite that measured nothing. See
# changes/CHG-gate-fixture-zero-coverage.md.
#
# METHOD: the target is EXTRACTED from the committed Makefile, never copied, so this
# fixture cannot pass against a stale transcription while the real recipe has changed.
# The extracted block is replayed in a throwaway sandbox Makefile under a temp dir; the
# repository tree is never mutated and no network is touched (the suite must stay
# runnable on a CI runner with no host access).
#
# Convention (per scripts/maintenance/tests/): a check that has never been observed to
# FAIL is not a check — every abort branch below is proven to fire. Anything unextractable
# ABORTS with rc=2 so an empty run cannot be read as "0 failed".
# =============================================================================
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$HERE/../../.." && pwd)"
MAKE="$REPO/Makefile"
SUITE_DIR_REL="scripts/maintenance/tests"

PASS=0; FAILED=0
ok()  { PASS=$((PASS + 1)); printf '  ok   %s\n' "$1"; }
bad() { FAILED=$((FAILED + 1)); printf '  FAIL %s\n' "$1"; }

[[ -r "$MAKE" ]] || { printf 'FATAL: cannot read %s\n' "$MAKE" >&2; exit 2; }
if ! command -v make >/dev/null 2>&1; then
    printf 'FATAL: make not available - the guard cannot be exercised\n' >&2
    exit 2
fi

WORK="$(mktemp -d 2>/dev/null)" || WORK=/tmp/gate-coverage-$$
mkdir -p "$WORK"
trap 'rm -rf "$WORK"' EXIT

# --- extraction: pull the real target out of the committed Makefile -----------
BLOCK="$(awk '/^test-gates:/{take=1} take && /^[^[:space:]#]/ && !/^test-gates:/{exit} take{print}' "$MAKE")"
FLOOR_LINE="$(grep -m1 '^GATE_MIN_FIXTURES' "$MAKE")"
FLOOR="${FLOOR_LINE##*= }"

echo "=== group 1: the extraction is real, not a vacuous pass ==="
if [[ -n "$BLOCK" ]]; then
    ok "the test-gates target was extracted ($(printf '%s\n' "$BLOCK" | wc -l | tr -d ' ') lines)"
else
    bad "no test-gates target found in the Makefile"
fi
for sym in 'GATE ABORT' 'zero-coverage' 'GATE_MIN_FIXTURES' 'shopt -s nullglob' 'GATE_STRAY'; do
    if printf '%s\n' "$BLOCK" | grep -qF -- "$sym"; then
        ok "extracted block contains the guard marker '$sym'"
    else
        bad "extracted block has no '$sym' - the guard was removed or renamed; this fixture is now decorative"
    fi
done
if [[ "$BLOCK" == *'scripts/maintenance/tests'* ]]; then
    ok "the extracted block still points at $SUITE_DIR_REL"
else
    bad "the extracted block no longer references $SUITE_DIR_REL"
fi
if [[ "$FLOOR" =~ ^[0-9]+$ ]] && (( FLOOR >= 1 )); then
    ok "floor GATE_MIN_FIXTURES parses as $FLOOR"
else
    printf 'FATAL: GATE_MIN_FIXTURES did not parse (got [%s]) - refusing to assert against a non-number\n' "$FLOOR" >&2
    exit 2
fi

# --- sandbox: replay the extracted target against a controlled tree -----------
new_sandbox() {
    local d="$WORK/$1"
    rm -rf "$d"; mkdir -p "$d/$SUITE_DIR_REL"
    {
        printf 'SHELL := /bin/bash\n'
        printf '.ONESHELL:\n'
        printf '%s\n' "$FLOOR_LINE"
        printf '%s\n' "$BLOCK"
    } > "$d/Makefile"
    printf '%s\n' "$d"
}

# stub <sandbox-dir> <count> <first-failing-index> ... writes passing fixtures
make_stubs() {
    local d="$1" n="$2"; shift 2
    local failing=("$@")
    local i f
    for (( i = 1; i <= n; i++ )); do
        f=0
        for x in "${failing[@]}"; do
            if [[ "$x" == "$i" ]]; then f=1; fi
        done
        if (( f == 1 )); then
            printf '#!/usr/bin/env bash\necho boom-%s\nexit 1\n' "$i" > "$d/$SUITE_DIR_REL/test-stub$i.sh"
        else
            printf '#!/usr/bin/env bash\nexit 0\n' > "$d/$SUITE_DIR_REL/test-stub$i.sh"
        fi
    done
}

run_gate() { # run_gate <dir> [extra make args...] -> sets OUT RC
    local d="$1"; shift
    OUT="$(cd "$d" && make test-gates "$@" 2>&1)"
    RC=$?
}

expect_has() { # expect_has <label> <needle>
    if printf '%s\n' "$OUT" | grep -qF -- "$2"; then
        ok "$1"
    else
        bad "$1 — did not find [$2] in: $(printf '%s\n' "$OUT" | head -3 | tr '\n' ' ')"
    fi
}
expect_lacks() {
    if printf '%s\n' "$OUT" | grep -qF -- "$2"; then
        bad "$1 — [$2] should not appear"
    else
        ok "$1"
    fi
}
expect_rc() {
    if [[ "$RC" != 0 ]]; then
        ok "$1 (rc=$RC)"
    else
        bad "$1 — expected a non-zero exit, got 0"
    fi
}

echo
echo "=== group 2: the directory is gone ==="
d="$WORK/nodir"; rm -rf "$d"; mkdir -p "$d"
printf 'SHELL := /bin/bash\n.ONESHELL:\n%s\n%s\n' "$FLOOR_LINE" "$BLOCK" > "$d/Makefile"
run_gate "$d"
expect_rc "a missing fixture directory fails the build"
expect_has "it says the suite cannot be measured" "is missing - the fixture suite cannot be measured"
expect_lacks "no gate summary is printed for a suite that ran nothing" "gate summary"
expect_has "make reports Error 2, the structural-abort code" "Error 2"

echo
echo "=== group 3: THE DEFECT — the directory exists but the glob matches nothing ==="
d="$(new_sandbox empty)"
run_gate "$d"
expect_rc "an empty fixture set fails the build"
expect_has "it is named as zero-coverage, not as a broken fixture" "GATE ABORT: zero-coverage"
expect_has "it states that an empty suite is not a green suite" "An empty suite is not a green suite"
expect_lacks "it does not masquerade as bash failing to find a file" "No such file or directory"
expect_lacks "it prints no ran= count" "ran="
expect_has "make reports Error 2, distinguishable from a fixture failure" "Error 2"

echo
echo "=== group 4: a .sh that the glob would skip ==="
d="$(new_sandbox stray)"
printf '#!/usr/bin/env bash\nexit 0\n' > "$d/$SUITE_DIR_REL/gate-helper.sh"
printf '#!/usr/bin/env bash\nexit 0\n' > "$d/$SUITE_DIR_REL/test-one.sh"
run_gate "$d"
expect_rc "an unmatchable .sh fails the build"
expect_has "the stray file is named so it can be fixed" "do not match test-*.sh, so the glob skips them: $SUITE_DIR_REL/gate-helper.sh"

echo
echo "=== group 5: coverage below the floor ==="
d="$(new_sandbox floor)"
printf '#!/usr/bin/env bash\nexit 0\n' > "$d/$SUITE_DIR_REL/test-one.sh"
run_gate "$d"
expect_rc "one fixture against a floor of $FLOOR fails the build"
expect_has "it reports the actual count, not a silent pass" "only 1 fixture(s) matched, the floor is GATE_MIN_FIXTURES=$FLOOR"
expect_has "it tells the author the floor is a deliberate act" "lower the floor in the Makefile as a deliberate act"

echo
echo "=== group 6: the healthy path must stay green ==="
d="$(new_sandbox healthy)"
# Index 0 never matches a stub, so this set is entirely passing.
make_stubs "$d" "$FLOOR" 0
run_gate "$d"
if [[ "$RC" == 0 ]]; then
    ok "exactly $FLOOR passing fixtures exit 0"
else
    bad "exactly $FLOOR passing fixtures should exit 0, got rc=$RC"
fi
expect_has "coverage is stated before the run" "coverage: $FLOOR fixture(s) matched, floor $FLOOR"
expect_has "the summary reports the true count" "gate summary: ran=$FLOOR fixture(s); failures: none"

echo
echo "=== group 7: a real failure is a FAILURE, not an abort (and is not masked) ==="
d="$(new_sandbox failing)"
make_stubs "$d" "$FLOOR" 3 11
run_gate "$d"
expect_rc "failing fixtures fail the build"
expect_lacks "a genuine failure is not relabelled as a coverage abort" "GATE ABORT"
expect_has "the 2026-12-12 anti-masking fix still lists both failures" "failures: $SUITE_DIR_REL/test-stub11.sh $SUITE_DIR_REL/test-stub3.sh"
expect_has "it is labelled a gate failure" "GATE FAILURE(S) above - not a pass"
expect_has "make reports Error 1, distinct from the abort's Error 2" "Error 1"

echo
echo "=== group 8: the floor is a knob, not a comment ==="
d="$(new_sandbox override)"
make_stubs "$d" 3 0
run_gate "$d" "GATE_MIN_FIXTURES=3"
if [[ "$RC" == 0 ]]; then
    ok "make test-gates GATE_MIN_FIXTURES=3 is honoured (rc=0)"
else
    bad "the command-line floor override was ignored (rc=$RC)"
fi
expect_has "coverage prints the overridden floor" "coverage: 3 fixture(s) matched, floor 3"

echo
echo "=== group 9: the live tree satisfies the guard it enforces on others ==="
live_matched="$(find "$REPO/$SUITE_DIR_REL" -maxdepth 1 -name 'test-*.sh' 2>/dev/null | wc -l | tr -d ' ')"
live_all="$(find "$REPO/$SUITE_DIR_REL" -maxdepth 1 -name '*.sh' 2>/dev/null | wc -l | tr -d ' ')"
if (( live_matched >= FLOOR )); then
    ok "the repository ships $live_matched fixtures, at or above the floor of $FLOOR"
else
    bad "the repository ships only $live_matched fixtures, below its own floor of $FLOOR"
fi
if [[ "$live_matched" == "$live_all" ]]; then
    ok "every .sh in $SUITE_DIR_REL matches test-*.sh ($live_all of $live_all)"
else
    bad "$(( live_all - live_matched )) .sh file(s) in $SUITE_DIR_REL would be skipped by the glob"
fi
if [[ "$live_matched" -gt "$FLOOR" ]]; then
    ok "the floor is a floor, not a pinned count: $live_matched live fixtures > $FLOOR and CI stays green"
else
    ok "the floor currently equals the live fixture count ($FLOOR); adding fixtures needs no edit here"
fi

echo
echo "=== group 10: the pre-guard recipe, kept here so the defect stays testable ==="
# Transcribed verbatim from the Makefile as it stood before this change. The point is not
# to re-test it but to pin what an empty suite looked like: it did NOT go green, it went red
# as a "failed fixture", which is why the guard's value is diagnosis, not gating.
LEGACY_DIR="$WORK/legacy"
mkdir -p "$LEGACY_DIR/$SUITE_DIR_REL"
# The $ below are Makefile recipe literals handed to make, never shell expansions, so the
# SC2016 hint is a false positive confined to this transcription block.
# shellcheck disable=SC2016
{
    printf 'SHELL := /bin/bash\n'
    printf '.ONESHELL:\n'
    printf 'GREEN :=\nNC :=\n'
    printf 'test-gates:\n'
    printf '\t@echo "$(GREEN)Running gate fixtures$(NC)"\n'
    printf '\t@fail=0; ran=0; failed=""; \\\n'
    printf '\tfor t in %s/test-*.sh; do \\\n' "$SUITE_DIR_REL"
    printf '\t\tran=$$((ran+1)) ; \\\n'
    printf '\t\tif bash "$$t"; then : ; else fail=1 ; failed="$$failed $$t" ; fi ; \\\n'
    printf '\tdone ; \\\n'
    printf '\techo "--- gate summary: ran=$$ran fixture(s); failures:$${failed:- none} ---" ; \\\n'
    printf '\tif [ "$$fail" -ne 0 ]; then exit 1; fi\n'
} > "$LEGACY_DIR/Makefile"
LEGACY_OUT="$(cd "$LEGACY_DIR" && make test-gates 2>&1)"
if printf '%s\n' "$LEGACY_OUT" | grep -qF 'No such file or directory'; then
    ok "the empty suite read as a missing file, exactly as the defect describes"
else
    bad "the legacy recipe no longer behaves as recorded - re-measure before trusting this fixture"
fi
if printf '%s\n' "$LEGACY_OUT" | grep -qF 'ran=1'; then
    ok "and it reported ran=1, a count of a fixture that never existed"
else
    bad "legacy ran= count not reproduced"
fi
if printf '%s\n' "$LEGACY_OUT" | grep -qF 'zero-coverage'; then
    bad "the legacy recipe unexpectedly reports zero-coverage - the guard is not what changed"
else
    ok "the legacy recipe offers no zero-coverage diagnosis (this is the gap being closed)"
fi

echo

# Executed-count gate. An aborted assertion runs NEITHER its pass nor its
# fail branch -- a bad expansion inside `cmd && pass "..." || fail "..."`
# aborts the whole AND-OR list before either call -- so a vanished check
# lowers the tally silently and the fixture still exits 0. The number below
# is what this fixture executes today (see changes/CHG-fixture-executed-count-gates.md);
# adding or removing an assertion must change it deliberately, and the
# failure message names the cause rather than reporting a green run.
EXPECTED_ASSERTIONS=39
executed=$((PASS + FAILED))
if (( executed != EXPECTED_ASSERTIONS )); then
    printf '  FAIL  vanished-assertion: %d of %d assertions executed (pass=%d fail=%d)\n' "$executed" "$EXPECTED_ASSERTIONS" "$PASS" "$FAILED"
    FAILED=$((FAILED + 1))
fi
printf 'assertions: %d/%d executed\n' "$executed" "$EXPECTED_ASSERTIONS"

printf 'gate-coverage fixtures: %s passed, %s failed\n' "$PASS" "$FAILED"
if (( FAILED > 0 )); then
    exit 1
fi
