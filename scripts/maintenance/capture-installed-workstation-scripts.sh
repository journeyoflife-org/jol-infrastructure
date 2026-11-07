#!/usr/bin/env bash
# =============================================================================
# capture-installed-workstation-scripts.sh — snapshot /usr/local/bin/jol-*.sh
# BEFORE install-workstation-scripts.sh overwrites them, and roll back from it.
#
# WHY THIS EXISTS AS A FILE AND NOT AS A SHELL BLOCK IN A RUNBOOK. The first
# version of this procedure was a fenced bash snippet in §4.4d of
# docs/runbooks/workstation-storage-990pro-home-migration.md. An operator pasted
# it into a login shell and it failed three times over, each failure mine:
#
#   1. It wrote to /root/jol-bin-capture-<TS>. /root is 700 root:root, so an
#      unprivileged mkdir fails, the loop then tried to `cp` to a directory that
#      did not exist, and the run produced nothing but errors.
#   2. Even with a writable destination, the three pre-existing scripts are mode
#      750 root:root and unreadable to uid 1000, so a capture cannot be taken
#      without root at all. The snippet never said so in a place the operator
#      could not miss.
#   3. It used `exit 1` to abort. In a script that is correct. Pasted into an
#      interactive shell it closes the session — a failure handler that destroys
#      the terminal it is reporting to.
#
# So this is a script, run with sudo, and its aborts are its own.
#
# DESIGN POINTS THAT ARE NOT COSMETIC
#
#  * The six names are DERIVED from the installer's own TARGETS array, never
#    recalled here. A hand-copied list has already produced a probe that was wrong
#    in both directions on this host.
#  * Every copy is VERIFIED by digest against its original before the run is
#    declared good. `cp -a` returning 0 is not evidence that the copy is the same
#    file.
#  * A capture is not usable until `_CAPTURE_COMPLETE` exists. That marker is
#    written last, so a truncated directory can never be mistaken for a rollback
#    point — and --rollback refuses without it.
#  * Nothing is recorded as removable unless it was measured ABSENT before
#    install. Rollback deletes only names with that evidence, individually.
#  * The destination is /var/backups/jol-workstation, on the root filesystem:
#    /tmp does not survive a reboot and /home is the thing Phase 2 moves.
#
# Usage:
#   sudo env DRY_RUN=0 ./capture-installed-workstation-scripts.sh    # capture
#   sudo env DRY_RUN=0 ./capture-installed-workstation-scripts.sh --rollback <dir>
#   ./capture-installed-workstation-scripts.sh --verify <dir>        # read-only
#   ./capture-installed-workstation-scripts.sh                       # plan, no root
#
# Rollback of this tool: it writes only inside its own timestamped capture
# directory, and --rollback restores recorded prior states; nothing else.
# =============================================================================
set -uo pipefail

SELF_DIR="$(cd "$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")" && pwd)"
INSTALLER="${INSTALLER:-$SELF_DIR/install-workstation-scripts.sh}"
BIN_DIR="${BIN_DIR:-/usr/local/bin}"
CAPTURE_ROOT="${CAPTURE_ROOT:-/var/backups/jol-workstation}"
DRY_RUN="${DRY_RUN:-1}"
TS="$(date -u +%Y%m%dT%H%M%SZ)"
CAPTURE_DIR="${CAPTURE_DIR:-$CAPTURE_ROOT/pre-install-$TS}"

