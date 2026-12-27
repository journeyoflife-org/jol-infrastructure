#!/usr/bin/env bash
# =============================================================================
# test-fleet-health-timer-unit.sh — fixtures for install-fleet-health-timer.sh.
#
# WHY THIS FILE EXISTS. The fleet's ONLY alert-delivery path is this timer: it pulls
# pve's and pbs01's watchdogs to the operator desktop every 15 minutes. The installer
# emitted a timer whose triggers were both MONOTONIC (`OnBootSec=3min` +
# `OnUnitActiveSec=15min`) while carrying `Persistent=true`, which is silently a no-op
# against a monotonic trigger — it applies to `OnCalendar=` only. After the user manager
# restarted on the 2026-11-11 boot, boot+3min had already passed and `OnUnitActiveSec`
# had no activation baseline, so no next elapse was ever computed. Measured in that state:
#     ActiveState=active  SubState=elapsed  NextElapseUSecMonotonic=infinity
#     list-timers -> NEXT column blank, LAST frozen at Sun 2026-11-08 14:15:31
# `is-enabled` and `is-active` both answered GREEN. The fleet was unwatched for four days
# across a 21 h 47 m outage of pbs01 — the only off-host backup target — and an RPO that
# reached 58 h, and the defect was found by ear, not by the monitor.
#
# Two controls, therefore: the schedule must be a CALENDAR one (so Persistent can mean
# something and a restart recomputes from wall clock), and the installer must ASSERT the
# timer is actually armed instead of trusting is-active. Both are asserted here, and the
# armed-check must be ORDERED AFTER the enable — a check that runs before the enable
# proves nothing.
#
# A THIRD control was added after the first live apply proved it necessary. assert_armed()
# failed on a host that already had the defective unit loaded, with a correct calendar file
# on disk: `enable --now` does not start an already-active unit, and daemon-reload does not
# re-arm an active timer, so the fix silently did not take effect. That is the general
# failure mode of an installer that edits a live unit, so the installer must also issue an
# explicit `restart` BEFORE it asserts — group 5.
#
# Convention (same as test-backup-timer-units.sh): unit bodies are EXTRACTED from the
# installer, never copied, so a fixture cannot drift from what gets written; an empty
# extraction aborts with rc=2 rather than passing on nothing. Run it against the pre-fix
# installer to see the red:
#   git show HEAD:scripts/maintenance/install-fleet-health-timer.sh >/tmp/prefix.sh
#   ./test-fleet-health-timer-unit.sh /tmp/prefix.sh   # MUST fail (monotonic + no restart)
#
# Exit: 0 all cases behaved, 1 a case failed, 2 the units could not be extracted.
# Read-only; no host access, no credentials, no systemd required (CI-safe).
# =============================================================================
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TARGET="${1:-$HERE/../install-fleet-health-timer.sh}"
[[ -f "$TARGET" ]] || { echo "FAIL: installer under test not found: $TARGET"; exit 2; }

PASS=0; FAIL=0
ok()   { printf '  ok   %s\n' "$1"; PASS=$((PASS+1)); }
bad()  { printf '  FAIL %s\n' "$1"; FAIL=$((FAIL+1)); }
check(){ # <description> <expected> <actual>
    if [[ "$2" == "$3" ]]; then ok "$1"; else bad "$1 — want [$2] got [$3]"; fi
}
val(){ # <body> <Key> -> the value of the first Key= line in a unit body
    printf '%s\n' "$1" | sed -n "s/^[[:space:]]*$2=//p" | head -1
}

# -----------------------------------------------------------------------------
# extract_unit <service|timer> — the heredoc body the installer will write.
# Deliberately index()-based: a literal apostrophe inside a single-quoted awk program
# closes the program mid-line and bash reports the syntax error dozens of lines later.
# -----------------------------------------------------------------------------
extract_unit() {
    awk -v u="jol-fleet-health.$1" '
        index($0, u) && index($0, "<<") { f=1; next }
        f && /^[[:space:]]*UNIT[[:space:]]*$/ { exit }
        f { print }' "$TARGET"
}

SVC="$(extract_unit service)"
TMR="$(extract_unit timer)"
[[ -n "$SVC" ]] || { echo "FAIL: extracted an EMPTY service unit — the fixture would be testing nothing"; exit 2; }
[[ -n "$TMR" ]] || { echo "FAIL: extracted an EMPTY timer unit — the fixture would be testing nothing"; exit 2; }
for body in "$SVC" "$TMR"; do
    grep -qE '^\[[A-Za-z]+\]$' <<<"$body" || { echo "FAIL: an extraction has no [Section] header"; exit 2; }
done

printf '\ngroup 1: extraction must be real, not a vacuous pass\n'
check "service body extracted"  "yes" "$([[ ${#SVC} -gt 40 ]] && echo yes || echo no)"
check "timer body extracted"    "yes" "$([[ ${#TMR} -gt 40 ]] && echo yes || echo no)"

