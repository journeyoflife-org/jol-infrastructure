#!/usr/bin/env bash
# =============================================================================
# install-workstation-scripts.sh — put the workstation's root-run scripts on PATH
#
# WHY. On 2026-11-05 the operator ran:
#     sudo DRY_RUN=0 scripts/maintenance/backup-workstation-home.sh
# from ~ and got "command not found" — the path is relative to the repo, and sudo
# does not change that. The deeper cause is that three root-run scripts were
# authored with no install target, unlike every other maintenance script in this
# directory: the fleet convention (see hv01-config-backup.sh, hv01-health-check.sh,
# hv01-offline-fsck-drill.sh) is a version-controlled repo copy installed to
# /usr/local/bin with matching sha256 and mode 750 root:root. The workstation
# watchdog already follows that pattern via install-workstation-capacity-timer.sh;
# these three did not. This closes that, so a script is invoked by a stable name
# from any working directory instead of by a path someone has to remember.
#
# Idempotent, DRY_RUN by default, non-destructive (install only overwrites the
# same-managed target; it removes nothing).
#
# Usage:  sudo DRY_RUN=0 ./install-workstation-scripts.sh
#         ./install-workstation-scripts.sh            # plan, no root needed
# Rollback:
#         sudo rm /usr/local/bin/jol-{backup-home,fix-backup-mount,provision-home-disk}.sh
# =============================================================================
set -uo pipefail
PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
export PATH

REPO_DIR="$(dirname "$(readlink -f "$0")")"
BIN_DIR="${BIN_DIR:-/usr/local/bin}"
DRY_RUN="${DRY_RUN:-1}"

# repo filename            -> installed name                    -> mode
# The mode is per-target, and the split is not cosmetic. These scripts each offer a
# documented READ-ONLY invocation (--report, --verify-only, --preflight) that is meant
# to be runnable without root; at 750 root:root the operator cannot execute them at
# all, so the help text this installer prints advertises an invocation its own
# permissions forbid. 755 is safe because each one enforces `id -u == 0` on every
# mutating path in code and dies otherwise — audited per script, not assumed.
# As of this writing NO target is 750: the last one was reclassified after measuring
# that its read-only path genuinely works unprivileged. A future entry claiming
# "every path mutates" must show which branch it checked, because "750 by default"
# is how the read-only invocations became unreachable in the first place.
TARGETS=(
    # 755, not 750. This line said 750 while the script it installs documents
    # "--verify-only   # read-only, safe any time" and its own root guard exempts
    # VERIFY_ONLY from the mutation abort. Measured on this host at 18:29Z: run as uid 1000,
    # --verify-only exits 0, resolves /dev/sda1 by UUID, confirms off-device separation and
    # lists the newest backup artifacts — it reaches no fstab write, because the verify-only
    # branch exits at line 196 and the first mutation is `cp -p /etc/fstab` at 237. Leaving it
    # 750 reproduced, in the manifest, the exact defect the block above says it eliminated.
    "fix-jol-backup-mount.sh|jol-fix-backup-mount.sh|755"
    "backup-workstation-home.sh|jol-backup-home.sh|755"
    "provision-jolhome-disk.sh|jol-provision-home-disk.sh|755"
    "migrate-home-to-jolhome.sh|jol-migrate-home.sh|755"
    # 755 like the other read-only-capable tools: DRY_RUN=1 is reachable without
    # root and only plans. Its mutating paths and the 600 artifact write enforce
    # uid 0 in code, so the world-readable mode exposes no writable path.
    "record-jolhome-custody.sh|jol-record-custody.sh|755"
    # Read-only DRY_RUN plus a --report that reads the operator's own evidence dir, so
    # 755; the write path enforces uid 0 in code and cannot be reached without sudo.
    "benchmark-jolhome-writes.sh|jol-write-bench.sh|755"
)

say() { printf '[%s] %s\n' "$(date -u +%FT%TZ)" "$*"; }
run() {
    if [[ "$DRY_RUN" == "1" ]]; then printf 'DRY  : %s\n' "$*"; return 0
    fi
    printf 'APPLY: %s\n' "$*"; "$@"
}

