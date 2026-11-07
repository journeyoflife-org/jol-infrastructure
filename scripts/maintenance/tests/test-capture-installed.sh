#!/usr/bin/env bash
# =============================================================================
# test-capture-installed.sh — fixtures for capture-installed-workstation-scripts.sh
#
# WHY THIS SUITE EXISTS. The predecessor of that tool was a fenced shell block in
# a runbook. An operator pasted it into a login shell and it failed three ways
# (writing under /root without root, reading 750 root:root files without root, and
# `exit 1` closing the session). A procedure that only works in the hands of
# somebody who already has root, and only if they notice that, is not a rollback
# plan — the whole point of a capture is that it succeeds BEFORE anything goes
# wrong.
#
# Convention (scripts/maintenance/tests/): gate code is derived from the file
# under test, never copied, and anything unreadable or unextractable ABORTS with
# rc=2 so an empty run can never read as "0 failed".
#
# Nothing here touches /usr/local/bin, /var/backups, any mount or any uid.
#
# SC2317 is disabled file-wide: the stubs below ARE reached, by the child bash
# through exported functions, which shellcheck cannot follow.
# =============================================================================
# shellcheck disable=SC2317
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TARGET="$HERE/../capture-installed-workstation-scripts.sh"
INSTALLER="$HERE/../install-workstation-scripts.sh"

PASS=0; FAILED=0
ok()   { PASS=$((PASS + 1)); printf '  ok   %s\n' "$1"; }
bad()  { FAILED=$((FAILED + 1)); printf '  FAIL %s\n' "$1"; }
check() { if [[ "$2" == "$3" ]]; then ok "$1"; else bad "$1 — expected [$2] got [$3]"; fi; }
contains() { # <desc> <needle> [haystack]
    local hay="${3:-${OUT:-}}"
    if [[ "$hay" == *"$2"* ]]; then ok "$1"; else bad "$1 — [$2] absent. tail: $(printf '%s\n' "$hay" | tail -3 | tr '\n' '|')"; fi
}

[[ -r "$TARGET" ]]    || { echo "cannot read $TARGET"; exit 2; }
[[ -r "$INSTALLER" ]] || { echo "cannot read $INSTALLER"; exit 2; }

R="$(mktemp -d)"; trap 'rm -rf "$R"' EXIT

# The capture tool requires uid 0 for its mutating paths. Rather than wrap every
# call in a nested `bash -c "...id(){...}..."` — which cannot be parsed and was
# the first draft of this file — one exported stub is defined here and switched by
# an environment flag the child inherits. FAKE_ROOT=1 says "pretend to be root" so
# the LOGIC can be exercised; group 6 leaves it 0 so the real privilege guard is
# tested against the real uid. The stub is inert unless -u is asked for.
id() {
    if [[ "${FAKE_ROOT:-0}" == "1" && "${1:-}" == "-u" ]]; then printf '0\n'; return 0; fi
    command id "$@"
}
export -f id

# ===========================================================================
echo "=== group 1: the name list is derived, and cannot silently be empty ==="
# A capture tool that captures nothing looks exactly like success. This is the
# vacuous-gate class, and it is the reason the names come from the manifest.
NAMES_TOOL="$(bash -c "TARGET='$TARGET'; source <(awk '/^installed_names\(\) \{/,/^\}/' '$TARGET'); \
    INSTALLER='$INSTALLER'; installed_names | tr '\n' ' '")"
NAMES_MANIFEST="$(sed -n '/^TARGETS=(/,/^)/p' "$INSTALLER" | grep -oE '"[^"]+\|[^"]+\|[0-9]+"' \
    | sed 's/^"//; s/"$//' | cut -d'|' -f2 | tr '\n' ' ')"
