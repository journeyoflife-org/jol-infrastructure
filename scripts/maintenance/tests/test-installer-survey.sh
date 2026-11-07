#!/usr/bin/env bash
# =============================================================================
# test-installer-survey.sh — fixtures for install-workstation-scripts.sh's
# pre_destination_verdict, the check that says what an install is about to
# overwrite BEFORE it overwrites it.
#
# WHY A SEPARATE SUITE rather than group 8 inside test-installer-guard.sh. That
# suite's group 5 depends on its pinned BIN_DIR staying EMPTY, and asserts it
# ("the pinned BIN_DIR stayed empty"). This suite's whole purpose is to populate a
# BIN_DIR with destinations in four different states and read the survey back.
# Putting one inside the other would have forced either a shared fixture that
# weakens group 5's guarantee or a second BIN_DIR convention in a file that is
# about the source-side dirty guard. Different concern, different fixture shape.
#
# Nothing here touches /usr/local/bin: BIN_DIR is redirected for every invocation.
# =============================================================================
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TARGET="$HERE/../install-workstation-scripts.sh"
[[ -r "$TARGET" ]] || { echo "cannot read $TARGET"; exit 2; }

PASS=0; FAILED=0
ok()    { PASS=$((PASS + 1)); printf '  ok   %s\n' "$1"; }
bad()   { FAILED=$((FAILED + 1)); printf '  FAIL %s\n' "$1"; }
check() { if [[ "$2" == "$3" ]]; then ok "$1"; else bad "$1 — expected [$2] got [$3]"; fi; }

R="$(mktemp -d)"; trap 'rm -rf "$R"' EXIT
# ===========================================================================
# group 8: the destination survey, added after the unrecorded-draft discovery
# ===========================================================================
# /usr/local/bin/jol-backup-home.sh was found to hold content (sha256 78e63ff8…,
# 16573 bytes) that exists in NO object in any repository on this host, while the
# tracked history for that path starts at cd8fdc5 — 72 minutes after the install
# that put the file there. The parity check in the verify pass does report such a
# difference, but only AFTER the writes: discovering overwritten content afterwards
# is an obituary, not a check. Group 8 pins the pre-flight survey that moved that
# comparison to the front, and especially the four-way distinction, because
# "unreadable" collapsing into "absent" is how the drift stayed invisible.
echo "=== group 8: pre_destination_verdict distinguishes four real states ==="
PDV8="$(awk '/^pre_destination_verdict\(\) \{/,/^\}/' "$TARGET")"
if [[ -z "$PDV8" ]]; then
    bad "pre_destination_verdict is not in $TARGET — the survey was not implemented"