# -----------------------------------------------------------------------------
# dirty_verdict — is the source file I am about to install the COMMITTED one?
#
# The verify pass below compares the installed copy against the REPO WORKTREE, which
# proves the copy landed intact but says nothing about whether that worktree content
# was ever committed. On a workstation where a second agent session is editing files,
# "host matches repo" can therefore mean "host matches an uncommitted draft" — the F-4
# drift class this installer exists to catch, re-appearing one level up.
#
#   $1 head_hash   $2 worktree_hash   (either may be empty when not in a git checkout)
# -----------------------------------------------------------------------------
dirty_verdict() {
    local head="${1:-}" wt="${2:-}"
    if [[ -z "$head" || -z "$wt" ]]; then printf 'NOT_IN_GIT\n'; return 0; fi
    if [[ "$head" == "$wt" ]]; then printf 'CLEAN\n'; return 0; fi
    printf 'DIRTY\n'
}

# -----------------------------------------------------------------------------
# pre_destination_verdict — what will this install do to the file that is there now?
#
# Added 2026-11-07 after a real incident. The pre-install capture found that
# /usr/local/bin/jol-backup-home.sh (sha256 78e63ff8…, 16573 bytes) matches NO
# blob in any object database on this host — not in the shared checkout, not in
# either worktree clone, not in any stash — while the tracked history for that
# path begins at cd8fdc5, stamped 17:41, i.e. 72 minutes AFTER the 16:29 install
# that put the file there. The host had been running an unrecorded draft for two
# days. `install` replaces the inode, so the next install would have destroyed the
# only copy of it, silently and irreversibly.
#
# The parity check that already exists reports exactly this fact — but only AFTER
# the writes, in the verify pass. Discovering "host and repo differ" after you
# have overwritten the host is not a check, it is an obituary. So the comparison
# moves to the front, where it can still change the operator's mind.
#
#   $1 dst   $2 src   ->  ABSENT | UNVERIFIED | IDENTICAL | DIFFERS:<dst16>:<src16>
#
# UNVERIFIED is its own answer and is never folded into ABSENT: a destination that
# exists but cannot be read is the state that hid this drift for two days.
# -----------------------------------------------------------------------------
pre_destination_verdict() {
    local dst="${1:-}" src="${2:-}" a b
    [[ -e "$dst" ]] || { printf 'ABSENT\n'; return 0; }
    if [[ ! -r "$dst" ]]; then
        printf 'UNVERIFIED\n'
        return 0
    fi
    a="$(sha256sum "$src" 2>/dev/null | cut -d' ' -f1)"
    b="$(sha256sum "$dst" 2>/dev/null | cut -d' ' -f1)"
    if [[ -z "$a" || -z "$b" ]]; then printf 'UNVERIFIED\n'; return 0; fi
    if [[ "$a" == "$b" ]]; then printf 'IDENTICAL\n'; return 0; fi
    printf 'DIFFERS:%s:%s\n' "${b:0:16}" "${a:0:16}"
}

# --- guards ------------------------------------------------------------------
HOST_ID="$(hostname -s 2>/dev/null || echo unknown)"
for h in pve-prod-hv01 pbs01 llm-prod-lt01 rag-prod-lt01 mcp-prod-lt01 her-prod-lt01; do
    [[ "$HOST_ID" == "$h" ]] && { say "ABORT: $h is a fleet host; these are the custodian workstation's scripts"; exit 2; }
done
if [[ "$DRY_RUN" != "1" && "$(id -u)" -ne 0 ]]; then
    say "ABORT: writing to $BIN_DIR needs root. Run without sudo to see the plan."
    exit 2
fi

say "=== install-workstation-scripts.sh (DRY_RUN=$DRY_RUN, host=$HOST_ID, target=$BIN_DIR) ==="