say()  { printf '[%s] %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$*"; }
die()  { printf '[%s] ABORT: %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$*" >&2; exit 2; }
sha()  { sha256sum "${1:-}" 2>/dev/null | cut -d' ' -f1; }

# -----------------------------------------------------------------------------
# installed_names — the second field of each TARGETS entry, in manifest order.
# Parsed from the installer rather than duplicated here, so the two cannot drift.
# Returns nothing and fails loudly if the manifest cannot be read: an empty list
# would "succeed" by capturing zero files, which is the vacuous-gate class.
# -----------------------------------------------------------------------------
installed_names() {
    local n
    [[ -r "$INSTALLER" ]] || return 3
    n="$(awk '/^TARGETS=\(/,/^\)/' "$INSTALLER" \
            | grep -oE '"[^"]+\|[^"]+\|[0-9]+"' \
            | sed 's/^"//; s/"$//' | cut -d'|' -f2)"
    [[ -n "$n" ]] || return 1
    printf '%s\n' "$n"
}

# -----------------------------------------------------------------------------
# record_attrs — everything a rollback needs to restore the file as it was.
#
# xattrs are read through python3 os.listxattr because getfattr is NOT installed
# on this host (measured: command not found), and a tool that is absent reports
# nothing — which a careless script would write as "no xattrs". ext2 flags need
# root and return EPERM for an unprivileged caller, which is recorded as
# UNVERIFIED rather than as an empty flag set.
# -----------------------------------------------------------------------------
record_attrs() { # <path> <outfile>
    local p="${1:-}" out="${2:-}"
    {
        stat -c 'name=%n mode=%a owner=%U:%G uid=%u gid=%g size=%s mtime=%y inode=%i links=%h' "$p"
        getfacl -p -- "$p" 2>/dev/null || echo "getfacl: FAILED (rc=$?)"
        if command -v python3 >/dev/null 2>&1; then
            python3 - "$p" <<'PY'
import os, sys
try:
    a = os.listxattr(sys.argv[1])
    print("xattrs: %d %s" % (len(a), a if a else "none"))
except OSError as e:
    print("xattrs: UNVERIFIED (%s)" % e.strerror)
PY
        else
            echo "xattrs: UNVERIFIED (no python3)"
        fi
        lsattr -- "$p" 2>/dev/null | awk '{print "flags:", $1}' \
            || echo "flags: UNVERIFIED (lsattr needs privilege on this path)"
    } > "$out" 2>&1
}

capture_one() { # <installed name> -> appends to manifest, returns 0/1/2
    local n="${1:-}" src="$BIN_DIR/${1:-}" d="$2" h_src h_dst
    if [[ ! -e "$src" ]]; then
        printf '%s ABSENT-PRE-INSTALL\n' "$n" >> "$MANIFEST"
        say "absent : $src  (recorded; rollback may remove it if install creates it)"
        return 0
    fi
    if [[ ! -r "$src" ]]; then
        printf '%s UNREADABLE mode=%s owner=%s\n' "$n" "$(stat -c '%a' "$src" 2>/dev/null || echo '?')" \
            "$(stat -c '%U:%G' "$src" 2>/dev/null || echo '?')" >> "$MANIFEST"
        say "DENIED : $src is not readable by uid $(id -u) — capture cannot proceed"
        return 2
    fi
    h_src="$(sha "$src")"
    [[ -n "$h_src" ]] || { say "FAIL : cannot digest $src"; return 2; }
    cp -a -- "$src" "$d/$n" || { say "FAIL : cp -a could not copy $src"; return 2; }
    h_dst="$(sha "$d/$n")"
    if [[ "$h_src" != "$h_dst" ]]; then
        say "FAIL : the copy of $n does not match its original"
        say "       original=$h_src"
        say "       copy    =$h_dst"
        printf '%s CAPTURE-MISMATCH\n' "$n" >> "$MANIFEST"
        return 2
    fi
    record_attrs "$src" "$d/attrs/$n.txt"
    printf '%s PRESENT sha256=%s mode=%s owner=%s\n' "$n" "$h_src" \
        "$(stat -c '%a' "$src")" "$(stat -c '%U:%G' "$src")" >> "$MANIFEST"
    say "copied : $n  sha256 ${h_src:0:16}…  mode $(stat -c '%a %U:%G' "$src")  VERIFIED"
    return 0
}

# ===========================================================================
# --verify: is this capture internally sound, and do the live files still match?
# Read-only. Runs without root. Two different questions, reported separately:
# a capture can be perfectly readable while the originals have already changed
# (someone edited /usr/local/bin after the capture), which is the state in which
# installing and then rolling back would silently revert somebody else's fix.
# ===========================================================================
verify_capture() {
    local dir="${1:-}" bad=0 drift=0 n h_live
    [[ -d "$dir" ]] || { say "cannot read capture directory: $dir"; return 2; }
    [[ -r "$dir/manifest.txt" ]] || { say "no manifest.txt in $dir"; return 2; }
    if [[ -e "$dir/_CAPTURE_COMPLETE" ]]; then
        say "marker : present — this capture was finished"
    else
        say "marker : ABSENT — this capture was interrupted and is NOT a rollback point"
        bad=1
    fi
    # The manifest row is:  <name> PRESENT sha256=<h> mode=<m> owner=<o:O>
    # The first draft gated on kind matching "sha256=*". kind is "PRESENT" — the
    # digest is the THIRD field — so every row was skipped, the loop examined zero
    # entries, bad stayed 0, and --verify printed "capture verified" about files it
    # had never opened. That is the vacuous-gate class sitting in the one function
    # whose entire purpose is to notice corruption, and fixtures 4c/4d only exposed
    # it because they corrupt a file deliberately. `checked` is what keeps a
    # zero-entry scan from ever reporting success again.
    checked=0
    while read -r n kind h _rest; do
        [[ "$kind" == "PRESENT" ]] || continue
        checked=$((checked + 1))
        if [[ ! -r "$dir/$n" ]]; then
            say "MISSING : $n is recorded but not readable in the capture"; bad=1; continue
        fi
        if [[ "sha256=$(sha "$dir/$n")" != "$h" ]]; then
            say "CORRUPT : captured copy of $n no longer matches its recorded digest"; bad=1
        fi
        if [[ -r "$BIN_DIR/$n" ]]; then
            h_live="$(sha "$BIN_DIR/$n")"
            [[ -n "$h_live" && "sha256=$h_live" != "$h" ]] \
                && { say "DRIFT   : live $BIN_DIR/$n differs from the capture (install already ran, or someone edited it)"; drift=$((drift+1)); }
        fi
    done < "$dir/manifest.txt"
    if (( bad )); then say "=== capture UNUSABLE ($checked entries examined) ==="; return 1; fi
    if (( checked == 0 )); then
        say "=== capture UNUSABLE: the manifest recorded zero PRESENT entries ==="
        say "    Nothing was verified. Either the capture found an empty BIN_DIR, or"
        say "    the manifest format changed and this reader no longer understands it."
        return 1
    fi
    say "=== capture verified: $checked recorded entr$([[ $checked -eq 1 ]] && echo y || echo ies) re-hashed and matched ==="
    (( drift )) && say "NOTE: $drift live file(s) no longer match the capture — confirm this capture is the state you want to return to."
    return 0
}

# ===========================================================================
# --rollback: restore recorded prior states, remove only recorded introductions
# ===========================================================================
rollback_capture() {
    local dir="${1:-}" n kind h mode owner _rest
    [[ "$(id -u)" -eq 0 ]] || die "--rollback needs root (it writes /usr/local/bin)"
    [[ -e "$dir/_CAPTURE_COMPLETE" ]] || die "$dir has no _CAPTURE_COMPLETE marker. An interrupted capture is not a rollback point: restoring from it could delete a file whose prior state was never recorded. Refusing."
    verify_capture "$dir" || die "the capture did not verify; refusing to roll back onto unproven data"
    say "=== rollback from $dir ==="
    while read -r n kind h mode owner _rest; do
        case "$kind" in
            PRESENT)
                local u g
                [[ "$h" == sha256=* ]] || die "manifest row for $n is not the recorded format; refusing to guess"
                h="${h#sha256=}"
                mode="${mode#mode=}"; owner="${owner#owner=}"
                [[ -n "$mode" && -n "$owner" ]] \
                    || die "manifest row for $n lacks mode= or owner="
                # A glob is only honoured on the right of == / != inside [[ ]],
                # which is what shellcheck SC2203 caught in the first draft.
                [[ "$owner" == *:* ]] || die "manifest owner for $n is not user:group"
                u="${owner%%:*}"; g="${owner##*:}"
                # install(1) rather than cp so mode AND ownership are set atomically
                # from the recorded values; cp -a would preserve the capture copy's
                # ownership, which is root:root here by accident of the capture, not
                # by the recorded original.
                install -m "$mode" -o "$u" -g "$g" "$dir/$n" "$BIN_DIR/$n" \
                    || die "could not restore $n"
                [[ "$(sha "$BIN_DIR/$n")" == "$h" ]] \
                    || die "restored $n does not match its recorded digest"
                say "restored : $n mode=$mode owner=$u:$g  (digest verified)"
                ;;
            ABSENT-PRE-INSTALL)
                if [[ -e "$BIN_DIR/$n" ]]; then
                    say "removing : $BIN_DIR/$n  (measured absent before install; introduced by it)"
                    rm -f -- "$BIN_DIR/$n" || die "could not remove $n"
                else
                    say "already absent : $n"
                fi
                ;;
            *) say "skipped : $n ($kind) — no recorded prior state to restore, nothing removed" ;;
        esac
    done < "$dir/manifest.txt"
    say "=== rollback complete. Re-run the read-only checks in §4.4d before installing again. ==="
}

