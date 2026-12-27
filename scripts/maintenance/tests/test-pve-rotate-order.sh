#!/usr/bin/env bash
# shellcheck disable=SC2015,SC2016
# =============================================================================
# test-pve-rotate-order.sh — structural fixture for pve-rotate-cipassword.sh.
#
# WHY (issue #128, finding recorded as evidence §15b/§15c): an operator run at
# 2026-11-01T16:31:58Z refused at the password prompt and printed "nothing was
# changed", while the host measurement at 16:47Z showed THREE new snapshots
# (`pre-f3-cipassword-20261101-1831` on VMIDs 100/101/102) and the cipassword-line
# count moved 9 -> 12. The credential was genuinely untouched (digests equal), but
# the host was not — because the script took the §0.3 snapshot BEFORE it read the
# password. Nothing in the fleet could see that: the existing fixture
# (test-pve-rotate-verify.sh) drives the archive-verification block only.
#
# This fixture pins the ORDER, off-host, by parsing the script. It needs no PVE, no
# root and no credential, so `make test-gates` can run it anywhere.
#
# Run:  bash scripts/maintenance/tests/test-pve-rotate-order.sh [path-to-script]
#       (default: the repo copy; pass `git show HEAD:` output to see it go RED)
# Exit: 0 all assertions hold, 1 any assertion fails.
# =============================================================================
set -uo pipefail

# Resolved relative to THIS FILE, not the caller's working directory. A CWD-relative default made
# this fixture unusable from anywhere else: with the target missing it fell through to `cat > "$T"`
# and read stdin, so invoked interactively it HANGS, and with stdin closed it parsed an empty file
# and reported 8 confident failures. Both behaviours were observed on 2026-12-26 while wiring
# `make test-gates` into CI, where the runner's cwd happens to be the repo root — so this fixture
# would have worked in CI and lied to any human running it from elsewhere.
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TARGET="${1:-$HERE/../pve-rotate-cipassword.sh}"
SRC="$TARGET"
if [[ ! -f "$TARGET" ]]; then
    # Piping a historical copy stays supported ("pass `git show HEAD:` output to see it go RED"),
    # but stdin is never read from a terminal and never accepted empty: an empty file yields
    # wrong verdicts, which is worse than an abort.
    if [[ -t 0 ]]; then
        printf 'FATAL: %s not found and stdin is a terminal — pass a path, or pipe `git show <ref>:%s`\n' \
            "$TARGET" "scripts/maintenance/pve-rotate-cipassword.sh" >&2
        exit 2
    fi
    T="$(mktemp 2>/dev/null || echo /tmp/rotate-order-$$.sh)"
    cat > "$T"
    if [[ ! -s "$T" ]]; then
        printf 'FATAL: stdin carried no script content — the fixture would assert against an empty file\n' >&2
        rm -f "$T"
        exit 2
    fi
    SRC="$T"
fi

pass=0; fail=0
ok()   { printf '  ok   %s\n' "$1"; pass=$((pass+1)); }
bad()  { printf '  FAIL %s: %s\n' "$1" "$2"; fail=$((fail+1)); }
line_of() { grep -nE "$1" "$SRC" | head -1 | cut -d: -f1; }

printf '%s — order + refusal-honesty fixture (%s)\n' "$(basename "$0")" "$SRC"

L_READ2="$(line_of 'read -rs PW2')"
L_SNAP="$(line_of 'qm snapshot')"
L_PREINSTALL="$(line_of 'install -d -m 700 "\$PRE_DIR"')"
L_SET="$(line_of 'qm set "\$v" --cipassword')"
L_CP="$(line_of 'cp -p "/etc/pve/qemu-server')"

# --- the four ordering assertions -------------------------------------------
[[ -n "$L_READ2" ]] && [[ -n "$L_SNAP" ]] && (( L_SNAP > L_READ2 )) \
    && ok "snapshot ($L_SNAP) is taken AFTER both reads ($L_READ2) — a refusal cannot litter" \
    || bad "snapshot-after-read" "snapshot line='${L_SNAP:-none}' read2 line='${L_READ2:-none}'"

[[ -n "$L_PREINSTALL" ]] && (( L_PREINSTALL > L_READ2 )) \
    && ok "PRE_DIR created after the reads ($L_PREINSTALL > $L_READ2) — refusal leaves no dir" \
    || bad "predir-after-read" "install line='${L_PREINSTALL:-none}'"

[[ -n "$L_CP" ]] && (( L_CP > L_READ2 )) \
    && ok ".conf.before copied after the reads ($L_CP > $L_READ2)" \
    || bad "conf-copy-after-read" "cp line='${L_CP:-none}'"

[[ -n "$L_SET" ]] && [[ -n "$L_SNAP" ]] && (( L_SET > L_SNAP )) \
    && ok "qm set ($L_SET) still happens only AFTER the snapshot ($L_SNAP) — rollback guarantee intact" \
    || bad "set-after-snapshot" "set line='${L_SET:-none}' snapshot line='${L_SNAP:-none}'"

# --- the refusal must state what it actually means --------------------------
grep -q 'returned 0 bytes' "$SRC" \
    && ok "empty input gets its own message (not merged with mismatch)" \
    || bad "empty-vs-mismatch" "no 'returned 0 bytes' branch"
grep -q 'two entries differ' "$SRC" \
    && ok "mismatch reported with LENGTHS only (character counts, never the value)" \
    || bad "mismatch-message" "no 'two entries differ' branch"
grep -qE 'nothing has been|NOTHING HAS BEEN WRITTEN' "$SRC" \
    && ok "refusal asserts the no-write claim in words the ordering can support" \
    || bad "refusal-wording" "no explicit no-write statement"
if grep -q 'empty or mismatched input; nothing was changed' "$SRC"; then
    bad "old blanket claim removed" "'nothing was changed' is still present — it was false of the host"
else
    ok "old blanket claim ('nothing was changed') removed"
fi

# --- the marker-count trap (evidence §15c) ----------------------------------
grep -q '12 IS NOT A PASS SIGNAL' "$SRC" \
    && ok "the 9->12 marker rise is documented as snapshot stanzas, not proof of rotation" \
    || bad "marker-trap-note" "the helper still invites reading 12 as a pass"

# --- self-guard: a vanished assertion must read RED, not green --------------
# Added 2026-12-27. Nine assertion sites exist above, and each executes exactly one
# of ok()/bad(). Site 6 of 9 (line 87 before this change) carried a literal dollar-brace
# inside a double-quoted message,
# so bash aborted with 'bad substitution' BEFORE ok() ran - and because that abort ends
# the whole &&/|| list, the matching bad() fallback was skipped too. The fixture then
# printed '8 passed, 0 failed' and exited 0 while one check had executed in neither
# direction. Counting executed assertions converts that silent hole into a red run.
# Deliberately fail-closed in the maintenance sense as well: adding a tenth assertion
# without raising this number turns the fixture red with a message naming the cause.
EXPECTED_ASSERTIONS=9
executed=$((pass + fail))
if (( executed != EXPECTED_ASSERTIONS )); then
    printf '  FAIL vanished-assertion: %d of %d assertions executed (pass=%d fail=%d)\n' "$executed" "$EXPECTED_ASSERTIONS" "$pass" "$fail"
    printf '       an expansion error aborts the ok/bad call AND its || fallback, so that check ran in neither direction\n'
    fail=$((fail + 1))
fi
printf 'assertions: %d/%d executed\n' "$executed" "$EXPECTED_ASSERTIONS"
printf 'result: %d passed, %d failed\n' "$pass" "$fail"
[[ $fail -eq 0 ]] || exit 1
exit 0