check "1a the tool's derived names equal the installer's manifest names" "$NAMES_MANIFEST" "$NAMES_TOOL"
check "1b PROBE ALIVE: that list is not empty" "1" "$([[ -n "${NAMES_TOOL// /}" ]] && echo 1 || echo 0)"
check "1c …and holds six entries" "6" "$(printf '%s\n' "$NAMES_TOOL" | wc -w | tr -d ' ')"

printf 'nothing here\n' > "$R/not-an-installer.sh"
OUT="$(bash -c "INSTALLER='$R/not-an-installer.sh' bash '$TARGET' 2>&1")"; RC=$?
check "1d an installer manifest that yields no names ABORTS rather than capturing nothing" "2" "$RC"
contains "1e …and says so explicitly" "EMPTY name list"

OUT="$(INSTALLER="$R/does-not-exist.sh" bash "$TARGET" 2>&1)"; RC=$?
check "1f an unreadable manifest aborts" "2" "$RC"
contains "1g …naming derivation, not a generic error" "must be derived"

# ===========================================================================
echo "=== group 2: plan mode performs no write ==="
W="$R/fakebin"; C="$R/capture-root"; mkdir -p "$W"
FAKE="$R/fake-installer.sh"
printf 'TARGETS=(\n    "a.sh|jol-a.sh|755"\n    "b.sh|jol-b.sh|755"\n    "c.sh|jol-c.sh|755"\n)\n' > "$FAKE"
before_count="$(find "$C" -mindepth 1 2>/dev/null | wc -l | tr -d ' ')"
OUT="$(INSTALLER="$FAKE" BIN_DIR="$W" CAPTURE_ROOT="$C" DRY_RUN=1 bash "$TARGET" 2>&1)"; RC=$?
check "2a plan mode exits 0" "0" "$RC"
# Counting paths, not hashing `find` output: the digest of an empty stream and the
# digest of "nothing exists" and the digest of "the directory exists but is empty"
# are three different things that a naive comparison can blur.
check "2b …and created no path under the capture root" "$before_count" \
    "$(find "$C" -mindepth 1 2>/dev/null | wc -l | tr -d ' ')"
check "2c …and created no scripts in BIN_DIR" "0" "$(find "$W" -type f | wc -l | tr -d ' ')"
contains "2d plan states nothing was written" "Nothing was written"

# ===========================================================================
echo "=== group 3: a real capture, verified against its originals ==="
printf 'AAAA\n' > "$W/jol-a.sh"; chmod 750 "$W/jol-a.sh"
printf 'BBBB\n' > "$W/jol-b.sh"; chmod 755 "$W/jol-b.sh"
# jol-c.sh deliberately absent, so the ABSENT-PRE-INSTALL evidence is recorded.
OUT="$(FAKE_ROOT=1 INSTALLER="$FAKE" BIN_DIR="$W" CAPTURE_ROOT="$C" DRY_RUN=0 bash "$TARGET" 2>&1)"; RC=$?
CAP="$(find "$C" -maxdepth 1 -type d -name 'pre-install-*' 2>/dev/null | head -1)"
check "3a capture exits 0" "0" "$RC"
check "3b PROBE ALIVE: a capture directory exists" "1" "$([[ -n "$CAP" && -d "$CAP" ]] && echo 1 || echo 0)"
check "3c both present files were copied" "2" "$(find "$CAP" -maxdepth 1 -name 'jol-*.sh' -type f | wc -l | tr -d ' ')"
check "3d the absent one was NOT invented" "0" "$([[ -e "$CAP/jol-c.sh" ]] && echo 1 || echo 0)"
check "3e every recorded digest matches its captured copy" "0" \
    "$(d=0; while read -r n k h _; do [[ "$k" == "sha256="* ]] || continue; a="sha256=$(sha256sum "$CAP/$n" | cut -d' ' -f1)"; [[ "$a" != "$h" ]] && d=$((d+1)); done < "$CAP/manifest.txt"; echo $d)"
check "3f …PROBE ALIVE: exactly two files carry digests" "2" "$(grep -c ' sha256=' "$CAP/manifest.txt")"
check "3g jol-c.sh is recorded ABSENT-PRE-INSTALL" "1" "$(grep -c '^jol-c.sh ABSENT-PRE-INSTALL' "$CAP/manifest.txt")"
check "3h mode is recorded per file (750 on jol-a.sh)" "1" \
    "$(awk '$1=="jol-a.sh" && $2=="PRESENT" && $4=="mode=750" {c++} END{print (c==1)?1:0}' "$CAP/manifest.txt")"
check "3i …and jol-b.sh kept its own different mode, so it is per-file not one guess" "1" \
    "$(awk '$1=="jol-b.sh" && $4=="mode=755" {c++} END{print (c==1)?1:0}' "$CAP/manifest.txt")"
check "3j attributes were captured, not stubbed" "1" "$(grep -c 'mode=' "$CAP/attrs/jol-a.sh.txt")"
check "3k …including the xattr probe result" "1" "$(grep -c 'xattrs:' "$CAP/attrs/jol-a.sh.txt")"
check "3l the completion marker exists" "1" "$([[ -e "$CAP/_CAPTURE_COMPLETE" ]] && echo 1 || echo 0)"
contains "3m it tells the operator to verify before installing" "--verify"

# ===========================================================================
echo "=== group 4: --verify detects tampering, drift and truncation ==="
OUT="$(bash "$TARGET" --verify "$CAP" 2>&1)"; RC=$?
check "4a a good capture verifies" "0" "$RC"
contains "4b …and says so" "capture verified"
contains "4c-alive …and states how many entries it actually examined" "2 recorded entries"
cp "$CAP/manifest.txt" "$R/m.bak"
printf 'deadbeef\n' > "$CAP/jol-a.sh"
OUT="$(bash "$TARGET" --verify "$CAP" 2>&1)"; RC=$?
check "4d a corrupted captured copy FAILS verification" "1" "$RC"
contains "4e …naming the file and the reason" "CORRUPT"
cp "$R/m.bak" "$CAP/manifest.txt"; printf 'AAAA\n' > "$CAP/jol-a.sh"
mv "$CAP/_CAPTURE_COMPLETE" "$R/marker"
OUT="$(bash "$TARGET" --verify "$CAP" 2>&1)"; RC=$?
check "4f a capture without its marker is declared unusable" "1" "$RC"
contains "4g …and says it was interrupted, not empty" "NOT a rollback point"
mv "$R/marker" "$CAP/_CAPTURE_COMPLETE"

# ===========================================================================
echo "=== group 5: rollback restores recorded state and removes only proven additions ==="
# Simulate the post-install world: three new files appeared, two existing were changed.
printf 'NEW-A\n' > "$W/jol-a.sh"; chmod 644 "$W/jol-a.sh"     # install replaced+reowned it
printf 'BBBB\n' > "$W/jol-b.sh"                               # unchanged
printf 'CCC\n'  > "$W/jol-c.sh"                               # introduced by install
printf 'DDD\n'  > "$W/jol-d.sh"                               # NOT in the manifest at all
OUT="$(FAKE_ROOT=1 INSTALLER="$FAKE" BIN_DIR="$W" DRY_RUN=0 bash "$TARGET" --rollback "$CAP" 2>&1)"; RC=$?
check "5a rollback of a verified capture exits 0" "0" "$RC"
check "5b jol-a.sh content was restored to the captured original" "AAAA" "$(cat "$W/jol-a.sh")"
check "5c …and its recorded mode, not the install's mode" "750" "$(stat -c '%a' "$W/jol-a.sh")"
check "5d jol-c.sh was removed (measured absent before install)" "0" "$([[ -e "$W/jol-c.sh" ]] && echo 1 || echo 0)"
check "5e …and jol-d.sh, which the capture never recorded, was LEFT ALONE" "1" "$([[ -f "$W/jol-d.sh" ]] && echo 1 || echo 0)"
check "5f the restored file re-hashes to the manifest digest" "0" \
    "$(want=$(grep '^jol-a.sh PRESENT' "$CAP/manifest.txt" | sed 's/.*sha256=\([0-9a-f]*\).*/\1/'); got=$(sha256sum "$W/jol-a.sh" | cut -d' ' -f1); [[ "$want" == "$got" ]] && echo 0 || echo 1)"

# Rollback must refuse an unverified capture rather than improvise.
mv "$CAP/_CAPTURE_COMPLETE" "$R/marker2"
OUT="$(FAKE_ROOT=1 INSTALLER="$FAKE" BIN_DIR="$W" DRY_RUN=0 bash "$TARGET" --rollback "$CAP" 2>&1)"; RC=$?
check "5g rollback refuses a capture with no completion marker" "2" "$RC"
contains "5h …and says why in rollback terms" "not a rollback point"
check "5i …and it removed nothing while refusing" "1" "$([[ -f "$W/jol-d.sh" ]] && echo 1 || echo 0)"
mv "$R/marker2" "$CAP/_CAPTURE_COMPLETE"

# ===========================================================================
echo "=== group 6: privilege is enforced where it actually matters ==="
NOPRIV="$R/nopriv"
# FAKE_ROOT deliberately NOT set here: this fixture is the privilege guard, and it
# only means something against the calling uid.
OUT="$(DRY_RUN=0 CAPTURE_ROOT="$NOPRIV" BIN_DIR="$W" bash "$TARGET" 2>&1)"; RC=$?
check "6a an unprivileged real capture aborts with rc=2, not a silent partial" "2" "$RC"
contains "6b …naming the reason rather than saying 'permission denied'" "needs root"
# Deliberately asserted against a temp CAPTURE_ROOT, not the real
# /var/backups/jol-workstation: once an operator performs a genuine capture that
# directory exists, and a fixture keyed to host state would turn a correct tool
# into a red build.
check "6c …and the abort created no capture tree" "absent" \
    "$([[ -e "$NOPRIV" ]] && echo present || echo absent)"
OUT="$(DRY_RUN=1 bash "$TARGET" --rollback "$CAP" 2>&1)"; RC=$?
check "6d --rollback needs root even though it takes no DRY_RUN" "2" "$RC"

echo ""
echo "capture fixtures: $PASS passed, $FAILED failed"
[[ "$FAILED" -eq 0 ]] || exit 1
exit 0