# ===========================================================================
# mode dispatch
# ===========================================================================
case "${1:-}" in
    --verify)   verify_capture "${2:-}"; exit $? ;;
    --rollback) rollback_capture "${2:-}"; exit $? ;;
    ""|capture) : ;;
    *) die "unknown argument: $1 (expected nothing, --verify <dir>, or --rollback <dir>)" ;;
esac

say "=== capture-installed-workstation-scripts.sh (DRY_RUN=$DRY_RUN, host=$(hostname -s)) ==="

NAMES_OUT="$(mktemp)" || die "could not allocate a temp file"
trap 'rm -f "$NAMES_OUT"' EXIT
installed_names > "$NAMES_OUT" || case $? in
    3) die "cannot read the installer manifest at $INSTALLER — the name list must be derived, not recalled" ;;
    *) die "the installer manifest at $INSTALLER produced an EMPTY name list. Refusing to 'succeed' by capturing nothing." ;;
esac
mapfile -t NAMES < "$NAMES_OUT"
say "names derived from $INSTALLER (${#NAMES[@]}): ${NAMES[*]}"
# The count is NOT asserted. An earlier draft required "at least six", which
# conflated two different things: the real vacuous risk (zero names, i.e. a
# capture that succeeds by capturing nothing) and the current length of one
# host's manifest. The empty case is already aborted by installed_names returning
# non-zero; pinning six would have made the tool unreadable to any checkout that
# legitimately lists a subset, and unusable by its own fixtures — the third time
# in this thread that an over-tight rule broke the path it was meant to protect.
(( ${#NAMES[@]} >= 1 )) || die "derived an empty name list from $INSTALLER"

if [[ "$DRY_RUN" != "1" && "$(id -u)" -ne 0 ]]; then
    die "capture needs root: the pre-existing jol-*.sh are 750 root:root and unreadable to uid $(id -u). Run: sudo env DRY_RUN=0 $0"
fi

# --- plan mode: read, report, write nothing ---------------------------------
if [[ "$DRY_RUN" == "1" ]]; then
    say "PLAN : capture directory $CAPTURE_DIR (on $(findmnt -no TARGET --target /var/backups 2>/dev/null || echo '?'), not /tmp and not /home, so it survives both a reboot and Phase 2)"
    for n in "${NAMES[@]}"; do
        p="$BIN_DIR/$n"
        if [[ ! -e "$p" ]]; then
            say "PLAN : $n would be recorded ABSENT-PRE-INSTALL"
        elif [[ ! -r "$p" ]]; then
            say "PLAN : $n exists mode $(stat -c '%a %U:%G' "$p" 2>/dev/null) but is UNREADABLE at uid $(id -u) — the plan cannot state its digest; capture requires root"
        else
            say "PLAN : $n would be copied and digest-verified (sha256 $(sha "$p" | cut -c1-16)…)"
        fi
    done
    say "PLAN : marker _CAPTURE_COMPLETE written LAST, so an interrupted run is never usable as a rollback point"
    say ""
    say "Nothing was written. Re-run: sudo env DRY_RUN=0 $0"
    exit 0
fi

# --- real capture -----------------------------------------------------------
# -m with -p applies ONLY to the deepest component created (shellcheck SC2174), so
# a single call would leave the parent at the umask default — 755 — and the
# capture's protection would rest entirely on the leaf. Set each level explicitly.
mkdir -p "$CAPTURE_ROOT"            || die "could not create $CAPTURE_ROOT"
chmod 700 "$CAPTURE_ROOT"           || die "could not lock $CAPTURE_ROOT"
mkdir -p "$CAPTURE_DIR"             || die "could not create $CAPTURE_DIR"
chmod 700 "$CAPTURE_DIR"            || die "could not lock $CAPTURE_DIR"
mkdir -p "$CAPTURE_DIR/attrs"       || die "could not create $CAPTURE_DIR/attrs"
chmod 700 "$CAPTURE_DIR/attrs"      || die "could not lock $CAPTURE_DIR/attrs"
MANIFEST="$CAPTURE_DIR/manifest.txt"
: > "$MANIFEST" || die "could not write $MANIFEST"
FAILED=0
for n in "${NAMES[@]}"; do
    rc=0; capture_one "$n" "$CAPTURE_DIR" || rc=$?
    (( rc == 0 )) || { FAILED=1; break; }
done

if (( FAILED )); then
    printf 'INTERRUPTED\n' >> "$MANIFEST"
    say "=== CAPTURE INCOMPLETE — no _CAPTURE_COMPLETE marker written ==="
    say "The installer must NOT be run against this rollback point. Left in place for inspection:"
    say "  $CAPTURE_DIR"
    say "Fix the cause and re-run; a fresh timestamped directory is created each run."
    exit 1
fi

printf 'capture-completed=%s\nhost=%s\nbin_dir=%s\ninstaller=%s\n' \
    "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$(hostname)" "$BIN_DIR" "$INSTALLER" >> "$MANIFEST"
sync
printf 'ok\n' > "$CAPTURE_DIR/_CAPTURE_COMPLETE" || die "could not write the completion marker"
sync

say "=== capture OK: $CAPTURE_DIR ==="
say "verify before installing (read-only): $0 --verify $CAPTURE_DIR"
say "rollback if needed:                  sudo env DRY_RUN=0 $0 --rollback $CAPTURE_DIR"
say ""
say "Now run install-workstation-scripts.sh. If it fails partway, this capture is"
say "the only copy of what was there before — the installer overwrites in place and"
say "keeps none."
exit 0