# -----------------------------------------------------------------------------
# group 2 — THE DEFECT, asserted in both directions so a mutant cannot hide it.
# -----------------------------------------------------------------------------
printf '\ngroup 2: the timer must be a CALENDAR timer, not a monotonic one\n'
check "OnCalendar present"            "*:0/15"   "$(val "$TMR" OnCalendar)"
check "no OnBootSec (monotonic)"      ""         "$(printf '%s\n' "$TMR" | grep -E '^[[:space:]]*OnBootSec=' || true)"
check "no OnUnitActiveSec (monotonic)" ""        "$(printf '%s\n' "$TMR" | grep -E '^[[:space:]]*OnUnitActiveSec=' || true)"
check "Persistent=true (now meaningful)" "true"   "$(val "$TMR" Persistent)"
check "RandomizedDelaySec=0 (predictable)" "0"    "$(val "$TMR" RandomizedDelaySec)"
# WantedBy=timers.target is what makes a --user timer start at login at all; without it
# the unit is enabled-but-never-loaded, the same blindness in a different costume.
check "installed into timers.target"  "timers.target" "$(val "$TMR" WantedBy)"

# -----------------------------------------------------------------------------
# group 3 — every emitted key must be one systemd actually parses. The fleet lost
# IONiceClass/IONiceLevel this way (test-backup-timer-units.sh): an unknown key is
# ignored with one journal line and the control silently does nothing forever.
# -----------------------------------------------------------------------------
printf '\ngroup 3: no unknown systemd keys in either unit\n'
KNOWN='Description|Documentation|After|Wants|Type|NoNewPrivileges|PrivateTmp|ProtectSystem|ProtectHome|ReadWritePaths|RestrictSUIDSGID|LockPersonality|RestrictNamespaces|RestrictAddressFamilies|SystemCallFilter|UMask|ExecStart|Environment|TimeoutStartSec|OnCalendar|Persistent|AccuracySec|RandomizedDelaySec|WantedBy'
UNKNOWN_KEYS="$( { printf '%s\n' "$SVC"; printf '%s\n' "$TMR"; } \
    | grep -E '^[A-Za-z][A-Za-z0-9]*=' \
    | cut -d= -f1 \
    | grep -Ev "^($KNOWN)$" | sort -u | tr '\n' ' ' )"
check "all keys recognised by systemd" "" "$UNKNOWN_KEYS"

# -----------------------------------------------------------------------------
# group 4 — the sandbox keys that the pull FUNCTIONALLY depends on, asserted in the
# direction the 2026-12-06 measurement demands: ABSENCE.
#
# This group used to pin `ProtectHome=read-only`, on the reasoning that
# ProtectHome=true hides $HOME so ssh cannot read ~/.ssh/config. That reasoning was
# right about `true` and wrong about `read-only`, and the pin therefore DEFENDED the
# defect. Measured 2026-12-06: a sandboxed *user* unit runs in an unprivileged user
# namespace whose /proc/self/uid_map is "1000 1000 1", so every root-owned file is
# seen as uid 65534 (nobody) — verified for /etc/ssh/ssh_config and for
# /etc/ssh/ssh_config.d/20-systemd-ssh-proxy.conf, both uid=0 outside and uid=65534
# inside. OpenSSH rejects an Include'd config file that is not root-owned and exits
# 255 ("Bad owner or permissions on …") before opening a socket. PrivateTmp=true,
# ProtectSystem=full and ProtectHome=read-only EACH reproduce this alone, so the
# unit must carry none of them, and ReadWritePaths (meaningless without them) goes
# too. Consequence on the wire: every host answers rc=255 and the pull reports a
# permanently blind fleet — an alert nobody can distinguish from a real outage.
#
# The keys that ARE kept were each individually verified to leave ssh working.
# -----------------------------------------------------------------------------
printf '\ngroup 4: no mount-namespace sandbox (it makes ssh exit 255 on every host)\n'
for key in ProtectHome ProtectSystem PrivateTmp ReadWritePaths; do
    check "$key absent from the service unit" "" \
        "$(printf '%s\n' "$SVC" | grep -E "^[[:space:]]*$key=" || true)"
done
check "NoNewPrivileges kept (verified ssh-safe)"    "true"            "$(val "$SVC" NoNewPrivileges)"
check "seccomp filter kept (verified ssh-safe)"     "@system-service"  "$(val "$SVC" SystemCallFilter)"
check "RestrictNamespaces kept (verified ssh-safe)" "true"            "$(val "$SVC" RestrictNamespaces)"
# CapabilityBoundingSet= was measured to BREAK ssh in this unit, so its absence is a
# control too: a future "harden it further" sweep must not silently re-add it.
check "CapabilityBoundingSet absent (measured to break ssh)" "" \
    "$(printf '%s\n' "$SVC" | grep -E '^[[:space:]]*CapabilityBoundingSet=' || true)"
# Resolved at run time, never hard-coded: a fixed /home/jol passes on the custodian
# workstation and dies in CI, which is how PR #141's fixture failed.
check "runs the installed pull" "$HOME/.local/bin/jol-fleet-health-pull.sh" \
    "$(val "$SVC" ExecStart | sed "s|%h|$HOME|")"