FAILED=0
SAME_COUNT=0; DIFF_COUNT=0; NEW_COUNT=0; UNKNOWN_COUNT=0
for pair in "${TARGETS[@]}"; do
    src="$REPO_DIR/${pair%%|*}"
    rest="${pair#*|}"
    dst_name="${rest%%|*}"
    mode="${rest##*|}"
    dst="$BIN_DIR/$dst_name"

    if [[ ! -f "$src" ]]; then
        say "FAIL: source missing: $src"
        FAILED=1
        continue
    fi

    # A script that cannot parse must never reach a scheduler or a sudo invocation.
    # This is the check that matters here because these scripts are run by a human
    # under sudo at a terminal, where a syntax error arrives as a wall of text and
    # is easy to misread as a data problem.
    if ! bash -n "$src" 2>/dev/null; then
        say "FAIL: syntax error in $src — refusing to install"
        FAILED=1
        continue
    fi
    # Install what was reviewed and committed, not whatever the worktree happens to hold.
    # Two agent sessions share this checkout, so this is not hypothetical.
    # NOTE on path spelling: HEAD:<path> is resolved from the REPO ROOT, while $src is
    # relative to $REPO_DIR (scripts/maintenance). A bare filename here silently resolved
    # to nothing on the first draft, which degraded every verdict to NOT_IN_GIT — a guard
    # that reports "cannot check" for every file is indistinguishable from a guard that
    # passes, so the prefix is computed and the CLEAN result is asserted by a live run.
    TOP="$(git -C "$REPO_DIR" rev-parse --show-toplevel 2>/dev/null || echo '')"
    REL=""
    if [[ -n "$TOP" && "$REPO_DIR" == "$TOP"/* ]]; then REL="${REPO_DIR#"$TOP"/}/"; fi
    # -q --verify, NOT a bare rev-parse: on a path that does not exist in HEAD, plain
    # `git rev-parse HEAD:<path>` prints the LITERAL argument to stdout while exiting
    # non-zero, and `$( … || echo '' )` cannot take that string back — it was already
    # captured. Measured here: HEADHASH became the text "HEAD:fix-jol-backup-mount.sh",
    # so every target compared unequal to a real hash and the installer refused all six
    # with a nonsense head= value. -q --verify prints nothing on failure, which is the
    # empty string dirty_verdict actually expects.
    HEADHASH="$(git -C "$REPO_DIR" rev-parse -q --verify "HEAD:${REL}${pair%%|*}" 2>/dev/null || true)"
    WTHASH="$(git hash-object "$src" 2>/dev/null || true)"
    VERDICT="$(dirty_verdict "$HEADHASH" "$WTHASH")"
    case "$VERDICT" in
        CLEAN) : ;;
        NOT_IN_GIT)
            say "NOTE: $src cannot be compared with HEAD (not a git checkout) — parity will be checked against the worktree only"
            ;;
        DIRTY)
            if [[ "${ALLOW_DIRTY:-0}" == "1" ]]; then
                say "WARN: $src differs from HEAD:${REL}${pair%%|*} — installing UNCOMMITTED worktree content (ALLOW_DIRTY=1)"
            else
                say "FAIL: $src differs from HEAD — refusing to install uncommitted content"
                say "      head=$HEADHASH  worktree=$WTHASH"
                say "      commit it, or set ALLOW_DIRTY=1 if you are installing a draft deliberately"
                FAILED=1
                continue
            fi
            ;;
    esac
    if command -v shellcheck >/dev/null 2>&1; then
        if ! shellcheck -x -S warning "$src" >/dev/null 2>&1; then
            say "FAIL: shellcheck reported problems in $src — refusing to install"
            FAILED=1
            continue
        fi
    fi

    # --- say what is about to be overwritten, while it is still recoverable -----
    PDV="$(pre_destination_verdict "$dst" "$src")"
    case "$PDV" in
        ABSENT)
            say "target : $dst does not exist — install creates it (mode $mode)"
            NEW_COUNT=$((NEW_COUNT + 1))
            ;;
        IDENTICAL)
            say "target : $dst exists, content ALREADY MATCHES the reviewed source — install changes mode only"
            SAME_COUNT=$((SAME_COUNT + 1))
            ;;
        UNVERIFIED)
            say "target : $dst exists but is NOT READABLE by uid $(id -u) — content comparison IMPOSSIBLE from here."
            say "         This is not 'absent' and not 'already correct'. Run the install as root, or read the"
            say "         destination's digest first; an unreadable destination has hidden host/repo drift before."
            UNKNOWN_COUNT=$((UNKNOWN_COUNT + 1))
            ;;
        DIFFERS:*)
            say "target : $dst content DIFFERS from the reviewed source — install will REPLACE it"
            say "         destination ${PDV#DIFFERS:}  source ${PDV##*:}"
            say "         If that content exists in no commit, this is the only moment it can be saved:"
            say "         run capture-installed-workstation-scripts.sh BEFORE DRY_RUN=0."
            DIFF_COUNT=$((DIFF_COUNT + 1))
            ;;
    esac

    run install -m "$mode" -o root -g root "$src" "$dst" || { FAILED=1; continue; }
done

say ""
say "destination survey: $SAME_COUNT already identical, $DIFF_COUNT content will change," \
    "$NEW_COUNT new, $UNKNOWN_COUNT unreadable from uid $(id -u)"
if (( DIFF_COUNT > 0 || UNKNOWN_COUNT > 0 )); then
    say "NOTE  : a capture of $BIN_DIR is the difference between 'replace' and 'destroy'."
    say "        scripts/maintenance/capture-installed-workstation-scripts.sh"
fi

echo
say "=== verify ==="
if [[ "$DRY_RUN" == "1" ]]; then
    say "DRY  : would check sha256 parity repo vs installed for each target"
    say "DRY  : then run: sudo DRY_RUN=0 $0"
else
    for pair in "${TARGETS[@]}"; do
        src="$REPO_DIR/${pair%%|*}"
        rest="${pair#*|}"
        dst="$BIN_DIR/${rest%%|*}"
        want_mode="${rest##*|}"
        [[ -f "$dst" ]] || { say "FAIL: $dst absent"; FAILED=1; continue; }
        a="$(sha256sum "$src" | cut -d' ' -f1)"
        b="$(sha256sum "$dst" | cut -d' ' -f1)"
        if [[ "$a" == "$b" ]]; then
            got_mode="$(stat -c '%a' "$dst")"
            if [[ "$got_mode" != "$want_mode" ]]; then
                say "FAIL : $(basename "$dst") is mode $got_mode, expected $want_mode — a read-only invocation may be unreachable"
                FAILED=1
            else
                say "OK   : $(basename "$dst") sha256 ${a:0:16}… identical to repo copy, mode $(stat -c '%a %U:%G' "$dst")"
            fi
        else
            say "FAIL : $(basename "$dst") differs from the repo copy — host/repo drift (the F-4 class)"
            FAILED=1
        fi
    done
fi

# --- verify the deployed trust chain, not only the deployed bytes -----------
# sha256 parity proves the copy landed. It does not prove the installed tooling
# can still find a gate it is allowed to trust: record-jolhome-custody.sh resolves
# its helper at /usr/local/bin/jol-migrate-home.sh, so if that file is present but
# does not answer --check-attestation, the recorder will refuse every attestation
# on the host and the operator will only find out at the moment they need custody.
# Catching that here costs one read-only subprocess at install time.
if [[ "$DRY_RUN" != "1" ]]; then
    HELPER="$BIN_DIR/jol-migrate-home.sh"
    if [[ ! -f "$HELPER" ]]; then
        say "FAIL : $HELPER absent — the custody recorder has nothing trustworthy to consult"
        FAILED=1
    else
        HPROBE="$(bash "$HELPER" --check-attestation /dev/null 2>/dev/null)"; HRC=$?
        if [[ "$HPROBE" == "EMPTY" && "$HRC" == "1" ]]; then
            say "OK   : gate interface answered as documented (EMPTY/rc=1) on $HELPER"
        else
            say "FAIL : $HELPER answered '$HPROBE' (rc=$HRC), expected 'EMPTY' (rc=1)"
            say "       the custody recorder will not accept it as a helper; re-install it"
            FAILED=1
        fi
        # The resolver's own trust rule, re-checked from the installer's point of
        # view: a helper the installer made group-writable would be rejected at
        # runtime, so making it so is an installation failure, not a preference.
        if [[ -n "$(find "$HELPER" -maxdepth 0 -perm /022 -print 2>/dev/null)" ]]; then
            say "FAIL : $HELPER is group- or world-writable — the recorder will reject it"
            FAILED=1
        fi
    fi
fi

echo
if (( FAILED )); then
    say "=== NOT INSTALLED — see the FAIL lines above ==="
    exit 1
fi
say "=== done ==="
say "Invoke from anywhere, e.g.:"
say "  sudo DRY_RUN=0   $BIN_DIR/jol-backup-home.sh"
say "  sudo DRY_RUN=1   $BIN_DIR/jol-provision-home-disk.sh"
say "  $BIN_DIR/jol-backup-home.sh --report        # read-only, no root"
say "  $BIN_DIR/jol-migrate-home.sh --preflight    # read-only, no root"
say "  $BIN_DIR/jol-fix-backup-mount.sh --verify-only   # read-only, no root"
say "  $BIN_DIR/jol-write-bench.sh --report        # last sustained-write measurement, no root"
say "  $BIN_DIR/jol-record-custody.sh              # DRY_RUN=1 plans unprivileged; DRY_RUN=0 needs root"
say ""
say "Phase 2 (the /home cutover) must NOT be run from a desktop session:"
say "  sudo systemctl isolate rescue.target"
say "  sudo DRY_RUN=1 $BIN_DIR/jol-migrate-home.sh    # plan"
say "  sudo DRY_RUN=0 $BIN_DIR/jol-migrate-home.sh    # copy + verify + fstab swap"
say "  sudo reboot                                    # the passphrase prompt appears here"
exit 0
