#!/usr/bin/env bash
# shellcheck disable=SC2015,SC2016
# =============================================================================
# test-stamp-git-depth-proof.sh — the F-44 acceptance test, run as a gate fixture.
#
# WHY (F-44, finding recorded in changes/CHG-stamp-rule2-claims.md §11 of #352): the stamp gate has a
# strongest rule (rule 2: a `...Z` stamp may not be later than the commit that carries the line) and CI
# never ran it — no job invoked `--git`. Turning it on in CI is only safe if a shallow checkout cannot
# produce a false PASS, because `actions/checkout` defaults to `fetch-depth: 1` on 19 of the 20 checkout
# steps in this repository. F-61 measured exactly that failure: in a shallow clone `git blame` SUCCEEDS,
# attributing the line to a graft boundary whose committer-time is the fetch instant, so rule 2 vouched
# for a broken stamp and printed `STAMP CHECK PASS (8 file(s) … + commit-bound for 533 of 533)`.
#
# This fixture pins the A/B that F-44 depends on, off-host, needing no network, no root and no live
# repository shape: ONE commit, ONE checker, TWO checkout depths, and the depths must be the only
# difference. It also pins the anti-vacuity facts — that rule 1 alone cannot see the stamp at all, and
# that the fixture's stamp is not exempted by the debt baseline (an exempted stamp would make every
# assertion below pass while proving nothing).
#
# Run:  bash scripts/maintenance/tests/test-stamp-git-depth-proof.sh [path-to-checker]
# Exit: 0 all assertions hold, 1 any assertion fails, 2 a precondition is unmet.
# =============================================================================
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
CHECKER="${1:-$HERE/../check-record-stamps.py}"

command -v git >/dev/null 2>&1 || { printf 'FATAL: git is not on PATH, so the two checkout shapes cannot be built\n' >&2; exit 2; }
command -v python3 >/dev/null 2>&1 || { printf 'FATAL: python3 is not on PATH\n' >&2; exit 2; }
if [[ ! -f "$CHECKER" ]]; then
    # Never read stdin and never assert against an empty file: both were observed in this suite and both
    # produce confident wrong verdicts.
    printf 'FATAL: checker not found at %s\n' "$CHECKER" >&2
    exit 2
fi

TMP="$(mktemp -d)" || { printf 'FATAL: mktemp failed\n' >&2; exit 2; }
# Indirect trap usage of a named function reads as dead code to shellcheck (SC2329); inline it.
trap 'rm -rf "$TMP"' EXIT

# Hermetic: strip ambient GIT_* pointers, ignore user/system config, pin the instants.
g() { env -u GIT_DIR -u GIT_WORK_TREE -u GIT_INDEX_FILE -u GIT_OBJECT_DIRECTORY \
        -u GIT_ALTERNATE_OBJECT_DIRECTORIES -u GIT_COMMON_DIR -u GIT_PREFIX \
        GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 \
        git "$@"; }
IDENT=(-c user.name=fixture -c user.email=fixture@invalid -c commit.gpgsign=false -c gc.auto=0)

now=$(date -u +%s)
old=$(( now - 45 * 86400 ))          # commit 1: the line arrives
recent=$(( now - 86400 ))            # commit 2: touches a DIFFERENT file
bstamp=$(( now - 25 * 86400 ))       # 20 days after commit 1, still 25 days in the PAST
STAMP="$(date -u -d "@$bstamp" +%Y-%m-%dT%H:%M:%SZ)"
ISO_OLD="$(date -u -d "@$old" +%Y-%m-%dT%H:%M:%S+00:00)"
ISO_NEW="$(date -u -d "@$recent" +%Y-%m-%dT%H:%M:%S+00:00)"

REPO="$TMP/src"; FULL="$TMP/full"; SHALLOW="$TMP/shallow"
mkdir -p "$REPO"
printf '| %s | @fixture | class-B row: past of now, future of its commit | repo | #0 |\n' "$STAMP" > "$REPO/LEDGER.md"
g -C "$REPO" init -q
g -C "$REPO" add LEDGER.md
GIT_AUTHOR_DATE="$ISO_OLD" GIT_COMMITTER_DATE="$ISO_OLD" g -C "$REPO" "${IDENT[@]}" commit -q -m ledger
printf 'touched by the newer commit only\n' > "$REPO/OTHER.md"
g -C "$REPO" add OTHER.md
GIT_AUTHOR_DATE="$ISO_NEW" GIT_COMMITTER_DATE="$ISO_NEW" g -C "$REPO" "${IDENT[@]}" commit -q -m newer
g clone -q "$REPO" "$FULL"
g clone -q --depth 1 "file://$REPO" "$SHALLOW"

pass=0; fail=0
ok()  { printf '  ok   %s\n' "$1"; pass=$((pass+1)); }
bad() { printf '  FAIL %s: %s\n' "$1" "$2"; fail=$((fail+1)); }

run_git_mode() {           # $1 = worktree, $2... = extra args; echoes "rc|output"
    local out rc
    out="$(cd "$1" && python3 "$CHECKER" --git LEDGER.md 2>&1)"; rc=$?
    printf '%d\n%s' "$rc" "$out"
}