else
    ok "pre_destination_verdict extracted from the installer under test, not copied here"
    eval "$PDV8"
    D8="$(mktemp -d)"; SRC8="$D8/src"; DST8="$D8/bin"
    mkdir -p "$SRC8" "$DST8"
    printf 'shared content\n' > "$SRC8/provision-jolhome-disk.sh"
    printf 'shared content\n' > "$DST8/jol-provision-home-disk.sh"     # identical
    printf 'other content here\n' > "$DST8/jol-backup-home.sh"          # differs
    printf 'cannot be read\n'   > "$DST8/jol-fix-backup-mount.sh"; chmod 000 "$DST8/jol-fix-backup-mount.sh"
    # jol-migrate-home.sh deliberately not created               # absent

    check "1a an existing target with matching content is IDENTICAL" "IDENTICAL" \
        "$(pre_destination_verdict "$DST8/jol-provision-home-disk.sh" "$SRC8/provision-jolhome-disk.sh")"
    V8="$(pre_destination_verdict "$DST8/jol-backup-home.sh" "$SRC8/provision-jolhome-disk.sh")"
    check "1b differing content is DIFFERS" "1" "$(case "$V8" in DIFFERS:*:*) echo 1 ;; *) echo 0 ;; esac)"
    check "1c …carrying the destination digest first" "1" \
        "$(printf '%s' "${V8#DIFFERS:}" | cut -d: -f1 | grep -cE '^[0-9a-f]{16}$')"
    check "1d …and the source digest second" "1" \
        "$(printf '%s' "${V8##*:}" | grep -cE '^[0-9a-f]{16}$')"
    check "1e a missing target is ABSENT" "ABSENT" "$(pre_destination_verdict "$DST8/jol-migrate-home.sh" "$SRC8/provision-jolhome-disk.sh")"
    check "1f an existing-but-unreadable target is UNVERIFIED" "UNVERIFIED" \
        "$(pre_destination_verdict "$DST8/jol-fix-backup-mount.sh" "$SRC8/provision-jolhome-disk.sh")"
    # The assertion that makes 8e/8f worth having: one shared token would let this
    # fixture pass whether or not the distinction exists.
    check "1g …and UNVERIFIED is NOT collapsed into ABSENT" "1" \
        "$([[ "$(pre_destination_verdict "$DST8/jol-fix-backup-mount.sh" "$SRC8/provision-jolhome-disk.sh")" != "$(pre_destination_verdict "$DST8/jol-migrate-home.sh" "$SRC8/provision-jolhome-disk.sh")" ]] && echo 1 || echo 0)"
    check "1h a source that cannot be hashed is UNVERIFIED, never IDENTICAL" "UNVERIFIED" \
        "$(pre_destination_verdict "$DST8/jol-provision-home-disk.sh" "$D8/no-such-source")"
    chmod 644 "$DST8/jol-fix-backup-mount.sh"

    # End to end, in plan mode only. DRY_RUN=1 is pinned and BIN_DIR is redirected:
    # group 5 learned that the hard way when an inherited DRY_RUN=0 would have
    # installed six files into /usr/local/bin from inside a test.
    D8B="$(mktemp -d)"; DBIN="$D8B/bin"; mkdir -p "$DBIN"
    # Real sources, deliberately mismatched destinations, so all four verdicts fire.
    cp "$HERE/../backup-workstation-home.sh" "$DBIN/jol-backup-home.sh"          # IDENTICAL
    printf 'stale host copy\n'                 > "$DBIN/jol-write-bench.sh"        # DIFFERS
    printf 'locked\n' > "$DBIN/jol-fix-backup-mount.sh"; chmod 000 "$DBIN/jol-fix-backup-mount.sh"  # UNVERIFIED
    DBEFORE="$(find "$DBIN" -mindepth 1 | sort | sha256sum | cut -d' ' -f1)"
    OUT8="$(DRY_RUN=1 BIN_DIR="$DBIN" bash "$TARGET" 2>&1)"
    RC8=$?
    chmod 644 "$DBIN/jol-fix-backup-mount.sh"
    check "1i plan mode still exits 0 with a mixed destination set" "0" "$RC8"
    # Both images must enumerate the SAME set. The first draft excluded
    # jol-fix-backup-mount.sh from the after-image only, so the two hashes could
    # never agree and the fixture failed on its own asymmetry, not on a mutation.
    # Verified separately: with the symmetric form the directory is unchanged.
    check "1j …and performed no writes to the pinned BIN_DIR" "$DBEFORE" \
        "$(find "$DBIN" -mindepth 1 | sort | sha256sum | cut -d' ' -f1)"
    check "1k the survey line is printed" "1" "$(printf '%s' "$OUT8" | grep -c '^.*destination survey:')"
    check "1l …reporting at least one identical, one differing and one unreadable" "3" \
        "$(printf '%s' "$OUT8" | grep -cE 'ALREADY MATCHES|content DIFFERS|NOT READABLE')"
    check "1m …and refusing to guess content for the unreadable one" "1" \
        "$(printf '%s' "$OUT8" | grep -c 'content comparison IMPOSSIBLE')"
    # Threshold, not equality: the name appears once in the DIFFERS block and once
    # in the survey NOTE, both intended. Asserting exactly 1 graded my guess.
    check "1n the capture tool is named when content would be replaced" "yes" \
        "$(printf '%s' "$OUT8" | grep -q 'capture-installed-workstation-scripts.sh' && echo yes || echo no)"
    check "1o …and the DIFFERS branch states the overwrite is only reversible from a capture" "1" \
        "$(printf '%s' "$OUT8" | grep -c 'the only moment it can be saved')"
    rm -rf "$D8" "$D8B"
fi

echo ""
echo "installer-survey fixtures: $PASS passed, $FAILED failed"
[[ "$FAILED" -eq 0 ]] || exit 1
exit 0