check "one-shot, so a stuck pull cannot overlap" "oneshot" "$(val "$SVC" Type)"
check "TimeoutStartSec bounded" "180" "$(val "$SVC" TimeoutStartSec)"

# -----------------------------------------------------------------------------
# group 5 — the installer must PROVE the timer armed, and prove it AFTER making the
# new definition live. Asserting presence alone is not enough: an assertion placed
# before `enable --now` grades a unit that was never scheduled, which is how
# `is-active` stayed green. And `enable --now` alone is not enough either: it will not
# re-arm a timer that is already active, which is the state every existing install is
# in — so a `restart` must sit between the enable and the assertion.
# -----------------------------------------------------------------------------
printf '\ngroup 5: install must arm the timer, then assert the next elapse\n'
ARM_LINE="$(grep -n 'NextElapseUSecRealtime' "$TARGET" | head -1 | cut -d: -f1)"
# Anchored to the executable line: the header comment documents the same `enable --now`
# verb, and matching it would grade a line number from the prose and always pass.
EN_LINE="$(grep -nE '^[[:space:]]+systemctl --user enable --now jol-fleet-health\.timer' "$TARGET" | head -1 | cut -d: -f1)"
RS_LINE="$(grep -nE '^[[:space:]]+systemctl --user restart jol-fleet-health\.timer' "$TARGET" | head -1 | cut -d: -f1)"
CALL_LINE="$(grep -nE '^[[:space:]]*assert_armed[[:space:]]*$' "$TARGET" | head -1 | cut -d: -f1)"
check "assert_armed defined"        "yes" "$([[ -n "${ARM_LINE:-}" ]] && echo yes || echo no)"
check "enable line found (not the comment)" "yes" "$([[ -n "${EN_LINE:-}" ]] && echo yes || echo no)"
check "assert_armed called"         "yes" "$([[ -n "${CALL_LINE:-}" ]] && echo yes || echo no)"
# Defect #2: --now cannot re-arm an already-active timer, so the file would be right and
# the live schedule still wrong. Grep the executable line only, same trap as `enable`.
check "timer restarted so the new schedule is realized" "yes" \
    "$([[ -n "${RS_LINE:-}" ]] && echo yes || echo no)"
# The armed check must TOLERATE an in-flight catch-up run. Persistent=true triggers the
# service the instant the timer starts, and during that oneshot systemd legitimately
# reports an empty NextElapseUSecRealtime — asserting the elapse without waiting aborts a
# correct install, which is exactly what happened on the first live apply. Pinned so a
# future "simplification" of assert_armed cannot reintroduce the race.
check "assert_armed waits out an in-flight run (no race)" "yes" \
    "$(grep -qE 'elapsing' "$TARGET" && echo yes || echo no)"
if [[ -n "${CALL_LINE:-}" && -n "${EN_LINE:-}" ]]; then
    check "call comes AFTER enable --now" "yes" \
        "$([[ "$CALL_LINE" -gt "$EN_LINE" ]] && echo yes || echo no)"
else
    bad "call comes AFTER enable --now — one of the line numbers is missing"
fi
if [[ -n "${CALL_LINE:-}" && -n "${RS_LINE:-}" ]]; then
    check "call comes AFTER the restart" "yes" \
        "$([[ "$CALL_LINE" -gt "$RS_LINE" ]] && echo yes || echo no)"
else
    bad "call comes AFTER the restart — one of the line numbers is missing"
fi
# `set -e` is what turns a failed assert_armed into a FAILED INSTALL rather than a
# printed-and-ignored warning, so the option must stay present in the header.
check "installer runs under set -euo pipefail" "yes" \
    "$(grep -qE '^set -euo pipefail$' "$TARGET" && echo yes || echo no)"

# Executed-count gate. An aborted assertion runs NEITHER its pass nor its
# fail branch -- a bad expansion inside `cmd && pass "..." || fail "..."`
# aborts the whole AND-OR list before either call -- so a vanished check
# lowers the tally silently and the fixture still exits 0. The number below
# is what this fixture executes today (see changes/CHG-fixture-executed-count-gates.md);
# adding or removing an assertion must change it deliberately, and the
# failure message names the cause rather than reporting a green run.
EXPECTED_ASSERTIONS=28
executed=$((PASS + FAIL))
if (( executed != EXPECTED_ASSERTIONS )); then
    printf '  FAIL  vanished-assertion: %d of %d assertions executed (pass=%d fail=%d)\n' "$executed" "$EXPECTED_ASSERTIONS" "$PASS" "$FAIL"
    FAIL=$((FAIL + 1))
fi
printf 'assertions: %d/%d executed\n' "$executed" "$EXPECTED_ASSERTIONS"

printf '\nfleet-health timer fixtures: %d passed, %d failed\n' "$PASS" "$FAIL"
(( FAIL == 0 )) || exit 1
exit 0