printf '%s — F-44 shallow/full A/B fixture (checker: %s)\n' "$(basename "$0")" "$CHECKER"

# --- the two shapes really exist (otherwise every assertion below is vacuous) --
if [[ -d "$FULL/.git" ]] && grep -q "^ref: " "$SHALLOW/.git/HEAD" 2>/dev/null && [[ -f "$SHALLOW/.git/shallow" ]]; then
    ok "both shapes built: full has .git/, shallow has the shallow marker file"
else
    bad "shapes" "full=$( [[ -d "$FULL/.git" ]] && echo y || echo n) shallow-marker=$( [[ -f "$SHALLOW/.git/shallow" ]] && echo y || echo n)"
fi

sh_full=$(g -C "$FULL" rev-parse --is-shallow-repository)
sh_allow=$(g -C "$SHALLOW" rev-parse --is-shallow-repository)
[[ "$sh_full" == "false" ]] && ok "the full clone reports is-shallow-repository=false (the CI step's precondition)" \
                           || bad "full depth" "is-shallow=$sh_full"
[[ "$sh_allow" == "true" ]] && ok "the depth-1 clone reports is-shallow-repository=true (what a default checkout looks like)" \
                           || bad "shallow depth" "is-shallow=$sh_allow"

# --- anti-vacuity 1: rule 1 alone cannot see this stamp at all -----------------
r1out=$(cd "$FULL" && python3 "$CHECKER" LEDGER.md 2>&1); r1rc=$?
if [[ $r1rc -eq 0 ]] && grep -q "STAMP CHECK PASS" <<<"$r1out"; then
    ok "rule 1 alone PASSES on this file — the defect is history-only, so depth is what protects it"
else
    bad "rule-1 blindness" "rc=$r1rc — rule 1 was supposed to be unable to see a class-B stamp"
fi

# --- anti-vacuity 2: the stamp must NOT be exempted by the debt baseline -------
if grep -q "\"CHANGELOG.md:$STAMP\"" "$CHECKER"; then
    bad "baseline collision" "the fixture stamp is baselined, so the run would pass while proving nothing"
else
    ok "the fixture stamp is not in STAMP_DEBT_BASELINE — the finding below is genuinely detected"
fi

# --- the full clone: rule 2 catches it and says so in ratio form ---------------
full=$(run_git_mode "$FULL"); frc=${full%%$'\n'*}; fout=${full#*$'\n'}
[[ "$frc" == "1" ]] && ok "full clone + --git exits 1 (rc=$frc)" \
                   || bad "full rc" "expected 1, got $frc :: $(head -1 <<<"$fout")"
grep -q "$STAMP" <<<"$fout" && grep -qi "future of its own commit" <<<"$fout" \
    && ok "full clone names the stamp AND the cause (rule 2 executed, not merely printed)" \
    || bad "full message" "$(head -2 <<<"$fout")"
grep -q "commit-bound for 1 of 1" <<<"$fout" \
    && ok "full clone states the ratio it achieved (F-50: a bare '+ commit-bound' claim was the defect)" \
    || bad "full ratio" "$(grep -o 'commit-bound for [0-9]* of [0-9]*' <<<"$fout" | head -1)"

# --- the shallow clone: it must REFUSE, not pass -------------------------------
shw=$(run_git_mode "$SHALLOW"); src=${shw%%$'\n'*}; sout=${shw#*$'\n'}
[[ "$src" == "2" ]] && ok "shallow clone + --git exits 2 — fail-closed, the F-61 behaviour CI depends on" \
                   || bad "shallow rc" "expected 2, got $src :: $(head -1 <<<"$sout")"
grep -q "STAMP CHECK INCOMPLETE" <<<"$sout" && ! grep -q "STAMP CHECK PASS" <<<"$sout" \
    && ok "shallow prints INCOMPLETE and never a PASS" \
    || bad "shallow verdict" "$(head -2 <<<"$sout")"
grep -qi "shallow" <<<"$sout" \
    && ok "the refusal names shallowness as the reason, so an operator can fix the checkout not the record" \
    || bad "shallow reason" "$(head -1 <<<"$sout")"
! grep -q "commit-bound for 1 of 1" <<<"$sout" \
    && ok "the shallow run makes NO commit-bound claim — before F-61 it claimed one from a graft" \
    || bad "shallow overclaim" "a grafted history reported a bound ratio"

# --- the A/B itself: depth is the only variable -------------------------------
if [[ "$frc" != "$src" ]] && [[ -f "$FULL/LEDGER.md" ]] && cmp -s "$FULL/LEDGER.md" "$SHALLOW/LEDGER.md"; then
    ok "same file, same checker, different depth -> different verdict ($frc vs $src): depth is load-bearing"
else
    bad "A/B" "rc full=$frc shallow=$src, files identical=$(cmp -s "$FULL/LEDGER.md" "$SHALLOW/LEDGER.md" && echo y || echo n)"
fi

# --- self-guard: a vanished assertion must read RED, not green -----------------
EXPECTED_ASSERTIONS=13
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
