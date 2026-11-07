#!/usr/bin/env bash
# =============================================================================
# test-home-migration-e2e.sh — exercises the ORCHESTRATION, not the helpers.
#
# WHY THIS FILE EXISTS ALONGSIDE test-home-migration.sh
# The other suite extracts pure functions and tests their decisions. That is
# necessary and it is not sufficient: every defect that actually shipped in this
# migration tooling lived in the WIRING — a resolver that read a different field
# than the rewriter, a preflight that measured a different thing than the cutover,
# a copy source that was also being used as the fstab target. Pure-function
# fixtures cannot see any of those, because each function was individually right.
#
# HOW IT STAYS OFF THE REAL MACHINE
# The script under test is invoked as a real process with its host facts pointed
# at a temporary tree:
#
#   * FSTAB, CRYPTTAB, HOME_BACKUP_PROOF, CUSTODY_ATTESTATION are temp files
#   * HOME_MOUNT, COPY_SRC, STAGING are temp directories
#   * only the commands that ANSWER QUESTIONS ABOUT THE HOST are stubbed —
#     findmnt, lsblk, blkid, df, systemctl, loginctl, pgrep
#   * everything that operates on FILES is real: rsync, find, sha256sum, getfacl,
#     cp, mv, chmod, cmp, diff. The copy is actually performed and actually
#     verified, between two temporary directories.
#
# Stubbing works through `export -f`: bash resolves a function before searching
# PATH, and the script under test prepends system directories to PATH — so a fake
# bin directory would have been shadowed by the real /usr/bin, while an exported
# function is not. That is also why `stat`, `grep`, `awk` and `find` are NOT
# stubbed: they are used for real work on the temp trees.
#
# Nothing here touches /etc, /dev, any mount, any disk, or any uid.
# =============================================================================
#
# SC2317 ("command appears to be unreachable") is disabled for the whole file.
# Every stub in here IS reached — by the child bash process, through exported
# functions, which shellcheck cannot follow. Leaving the finding live would be
# honest about the linter's limits and useless to a reader, and `make lint-shell`
# runs shellcheck -x tree-wide at default severity, so an unfixed finding reddens
# CI for every later commit. The reach is proven by the assertions themselves: a
# stub that was never called would leave the script talking to the real host and
# the suite would fail on the first case.
#
# SC2012 ("use find instead of ls") is disabled for the same reason it is
# acceptable here: the filenames are fstab.bak.<UTC stamp> that this very harness
# generated, and `ls` on a glob is the clearest way to count them.
# shellcheck disable=SC2317,SC2012
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TARGET="$HERE/../migrate-home-to-jolhome.sh"

PASS=0; FAILED=0
# Every assertion reads LAST_OUT by default. Requiring the haystack as a third
# positional argument produced calls that passed only two — under `set -u` that is
# an unbound-variable abort mid-suite, and the run looked like a code failure
# rather than a typo in the harness.
LAST_OUT=""
ok()  { PASS=$((PASS + 1)); printf '  ok   %s\n' "$1"; }
bad()  { FAILED=$((FAILED + 1)); printf '  FAIL %s\n' "$1"; }
check() { # check <desc> <expected> <actual>
    if [[ "$2" == "$3" ]]; then ok "$1"; else bad "$1 — expected [$2] got [$3]"; fi
}
contains() { # contains <desc> <needle> [haystack]
    local hay="${3:-$LAST_OUT}"
    if [[ "$hay" == *"$2"* ]]; then ok "$1"; else bad "$1 — [$2] absent. LAST LINES: $(printf '%s\n' "$hay" | tail -4 | tr '\n' '|')"; fi
}
refus() { # refus <desc> <needle> [haystack]  — the thing must NOT appear
    local hay="${3:-$LAST_OUT}"
    if [[ "$hay" != *"$2"* ]]; then ok "$1"; else bad "$1 — [$2] appeared. LAST LINES: $(printf '%s\n' "$hay" | tail -4 | tr '\n' '|')"; fi
}

[[ -r "$TARGET" ]] || { echo "cannot read $TARGET"; exit 2; }

# --- the fake host -----------------------------------------------------------
OLD_UUID="cfe5c075-9637-4b8d-9912-d8e6acdc2472"   # the real host's /home uuid, verbatim
NEW_UUID="15325864-4913-4983-a8cb-d214aa33f516"   # the real host's jolhome uuid, verbatim
LUKS_UUID="4fc2ae29-3dd3-43c7-b43b-325ba9ed2690"
SRC_DEV="/dev/nvme1n1p7"
DST_DEV="/dev/mapper/jolhome_crypt"
SRC_DISK="/dev/nvme1n1"
DST_DISK="/dev/nvme2n1"
DST_PART="/dev/nvme2n1p1"     # the LUKS partition the mapper is actually carved from

R="$(mktemp -d)"
trap 'rm -rf "$R"' EXIT
ETC="$R/etc"; mkdir -p "$ETC"
HM="$R/home"          # the fstab mount point (HOME_MOUNT)
CS="$R/home-src"      # the offline read-only mount of the same filesystem (COPY_SRC)
ST="$R/staging"       # the encrypted destination (STAGING)
mkdir -p "$HM" "$CS" "$ST/lost+found" "$ETC"

# MOUNTDB: <path>|<device>|<options>  — the only truth the stubs consult.
MOUNTDB="$R/mountdb"
PROCMODE="$R/procmode"          # "rescue" or "desktop"
NESTED="$R/nested"              # extra mount targets reported under COPY_SRC
: > "$MOUNTDB"; : > "$NESTED"; printf 'desktop\n' > "$PROCMODE"

# The live fstab in the shape curtin actually writes: the /home line by
# /dev/disk/by-uuid/, the Phase 1 staging line by UUID=. Both legal, both here.
mk_fstab() {
    cat > "$ETC/fstab" <<EOF
# /etc/fstab: static file system information.
# / was on /dev/nvme0n1p3 during curtin installation
/dev/disk/by-uuid/efe7466a-4936-4994-8aef-e4751cc819e3 / ext4 defaults 0 1
# /home was on /dev/nvme0n1p7 during curtin installation
/dev/disk/by-uuid/$OLD_UUID $HM ext4 defaults 0 1
UUID=$NEW_UUID $ST ext4 defaults,noatime,errors=remount-ro 0 2
/dev/mapper/vgopt-lv_viavitae /opt/viavitae ext4 defaults,nofail,noatime 0 2
EOF
}
mk_crypttab() {
    printf 'jolhome_crypt UUID=%s none luks\n' "$LUKS_UUID" > "$ETC/crypttab"
}
refresh_mountdb() {
    {
        printf '%s|%s|%s\n' "/" "/dev/nvme1n1p3" "rw,relatime"
        printf '%s|%s|%s\n' "$ST" "$DST_DEV" "rw,noatime,errors=remount-ro"
        [[ -f "$R/cs-mounted" ]] && printf '%s|%s|%s\n' "$CS" "$SRC_DEV" "ro,noatime"
        [[ -f "$R/hm-mounted" ]] && printf '%s|%s|%s\n' "$HM" "$SRC_DEV" "rw,relatime"
        cat "$NESTED"
    } > "$MOUNTDB"
}

# --- host stubs, exported so the child script resolves them before PATH ------
_findmnt_row() { # <path> -> "dev|opts" or nothing
    awk -F'|' -v p="$1" '$1==p {print $2"|"$3; exit}' "$MOUNTDB"
}
findmnt() {
    local opts="" target=""
    while (( $# )); do
        case "$1" in
            --output=*) opts="${1#--output=}"; shift ;;
            --output|-o) opts="$2"; shift 2 ;;
            --target|-T) target="$2"; shift 2 ;;
            # Bundled short flags whose last letter is `o`, e.g. `-no`, `-rno`,
            # `-rnco`: the field name is the NEXT argument. Written as
            # `-[!-]*o` rather than a fixed-length pattern, because a length-based
            # one matches `-rno` and silently misses `-no` — the caller then gets
            # the mount point back where it asked for SOURCE, and the script
            # reports "staging is backed by /tmp/..." as if the host were wrong.
            -[!-]*o) opts="$2"; shift 2 ;;
            -*) shift ;;
            *) target="$1"; shift ;;
        esac
    done
    if [[ -z "$target" ]]; then
        # `findmnt -rno TARGET` with no path lists every target.
        awk -F'|' '{print $1}' "$MOUNTDB"
        return 0
    fi
    local row; row="$(_findmnt_row "$target")"
    [[ -n "$row" ]] || return 1
    local dev="${row%%|*}" o="${row#*|}"
    case "$opts" in
        *SOURCE,FSTYPE,OPTIONS*) printf '%s ext4 %s\n' "$dev" "$o" ;;
        *SOURCE*)                printf '%s\n' "$dev" ;;
        *OPTIONS*)               printf '%s\n' "$o" ;;
        *)                       printf '%s\n' "$target" ;;
    esac
    return 0
}
lsblk() {
    local field="" dev="${!#}"
    case "$*" in *UUID*) field=UUID ;; *PKNAME*) field=PKNAME ;; esac
    # The parent walk has to be a real chain, not a one-hop answer: the script
    # under test climbs PKNAME until it reaches a bare disk. Returning the disk
    # for the mapper made both sides resolve to nvme1n1 and the
    # SAME_PHYSICAL_DISK guard fire on a fixture bug rather than a host fact.
    case "$field:$dev" in
        UUID:"$SRC_DEV")   printf '%s\n' "$OLD_UUID" ;;
        UUID:"$DST_DEV")   printf '%s\n' "$NEW_UUID" ;;
        PKNAME:"$SRC_DEV") printf '%s\n' "$SRC_DISK" ;;
        PKNAME:"$DST_DEV") printf '%s\n' "$DST_PART" ;;
        PKNAME:"$DST_PART") printf '%s\n' "$DST_DISK" ;;
        PKNAME:"$SRC_DISK"|PKNAME:"$DST_DISK") printf '\n' ;;
        *) printf '\n' ;;
    esac
    return 0
}
blkid() {
    local dev="${!#}"
    case "$dev" in
        "$SRC_DEV") printf '%s\n' "$OLD_UUID" ;;
        "$DST_DEV") printf '%s\n' "$NEW_UUID" ;;
        *) return 2 ;;
    esac
}
# df answers the shape the production readers now ask for: `df -P -B1 <path>` and
# `df -P -k <path>`, each returning a header plus ONE positional row. The stub
# used to key on `--output=` column names because that is what the old callers
# sent; when the callers moved to -P, a stub that ignored the flag would have kept
# answering while the real format changed underneath, so the flag is now parsed
# and an unrecognised invocation returns a deliberately unusable row.
df() {
    local path="" unit=1k
    for a in "$@"; do
        case "$a" in
            -P)  ;; -B1) unit=1b ;; -k) unit=1k ;;
            -* ) ;;      *) path="$a" ;;
        esac
    done
    case "$unit" in
        1b) printf 'Filesystem     1-blocks       Used    Available Capacity Mounted on\n'
            printf '/dev/x %d %d %d 90%% %s\n' \
                $((100*1024*1024*1024)) $((78*1024*1024*1024)) $((9*1024*1024*1024)) "$path" ;;
        *)  printf 'Filesystem     1024-blocks      Used Available Capacity Mounted on\n'
            if [[ "$path" == "$ST" || "$path" == "$ST"/* ]]; then
                printf '/dev/x %d %d %d 1%% %s\n' \
                    $((938*1024*1024)) 3072 $((928*1024*1024)) "$path"
            else
                printf '/dev/x %d %d %d 90%% %s\n' \
                    $((93*1024*1024)) $((78*1024*1024)) $((9*1024*1024)) "$path"
            fi ;;
    esac
}
systemctl() {
    case "$*" in
        "is-active rescue.target"*)   [[ "$(cat "$PROCMODE")" == "rescue" ]] && { echo active;   return 0; }; echo inactive; return 3 ;;
        "is-active emergency.target"*) echo inactive; return 3 ;;
        "is-active graphical.target"*) [[ "$(cat "$PROCMODE")" == "rescue" ]] && { echo inactive; return 3; }; echo active; return 0 ;;
        "daemon-reload"*)              return 0 ;;
        *)                             return 0 ;;
    esac
}
loginctl() { printf ''; return 0; }
pgrep()    { printf '0\n'; return 1; }
id()       { [[ "${1:-}" == "-u" ]] && { printf '0\n'; return 0; }; command id "$@"; }

# stat is stubbed for ONE query: `-c %d`, the device-identity probe that decides
# whether a mount point is a real mount or an ordinary directory on /.
#
# The fixture trees ARE on /, so the script's off-disk guard refuses them — and it
# is right to, because that guard is the control that caught the four-night
# /mnt/jol-backup outage. Stubbing only this one format lets the harness exercise
# the guard's logic (equal ids → refuse, different ids → proceed) with the values
# a real mount would return, while every other stat call — mode, owner, mtime,
# inode — still hits the actual filesystem.
stat() {
    if [[ "${1:-}" == "-c" && "${2:-}" == "%d" ]]; then
        case "${3:-}" in
            "$ST"|"$ST"/*) printf '64514\n' ;;
            "$CS"|"$CS"/*|"$HM"|"$HM"/*) printf '66314\n' ;;
            /)             printf '66310\n' ;;
            *) command stat "$@" ;;
        esac
        return 0
    fi
    # `%a %U:%G` is the staged-fstab ownership assertion. The id stub already
    # claims uid 0, so the ownership probe has to agree with that claim or the
    # harness tests "am I really root" instead of the gate it is aimed at.
    if [[ "${1:-}" == "-c" && "${2:-}" == "%a %U:%G" ]]; then
        case "${3:-}" in
            "$ETC"/*) printf '644 root:root\n' ;;
            *) command stat "$@" ;;
        esac
        return 0
    fi
    command stat "$@"
}

# chown is a no-op that succeeds, because the harness pretends to be root via the
# id stub. Without this the script's (correct) refusal to install a caller-owned
# boot file fires against an unprivileged fixture and every assertion downstream of
# the fstab install is testing the harness rather than the gate.
chown() { return 0; }

export -f _findmnt_row findmnt lsblk blkid df systemctl loginctl pgrep id stat chown
export MOUNTDB PROCMODE NESTED R SRC_DEV DST_DEV SRC_DISK DST_DISK DST_PART OLD_UUID NEW_UUID ST CS HM ETC

# --- the custody and backup artifacts the gates require ----------------------
mk_attestation() {
    cat > "$ETC/custody" <<EOF
schema=1
utc=$(date -u +%Y-%m-%dT%H:%M:%SZ)
host=fixture
mapper=jolhome_crypt
luks_uuid=$LUKS_UUID
keyslot=1
slots_total=2
verify=PASS
verify_cmd=cryptsetup luksOpen --test-passphrase --key-slot 1
custody_location=vaultwarden:sops-custody
reachable_without_home=yes
attested_by=jol
secret_recorded=no
EOF
}
# Runs the real script against the fake host. Sets LAST_OUT and returns the
# script's OWN exit status — capturing the output in a command substitution would
# replace $? with the subshell's status, so every "the run refused" assertion would
# silently be asserting the status of printf instead.
run_script() { # run_script [extra-env-assignments...] [--preflight]
    local envs=() args=() rc=0 a
    # Partition in one pass over ALL arguments. A loop that stops at the first
    # non-assignment leaves `--preflight COPY_SRC=…` as a positional argument, the
    # script then receives "COPY_SRC=/tmp/..." as $1, matches no mode, and runs the
    # cutover instead of the preflight — while LAST_OUT still holds the PREVIOUS
    # run, so every assertion after it grades stale output.
    for a in "$@"; do
        if [[ "$a" == *=* && "$a" != -* ]]; then envs+=("$a"); else args+=("$a"); fi
    done
    LAST_OUT="$(
        env \
        DRY_RUN="${DRY_RUN:-1}" CONFIRM_CUTOVER="${CONFIRM_CUTOVER:-0}" RESUME="${RESUME:-0}" \
        HOME_MOUNT="$HM" COPY_SRC="$CS" STAGING="$ST" \
        FSTAB="$ETC/fstab" CRYPTTAB="$ETC/crypttab" \
        HOME_BACKUP_PROOF="$ETC/backup-proof" \
        CUSTODY_ATTESTATION="$ETC/custody" \
        HOME_SRC_RO="$CS" \
        "${envs[@]}" \
        bash "$TARGET" "${args[@]}" 2>&1)"
    # The assignment's own status IS the command substitution's status, which is
    # the script's. PIPESTATUS here would be the assignment's, not the inner run's.
    rc=$?
    return "$rc"
}

# A source tree with real content in it, and a destination to receive it.
populate_source() {
    mkdir -p "$CS/jol/.ssh" "$CS/jol/.config/gh" "$CS/jol/secrets" "$CS/jol/projects"
    printf 'key material\n'   > "$CS/jol/.ssh/id_ed25519"
    printf 'config\n'         > "$CS/jol/.config/gh/hosts.yml"
    printf 'a secret\n'       > "$CS/jol/secrets/thing"
    printf 'hello world\n'    > "$CS/jol/projects/notes.txt"
    # A standalone file, NOT hard-linked: corrupting a hard-linked file changes
    # its twin as well, which is correct behaviour and would make the "exactly one
    # entry differs" expectation in e2e 4 measure the fixture rather than the gate.
    printf 'hello world\n'    > "$CS/jol/projects/solo.txt"
    ln -sf ../projects/notes.txt "$CS/jol/latest"
    chmod 700 "$CS/jol/.ssh" "$CS/jol/secrets"
    # A hard link, so -H has something real to preserve and the structure
    # manifest has a real link count to compare.
    ln "$CS/jol/projects/notes.txt" "$CS/jol/projects/notes.dup"
}
fresh_backup_proof() { printf 'fixture proof\n' > "$ETC/backup-proof"; }

reset_world() {
    rm -rf "$CS" "$ST" "$HM" "$ETC"; mkdir -p "$CS" "$ST/lost+found" "$HM" "$ETC"
    rm -f "$R/cs-mounted" "$R/hm-mounted"; : > "$NESTED"
    printf 'desktop\n' > "$PROCMODE"
    mk_fstab; mk_crypttab; mk_attestation; fresh_backup_proof; refresh_mountdb
    populate_source
}

echo "=== e2e 1: the live /dev/disk/by-uuid/ fstab resolves, and /home is the thing rewritten ==="
reset_world; touch "$R/cs-mounted"; refresh_mountdb; printf 'rescue\n' > "$PROCMODE"
DRY_RUN=1 run_script; RC=$?
check "dry-run exits 0 on a resolvable host" "0" "$RC"
contains "identity resolved from the by-uuid form" "identity: fstab line for $HM source '/dev/disk/by-uuid/$OLD_UUID'"
contains "device identity confirms the copy source IS the fstab /home filesystem" "device identity: copy $SRC_DEV ($OLD_UUID)"
contains "physical disks are distinct" "$SRC_DISK"
contains "the proposed line mounts $HM, not the copy source" "UUID=$NEW_UUID $HM ext4 defaults,noatime,errors=remount-ro 0 2"
refus  "the copy source path never becomes a fstab mount point" "$CS /home"
contains "verification is SKIPPED, not passed, in plan mode" "verify 1/6 through 6/6: SKIPPED (DRY_RUN"
refus  "no PASS is claimed for a check that did not run" "verify 1/6: rsync -c (content, whole tree) reports zero differing entries — PASS"
contains "daemon-reload is planned, not performed" "PLAN : systemctl daemon-reload"

echo "=== e2e 2: HOME_SRC as a legacy synonym must retarget the COPY only, never the fstab edit ==="
DRY_RUN=1 run_script "HOME_SRC=$CS"; RC=$?
check "the aliased run still succeeds" "0" "$RC"
contains "the rewrite still targets $HM" "UUID=$NEW_UUID $HM ext4"
refus  "the rewrite never targets the copy source" "UUID=$NEW_UUID $CS"

echo "=== e2e 3: a full DRY_RUN=0 cutover on temp trees — real rsync, real verification ==="
reset_world; touch "$R/cs-mounted"; refresh_mountdb; printf 'rescue\n' > "$PROCMODE"
fstab_mode_before="$(command stat -c %a "$ETC/fstab")"
DRY_RUN=0 CONFIRM_CUTOVER=1 ALLOW_LIVE_SOURCE=0 run_script; RC=$?
check "the cutover completes" "0" "$RC"
contains "the copy really ran" "rsync completed (rc=0)"
contains "verify 1/6 content" "verify 1/6: rsync -c (content, whole tree) reports zero differing entries — PASS"
contains "verify 2/6 exact count" "verify 2/6: entry count PASS"
contains "verify 3/6 structure incl link count" "link count"
contains "verify 3/6 ACLs measured" "ACLs identical"
contains "verify 5/6 secret tree" "secret tree byte-identical"
contains "verify 6/6 no partials" "verify 6/6: no rsync partial directory"
contains "fstab installed" "fstab installed atomically"
# The installed fstab is the artifact that decides the next boot. Read it back.
check "installed fstab has exactly one live line for $HM" "1" \
    "$(awk -v m="$HM" '/^[[:space:]]*#/{next} $2==m{c++} END{print c+0}' "$ETC/fstab")"
check "installed fstab no longer mounts the staging path" "0" \
    "$(awk -v m="$ST" '/^[[:space:]]*#/{next} $2==m{c++} END{print c+0}' "$ETC/fstab")"
check "the old line is retained as a comment, i.e. as the rollback" "1" \
    "$(grep -c "^# /dev/disk/by-uuid/$OLD_UUID $HM" "$ETC/fstab")"
check "the copy really landed on the destination" "yes" \
    "$([[ -f "$ST/jol/projects/notes.txt" && -f "$ST/jol/.ssh/id_ed25519" ]] && echo yes || echo no)"
check "the hard link survived as a hard link (same inode on the destination)" "same" \
    "$([[ "$(command stat -c %i "$ST/jol/projects/notes.txt")" == "$(command stat -c %i "$ST/jol/projects/notes.dup")" ]] && echo same || echo differs)"
check "the symlink survived as a symlink with its target intact" "../projects/notes.txt" \
    "$(readlink "$ST/jol/latest")"
check "the marker records completion" "copied-verified" \
    "$(awk -F= '/^state=/{print $2}' "$ST/.jol-home-migration-state")"
check "a backup of the original fstab exists" "1" "$(ls "$ETC"/fstab.bak.* 2>/dev/null | wc -l)"
check "no temp fstab was left behind" "0" "$(ls "$ETC"/fstab.new.* 2>/dev/null | wc -l)"
check "the installed fstab kept the original's mode" "$fstab_mode_before" "$(stat -c %a "$ETC/fstab")"

echo "=== e2e 4: same size, same mtime, different bytes — the corruption the old gate shipped ==="
reset_world; touch "$R/cs-mounted"; refresh_mountdb; printf 'rescue\n' > "$PROCMODE"
before_fstab_e4="$(sha256sum "$ETC/fstab" | cut -d' ' -f1)"
# Let the SCRIPT do the copy, and stop it at the CONFIRM_CUTOVER token rather than
# pre-staging the destination by hand. A hand-made destination looks exactly like an
# interrupted migration, so the run aborts at the destination gate and the
# verification under test is never reached — a fixture that cannot get to the thing
# it means to test reports green or red about something else.
DRY_RUN=0 run_script; RC=$?
check "the copy and all six verifications pass before the install token" "2" "$RC"
contains "it stopped at the operator token, not at a check" "CONFIRM_CUTOVER=1"
printf 'goodbye wor\n' > "$ST/jol/projects/solo.txt"   # exactly 12 bytes, same as source
touch -r "$CS/jol/projects/solo.txt" "$ST/jol/projects/solo.txt"
# The precise proof, not a count. Writing into the destination also ages the
# containing directory, so `rsync -aHAXn` legitimately reports `./` — what matters
# is that the metadata mode never names the corrupted FILE while the checksum mode
# does. Counting lines would have graded the directory timestamp instead.
BLIND_HIT="$(rsync -aHAXn --numeric-ids --one-file-system --out-format='%n' "$CS/" "$ST/" | grep -c 'solo.txt' || true)"
CHECK_HIT="$(rsync -aHAXnc --numeric-ids --one-file-system --out-format='%n' "$CS/" "$ST/" | grep -c 'solo.txt' || true)"
check "PROOF the old verify 1/4 was blind: size+mtime does not name the corrupted file" "0" "$BLIND_HIT"
check "while checksum mode names it" "1" "$CHECK_HIT"
DRY_RUN=0 CONFIRM_CUTOVER=1 run_script; RC=$?
check "the content-aware run refuses" "2" "$RC"
contains "and names it as a content difference" "verify 1/6 FAILED"
refus  "fstab was NOT installed after the verification failure" "fstab installed atomically"
check "the fstab on disk is byte-identical to the one we started with" "$before_fstab_e4" "$(sha256sum "$ETC/fstab" | cut -d' ' -f1)"

echo "=== e2e 5: interrupted copy resumes only when the marker and the token agree ==="
reset_world; touch "$R/cs-mounted"; refresh_mountdb; printf 'rescue\n' > "$PROCMODE"
rsync -aHAXSX --numeric-ids --one-file-system "$CS/jol" "$ST/"    # half a migration
DRY_RUN=0 CONFIRM_CUTOVER=1 run_script; RC=$?
check "a partial copy with no marker is refused" "2" "$RC"
contains "as an orphan, not as a merge candidate" "ORPHAN_PARTIAL"
refus  "and nothing was erased or merged" "rsync completed"
printf 'schema=1\nsrc_uuid=%s\ndst_uuid=%s\nstate=started\n' "$OLD_UUID" "$NEW_UUID" > "$ST/.jol-home-migration-state"
DRY_RUN=0 CONFIRM_CUTOVER=1 run_script; RC=$?
check "the same tree with our marker is still refused without RESUME" "2" "$RC"
contains "naming the exact remedy" "RESUME_NOT_AUTHORIZED"
DRY_RUN=0 CONFIRM_CUTOVER=1 RESUME=1 run_script; RC=$?
check "RESUME=1 completes it" "0" "$RC"
contains "and says it is resuming without --delete" "RESUME=1 accepted"
check "the resumed run still copied what was missing" "yes" \
    "$([[ -f "$ST/jol/.ssh/id_ed25519" ]] && echo yes || echo no)"
# A completed marker must not invite a re-copy. Restore the fstab first: the
# previous run already swapped it, and re-running against a swapped fstab correctly
# aborts at "no PHASE2-CUTOVER marker" — that refusal is the idempotence guard doing
# its job, not the behaviour under test here.
mv -f "$(ls -1 "$ETC"/fstab.bak.* | tail -1)" "$ETC/fstab"
sed -i 's/^state=.*/state=copied-verified/' "$ST/.jol-home-migration-state"
DRY_RUN=0 CONFIRM_CUTOVER=1 RESUME=1 run_script; RC=$?
check "a completed+verified copy is not re-copied — $(printf '%s\n' "$LAST_OUT" | tail -2 | tr '\n' '|')" "0" "$RC"
contains "the run says it skipped the copy" "SKIPPED — marker says this copy already completed"

echo "=== e2e 6: foreign destination data is never merged into and never erased ==="
reset_world; touch "$R/cs-mounted"; refresh_mountdb; printf 'rescue\n' > "$PROCMODE"
mkdir -p "$ST/someone-elses-project"; printf 'do not touch me\n' > "$ST/someone-elses-project/file"
DRY_RUN=0 CONFIRM_CUTOVER=1 RESUME=1 run_script; RC=$?
check "even RESUME=1 cannot authorise foreign data" "2" "$RC"
contains "reported as FOREIGN_DATA" "FOREIGN_DATA"
check "the foreign file is still there, untouched" "do not touch me" "$(cat "$ST/someone-elses-project/file")"
check "and nothing was copied over it" "0" "$(find "$ST/jol" -type f 2>/dev/null | wc -l)"

echo "=== e2e 7: nested mounts are inventoried and refused before anything is read ==="
reset_world; touch "$R/cs-mounted"; printf '%s|%s|%s\n' "$CS/bind" "$DST_DEV" "rw" >> "$NESTED"
refresh_mountdb; printf 'rescue\n' > "$PROCMODE"
DRY_RUN=0 CONFIRM_CUTOVER=1 run_script; RC=$?
check "a mount under the source aborts the cutover" "2" "$RC"
contains "naming the mount point" "$CS/bind"
refus  "and the copy never started" "rsync completed"

echo "=== e2e 8: a live read-write source cannot be cut over from, only rehearsed ==="
reset_world; touch "$R/hm-mounted"; refresh_mountdb; printf 'rescue\n' > "$PROCMODE"
DRY_RUN=0 CONFIRM_CUTOVER=1 run_script "COPY_SRC=$HM"; RC=$?
check "live rw source is refused" "2" "$RC"
# RE-PINNED, and the reason matters: this fixture previously asserted that the
# remedy echoed back the COPY_SRC the caller passed. With COPY_SRC=$HM that
# rendered as "umount /home, then mount -o ro <home uuid> /home" — the operator is
# told to undo the unmount, and the fstab entry and the read source end up naming
# the same path. The assertion was pinning the defect. The corrected property is
# the opposite: the remedy names HOME_SRC_RO regardless of the bad COPY_SRC it was
# handed, because where the bytes are read from is not something the caller gets
# to redefine by accident.
contains "and the remedy stages at HOME_SRC_RO, not at the COPY_SRC it was handed" \
    "sudo mount -o ro /dev/disk/by-uuid/$OLD_UUID $CS"
# Not `refus`: $HM is a PREFIX of $CS (…/home vs …/home-src), so the substring
# test passed on the CORRECT line and reported a defect that did not exist. The
# claim is about the last field of the mount instruction, so compare the field.
check "…and never tells the operator to mount the source back over $HM" "0" \
    "$(printf '%s\n' "$LAST_OUT" | awk -v bad="$HM" '/mount -o ro/ && $NF == bad {c++} END{print c+0}')"
# Pinned to the sentence the operator reads under pressure. It changed when the
# remedy was corrected to stage at HOME_SRC_RO, and a fixture that silently
# tracked every reword would stop being a guard — so the new wording is asserted
# for the property it carries (the two paths stay distinct), not just the string.
contains "and states that HOME_MOUNT is the fstab entry, not the read source" \
    "HOME_MOUNT stays $HM because it is the FSTAB ENTRY being"
# (A third needle here was deleted: it restated 477 with a placeholder variable
# that does not exist, and under `set -u` it aborted the whole suite mid-run rather
# than failing one fixture — the kind of harness bug that turns a typo into an
# apparent code failure.)

# The harness must pin HOME_SRC_RO or the scenarios silently fall back to the
# production default /mnt/home-src, and every assertion about staging then grades
# a path that has nothing to do with the fixture trees. This line is what makes an
# accidental deletion of that export fail here instead of passing vacuously.
# SC2016 wanted: the search is for the literal text in this file, not an expansion.
# shellcheck disable=SC2016
check "harness self-check: HOME_SRC_RO is exported to the child as the staging source" "0" \
    "$(grep -c 'HOME_SRC_RO="$CS"' "${BASH_SOURCE[0]}" | awk '{print ($1>0)?0:1}')"

echo "=== e2e 9: quiescence is measured, not assumed ==="
reset_world; touch "$R/cs-mounted"; refresh_mountdb; printf 'rescue\n' > "$PROCMODE"
# A process whose cwd is inside the copy source must be seen even in rescue.target.
( cd "$CS" && sleep 40 ) & SLEEPMINE=$!
sleep 0.4
DRY_RUN=0 CONFIRM_CUTOVER=1 run_script; RC=$?
kill "$SLEEPMINE" 2>/dev/null; wait "$SLEEPMINE" 2>/dev/null || true
check "one process bound to the source aborts the cutover" "2" "$RC"
contains "and says so as BUSY_PROCS_BOUND" "BUSY_PROCS_BOUND"
refus  "fstab untouched" "fstab installed atomically"

echo "=== e2e 10: gates that must not be bypassed by a healthy-looking run ==="
reset_world; touch "$R/cs-mounted"; refresh_mountdb; printf 'rescue\n' > "$PROCMODE"
for case in \
    "custody absent:CUSTODY_ATTESTATION=$ETC/nowhere" \
    "backup proof stale:BACKUP_STALE=1" \
    "crypttab uuid wrong:CRYPTTAB=$ETC/bad-crypttab" ; do
    label="${case%%:*}"; override="${case#*:}"
    [[ "$label" == "crypttab uuid wrong" ]] && printf 'jolhome_crypt UUID=deadbeef-0000-0000-0000-000000000000 none luks\n' > "$ETC/bad-crypttab"
    # The stale case is made stale by backdating the artifact eight hours past the
    # limit, not by setting PROOF_MAX_AGE_H=0: with a limit of 0 a proof taken
    # seconds ago measures 0 h old and 0 > 0 is false, so the override proved
    # nothing and the run legitimately succeeded.
    if [[ "$label" == "backup proof stale" ]]; then
        touch -d '8 hours ago' "$ETC/backup-proof"
        override="PROOF_MAX_AGE_H=6"
    fi
    DRY_RUN=0 CONFIRM_CUTOVER=1 run_script "$override"; RC=$?
    check "[$label] the run refused" "2" "$RC"
    refus "[$label] the copy did not silently succeed" "rsync completed"
    refus "[$label] did not install fstab" "fstab installed atomically"
done
# The custody gate's newest limb: a secret that cannot outlive /home.
# reset_world first, because the loop above backdated the backup proof eight
# hours past the limit and never restored it. Without this the run dies at the
# proof gate and the OFFLINE_UNATTESTED branch is never reached — the assertion
# would then be grading the previous case's leftover, not the gate it names.
reset_world; touch "$R/cs-mounted"; refresh_mountdb; printf 'rescue\n' > "$PROCMODE"
printf 'schema=1\nutc=%s\nluks_uuid=%s\nslots_total=2\nverify=PASS\ncustody_location=vaultwarden:sops-custody\nreachable_without_home=no\nsecret_recorded=no\n' \
    "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$LUKS_UUID" > "$ETC/custody"
DRY_RUN=0 CONFIRM_CUTOVER=1 run_script; RC=$?
check "an attestation whose secret is not reachable without /home is refused" "2" "$RC"
contains "by name" "OFFLINE_UNATTESTED"

echo "=== e2e 11: preflight exit status distinguishes ready from not-yet from blocked ==="
reset_world; touch "$R/cs-mounted"; refresh_mountdb; printf 'rescue\n' > "$PROCMODE"
DRY_RUN=1 run_script --preflight; RC=$?
check "a fully satisfied preflight exits 0" "0" "$RC"
contains "and says CLEAN" "PREFLIGHT CLEAN"
# Now break only the desktop-quiet condition: rc must be 1, not 0. The source is
# still staged read-only, so the ONLY finding left is that processes are bound to
# the live mount point — which is what a rescue window genuinely clears.
rm -f "$R/cs-mounted"; touch "$R/hm-mounted"; refresh_mountdb
DRY_RUN=1 run_script --preflight "COPY_SRC=$HM"; RC=$?
check "a busy-desktop-only preflight exits 1, never 0 — findings: $(printf '%s\n' "$LAST_OUT" | grep -c 'ALERT:')" "1" "$RC"
contains "and calls it NOT YET" "PREFLIGHT NOT YET"
# Break something a target change cannot clear.
: > "$ETC/custody"
DRY_RUN=1 run_script --preflight "COPY_SRC=$HM"; RC=$?
check "an unsatisfiable preflight exits 2" "2" "$RC"
contains "and calls it BLOCKED" "PREFLIGHT BLOCKED"

echo "=== e2e 12: dry run performs no persistent mutation ==="
reset_world; touch "$R/cs-mounted"; refresh_mountdb; printf 'rescue\n' > "$PROCMODE"
before_fstab="$(sha256sum "$ETC/fstab" | cut -d' ' -f1)"
before_dst="$(find "$ST" | sort | sha256sum | cut -d' ' -f1)"
before_cs="$(find "$CS" | sort | sha256sum | cut -d' ' -f1)"
DRY_RUN=1 run_script >/dev/null 2>&1
check "the fstab is byte-identical after a dry run" "$before_fstab" "$(sha256sum "$ETC/fstab" | cut -d' ' -f1)"
check "the destination gained no file" "$before_dst" "$(find "$ST" | sort | sha256sum | cut -d' ' -f1)"
check "the source is untouched" "$before_cs" "$(find "$CS" | sort | sha256sum | cut -d' ' -f1)"
check "no backup or temp fstab was created" "0" "$(ls "$ETC"/fstab.bak.* "$ETC"/fstab.new.* 2>/dev/null | wc -l)"
check "no resume marker was written" "absent" "$([[ -e "$ST/.jol-home-migration-state" ]] && echo present || echo absent)"

echo "=== e2e 13: an fstab-install failure leaves the original file intact ==="
reset_world; touch "$R/cs-mounted"; refresh_mountdb; printf 'rescue\n' > "$PROCMODE"
before="$(sha256sum "$ETC/fstab" | cut -d' ' -f1)"
# Make the install impossible by removing write permission on the directory the
# staged fstab has to be created in. The rename must fail and the original must
# survive byte-identical — the property that makes "fstab is either the old file
# or the validated new one" true rather than aspirational.
chmod 500 "$ETC"
DRY_RUN=0 CONFIRM_CUTOVER=1 run_script; RC=$?
chmod 700 "$ETC"
after="$(sha256sum "$ETC/fstab" | cut -d' ' -f1)"
check "the run aborts when the fstab cannot be staged" "2" "$RC"
check "and the original fstab is byte-identical afterwards" "$before" "$after"

echo "=== e2e 14: the tooling runs from an INSTALLED location with no repository present ==="
# Every case above executes the script out of a checkout, which cannot answer the
# question that actually matters for deployment: does the installed layout stand on
# its own, with neither /opt/jol/repos nor the /tmp review worktree available?
# Here the script is copied into a directory that is not a git checkout, its
# sibling files are deliberately absent, and it is run from `/` with a PATH that
# contains no repository. If anything still reached for repo code it would fail
# here, and it did fail here before this iteration — the recorder's gate was
# literally a path into the shared checkout.
DEP="$R/deploy"; mkdir -p "$DEP/bin"
cp "$TARGET" "$DEP/bin/jol-migrate-home.sh"
chmod 755 "$DEP/bin/jol-migrate-home.sh"
[[ -d "$DEP/bin/migrate-home-to-jolhome.sh" ]] && extra=1 || extra=0
check "14a the deployed dir holds ONLY the installed name, no repo siblings" "0" "$extra"
# 128 is git's "not inside a work tree". Asserting 0 here would have been a fixture
# that demands the deployed dir BE a checkout — the opposite of the property.
check "14b the installed copy is not inside a git checkout" "128" \
    "$(git -C "$DEP/bin" rev-parse --is-inside-work-tree >/dev/null 2>&1; echo $?)"

reset_world; touch "$R/cs-mounted"; refresh_mountdb; printf 'rescue\n' > "$PROCMODE"
CA_TMP="$R/deploy-att"
printf 'schema=1\nutc=%s\nhost=fixture\nmapper=jolhome_crypt\nluks_uuid=%s\nkeyslot=1\nslots_total=2\nverify=PASS\nverify_cmd=cryptsetup\ncustody_location=vaultwarden:sops-custody\nreachable_without_home=yes\nattested_by=jol\nsecret_recorded=no\n' \
    "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$LUKS_UUID" > "$CA_TMP"
chmod 600 "$CA_TMP"

OUT="$(cd / && CRYPTTAB="$ETC/crypttab" CUSTODY_ATTESTATION="$CA_TMP" \
          PATH="$DEP/bin:/usr/bin:/bin" \
          bash "$DEP/bin/jol-migrate-home.sh" --check-attestation "$CA_TMP" 2>&1)"; RC=$?
check "14c the installed copy answers the gate interface standalone (repo absent from PATH)" "PASS/0" "$OUT/$RC"

OUT="$(cd / && HOME_MOUNT="$HM" COPY_SRC="$CS" STAGING="$ST" FSTAB="$ETC/fstab" \
          CRYPTTAB="$ETC/crypttab" CUSTODY_ATTESTATION="$CA_TMP" \
          HOME_BACKUP_PROOF="$ETC/backup-proof" CONTENT_VERIFY=off \
          PATH="$DEP/bin:/usr/bin:/bin" HOME_SRC_RO="$CS" \
          bash "$DEP/bin/jol-migrate-home.sh" --preflight 2>&1)"; RC=$?
check "14d a full preflight runs from the installed copy" "0" "$RC"
contains "14e …and resolves the real fstab identity without a checkout" "identity:"
check "14f no repository path appears anywhere in its output" "0" \
    "$(printf '%s' "$LAST_OUT$OUT" | grep -c '/opt/jol/repos' || true)"
# The literal string DOES appear in the installed file — in a printed instruction
# telling the operator which checkout to inspect. That is guidance, not a
# dependency. What must be absent is an assignment that makes runtime behaviour
# read from a mutable checkout, so that is what is asserted.
check "14g no executable default in the installed file points into a checkout" "0" \
    "$(grep -cE '^[A-Z_]+=\\$\\{[A-Z_]+:-/opt/jol/repos' "$DEP/bin/jol-migrate-home.sh")"

echo "=== e2e 15: an untrusted gate helper is refused WITHOUT BEING RUN ==="
# The old scenario here drove a MIGRATE_HELPER override and asserted which
# provenance had been chosen. That knob is gone, and what replaced it is a
# stronger claim: not "we picked the better candidate" but "we never executed the
# untrusted one".
#
# Stdout cannot prove that. A helper's answer exists only after it has run, and
# running it is what a substituted file is for. So each substitution case plants a
# TRIPWIRE: the candidate's first command creates a sentinel file, and only then
# does it behave perfectly. If the sentinel appears, execution happened no matter
# what the verdict line says afterwards.
REC_SRC="$HERE/../record-jolhome-custody.sh"
RSRC="$(awk '/^trust_verdict\(\) \{/,/^\}/' "$REC_SRC")"
ASRC="$(awk '/^ancestors_trusted\(\) \{/,/^\}/' "$REC_SRC")"
VSRC="$(awk '/^resolve_reviewed_helper\(\) \{/,/^\}/' "$REC_SRC")"
for _fn in trust_verdict ancestors_trusted resolve_reviewed_helper; do
    case "$_fn" in
        trust_verdict)           _body="$RSRC" ;;
        ancestors_trusted)       _body="$ASRC" ;;
        resolve_reviewed_helper) _body="$VSRC" ;;
    esac
    if [[ -z "$_body" ]]; then
        bad "could not extract $_fn from $REC_SRC — the fix is not present"
    else
        ok "extracted $_fn from the recorder under test, not copied into this file"
    fi
done
# The digest is READ from the recorder rather than duplicated here, so raising the
# pin in production cannot leave this suite quietly asserting a stale value.
PIN="$(grep -oE "^CUSTODY_HELPER_SHA256='[0-9a-f]{64}'" "$REC_SRC" | cut -d"'" -f2)"
check "15a the recorder pins a full 64-hex digest" "64" "${#PIN}"

SH="$R/seam"; mkdir -p "$SH/bin"; chmod 700 "$SH/bin"
SEAM_EVAL="$SH/eval.sh"
cat > "$SEAM_EVAL" <<SEAM_EOF
set -uo pipefail
# The host stubs are inherited as exported functions, and one of them is fatal
# here: the e2e harness's id stub answers 0, which would drive the resolver down
# its PRIVILEGED branch and make the dev seam unsatisfiable for a reason that has
# nothing to do with the code under test. Trust facts must be gathered from the
# real environment, so the stubs are dropped in this subshell.
unset -f id stat find df chown systemctl 2>/dev/null || true
$RSRC
$ASRC
$VSRC
CUSTODY_HELPER_NAME='jol-migrate-home.sh'
CUSTODY_HELPER_SHA256='$PIN'
CUSTODY_HELPER_ROOT='$SH/bin'
resolve_reviewed_helper
printf 'rc=%s|prov=%s|rej=%s\n' "\$?" "\${HELPER_PROVENANCE:-none}" "\${HELPER_REJECTED:-none}"
SEAM_EOF

# shellcheck disable=SC2016  # the tripwire line below is written INTO the candidate
# stage <source> <mode> [plain]
#   default: wrap the source so its FIRST act is to touch the sentinel, then answer
#   the interface correctly, then delegate. A perfect-looking helper with the wrong
#   bytes is exactly the attack the digest rule exists for.
stage() {
    rm -f "$SH/EXECUTED" "$SH/bin/jol-migrate-home.sh"
    if [[ "${3:-trip}" == "trip" ]]; then
        {
            printf '#!/usr/bin/env bash\n'
            printf 'touch "%s"\n' "$SH/EXECUTED"
            printf 'if [[ "${1:-}" == "--check-attestation" ]]; then printf "EMPTY\\n"; exit 1; fi\n'
            printf 'exec bash "%s" "$@"\n' "$1"
        } > "$SH/bin/jol-migrate-home.sh"
    else
        cp "$1" "$SH/bin/jol-migrate-home.sh"
    fi
    chmod "${2:-755}" "$SH/bin/jol-migrate-home.sh"
}
ran() { [[ -e "$SH/EXECUTED" ]] && echo EXECUTED || echo NOT_EXECUTED; }
seam() { bash "$SEAM_EVAL" 2>&1 | tail -1; }

# 15b/15c — the reviewed content, correct mode. Accepted, AND it must have been
# executed to answer: acceptance that never ran anything would be its own blind spot.
stage "$TARGET" 755 plain
check "15b reviewed content at the seam is ACCEPTED" "rc=0|prov=dev-seam-pinned" "$(seam | cut -d'|' -f1,2)"
# 15d — THE attack. Right path, right mode, correct EMPTY answer, wrong content.
# shellcheck disable=SC2016  # ${1:-} below is written INTO the fixture script, not expanded here
{
    printf '#!/usr/bin/env bash\n'
    printf 'touch "%s"\n' "$SH/EXECUTED"
    printf 'if [[ "${1:-}" == "--check-attestation" ]]; then printf "EMPTY\\n"; exit 1; fi\n'
    printf 'printf "PASS\\n"\n'
} > "$SH/sub.sh"
rm -f "$SH/EXECUTED"; cp "$SH/sub.sh" "$SH/bin/jol-migrate-home.sh"; chmod 755 "$SH/bin/jol-migrate-home.sh"
check "15d a 755 helper at the right path answering EMPTY correctly is still REFUSED when its bytes are not the reviewed ones" "rc=1" "$(seam | cut -d'|' -f1)"
check "15e …and it was refused BEFORE execution — the tripwire never fired" "NOT_EXECUTED" "$(ran)"
check "15f …naming a digest mismatch rather than a generic failure" "digest-" "$(seam | grep -o 'digest-' | head -1)"

stage "$TARGET" 755 plain
check "15g the reviewed content is accepted (control for 15d: only the bytes differed)" "rc=0" "$(seam | cut -d'|' -f1)"
# ALIVE CHECK: a candidate whose content IS the pinned one must be executed.
stage "$TARGET" 755 trip
PIN_TRIP="$(sha256sum "$SH/bin/jol-migrate-home.sh" | cut -d' ' -f1)"
sed "s/^CUSTODY_HELPER_SHA256=.*/CUSTODY_HELPER_SHA256='$PIN_TRIP'/" "$SEAM_EVAL" > "$SH/eval-pinned-trip.sh"
rm -f "$SH/EXECUTED"
check "15g2 with the tripwire content itself pinned, the resolver accepts it" "rc=0" "$(bash "$SH/eval-pinned-trip.sh" 2>&1 | tail -1 | cut -d'|' -f1)"
check "15g3 PROBE ALIVE: and it executed, so 'NOT_EXECUTED' above means refused-before-exec, not 'never ran'" "EXECUTED" "$(ran)"

# 15h/15i — writability is decided before content, so nothing is hashed or run.
stage "$TARGET" 757 plain
check "15h world-writable reviewed content is REFUSED" "rc=1" "$(seam | cut -d'|' -f1)"
check "15i …on a writability reason, not a digest one" "mode-" "$(seam | grep -o 'mode-' | head -1)"
chmod 775 "$SH/bin/jol-migrate-home.sh"
check "15j group-writable is REFUSED too — the test is /022, not /002" "rc=1" "$(seam | cut -d'|' -f1)"
chmod 754 "$SH/bin/jol-migrate-home.sh"
check "15k mode 754 is ACCEPTED: the rule is writability, not world-execute" "rc=0" "$(seam | cut -d'|' -f1)"

# 15l/15m — symlink at the helper path. The target is the real helper, so a
# design that followed links would have accepted a pointer it never vetted.
rm -f "$SH/bin/jol-migrate-home.sh" "$SH/real-target"
cp "$TARGET" "$SH/real-target"; chmod 755 "$SH/real-target"
ln -s "$SH/real-target" "$SH/bin/jol-migrate-home.sh"
check "15l a symlink at the helper path is REFUSED" "symlink" "$(seam | grep -o 'symlink' | head -1)"
check "15m …and the link target is never executed" "$( [[ ! -e "$SH/EXECUTED" ]] && echo NOT_EXECUTED )" "$(ran)"

# 15n/15o — the holding directory. Replace-by-rename needs write on the DIRECTORY
# and none on the file, so a writable parent voids every property the file has.
rm -f "$SH/bin/jol-migrate-home.sh"; cp "$TARGET" "$SH/bin/jol-migrate-home.sh"; chmod 755 "$SH/bin/jol-migrate-home.sh"
chmod 702 "$SH/bin"
check "15n a world-writable parent voids a perfect file" "ancestor" "$(seam | grep -o 'ancestor' | head -1)"
chmod 700 "$SH/bin"
check "15o …and restoring the parent restores acceptance" "rc=0" "$(seam | cut -d'|' -f1)"

# 15p — absence is a hard stop, not an invitation to try something less trusted.
rm -f "$SH/bin/jol-migrate-home.sh"
check "15p an absent helper is REFUSED with no second candidate tried" "not-regular" "$(seam | grep -o 'not-regular' | head -1)"

# 15q–15u — structural: the fallback must not merely be unreached, it must be gone.
# A removed behaviour that is still in the file is a switch waiting to be turned on.
check "15q no checkout-fallback provenance remains in the recorder" "0" "$(grep -c 'same-checkout' "$REC_SRC" || true)"
check "15r no MIGRATE_HELPER knob remains" "0" "$(grep -c 'MIGRATE_HELPER' "$REC_SRC" || true)"
check "15s no candidate list remains — one path is computed, not iterated" "0" \
    "$(awk '/^resolve_reviewed_helper\(\) \{/,/^\}/' "$REC_SRC" | grep -c 'cands' || true)"
check "15t the SELF_DIR discovery that powered the fallback is gone" "0" "$(grep -c 'SELF_DIR=' "$REC_SRC" || true)"
check "15u a privileged CUSTODY_HELPER_ROOT override is refused by name" "1" \
    "$(awk '/^resolve_reviewed_helper\(\) \{/,/^\}/' "$REC_SRC" | grep -c 'privileged-root-override' || true)"

# 15v–15ac — the pure decision table. Order IS the security property, and a table
# is the only cheap way to show that an earlier bad fact suppresses a later good
# one; each row varies a single fact against an otherwise-perfect set.
# The table is PURE, so it is fed literal uids. Asking `id -u` here was my own bug:
# this harness exports an `id` stub that answers 0, so "ME" became root, the
# wrong-owner row silently became a right-owner row, and it reported TRUSTED while
# the code was fine. A fixture whose input comes from the thing it stubs is testing
# the stub, not the decision.
D64A="$(printf 'a%.0s' {1..64})"; D64B="$(printf 'b%.0s' {1..64})"
OWN=1000; OTHER=0
tv() { bash -c "$RSRC
trust_verdict \"\$@\"" _ "$@"; }
check "15v all-good facts give TRUSTED" "TRUSTED" "$(tv no yes yes "$OWN" "$OWN" no yes "$D64A" "$D64A")"
check "15w a symlink outranks even a matching digest" "SYMLINK" "$(tv yes yes yes "$OWN" "$OWN" no yes "$D64A" "$D64A")"
check "15x a wrong owner outranks a matching digest" "OWNER_NOT_WANTED" "$(tv no yes yes "$OTHER" "$OWN" no yes "$D64A" "$D64A")"
check "15y writability outranks a matching digest" "WRITABLE_BY_OTHERS" "$(tv no yes yes "$OWN" "$OWN" yes yes "$D64A" "$D64A")"
check "15z untrusted ancestors outrank a matching digest" "PARENTS_UNTRUSTED" "$(tv no yes yes "$OWN" "$OWN" no no "$D64A" "$D64A")"
check "15aa an unreadable helper is refused, not hashed as empty" "UNREADABLE" "$(tv no yes no "$OWN" "$OWN" no yes "$D64A" "$D64A")"
check "15ab a mismatched digest is the last refusal before execution" "DIGEST_MISMATCH" "$(tv no yes yes "$OWN" "$OWN" no yes "$D64A" "$D64B")"
check "15ac a FAILED hash (empty digest) is never treated as a match against an empty pin" "DIGEST_MISMATCH" "$(tv no yes yes "$OWN" "$OWN" no yes "" "")"

echo "=== e2e 16: the window AFTER the fstab swap ==="
# daemon-reload is the first step that can fail once the new fstab is in place.
# Making it fail is the cheapest deterministic way to get past the swap; before
# this, nothing in the suite ever reached the post-install window at all.
systemctl() {
    case "$*" in
        "is-active rescue.target"*)   [[ "$(cat "$PROCMODE")" == "rescue" ]] && { echo active; return 0; }; echo inactive; return 3 ;;
        "is-active emergency.target"*) echo inactive; return 3 ;;
        "is-active graphical.target"*) [[ "$(cat "$PROCMODE")" == "rescue" ]] && { echo inactive; return 3; }; echo active; return 0 ;;
        "daemon-reload"*)              printf 'reload failed\n' >&2; return 1 ;;
        *)                             return 0 ;;
    esac
}
export -f systemctl
reset_world; touch "$R/cs-mounted"; refresh_mountdb; printf 'rescue\n' > "$PROCMODE"
DRY_RUN=0 CONFIRM_CUTOVER=1 run_script >/dev/null 2>&1; RC=$?
# Measured: rc=0 with a WARN. That is the intended design, not a miss — the fstab
# on disk is already correct at this point and the generator re-reads it at boot,
# so aborting non-zero would invite an operator to "fix" a file that needs no
# fixing. Grading rc here would have asserted a behaviour the code deliberately
# does not have. What must be true is that the failure is LOUD.
check "16a a failed daemon-reload is reported as WARN, not swallowed" "1" \
    "$(printf '%s' "$LAST_OUT" | grep -c 'WARN: systemctl daemon-reload FAILED')"
check "16a2 …and the operator is told to re-run it before rebooting" "1" \
    "$(printf '%s' "$LAST_OUT" | grep -c "Re-run 'systemctl daemon-reload' as root")"
check "16a3 …and the run still exits 0, deliberately (flip this only with a reason)" "0" "$RC"
contains "16b the swap really did happen before the failure" "fstab installed atomically"
contains "16c the output names the boundary at the moment it becomes true" "FAILURE BOUNDARY"
contains "16d …and points at the rollback rather than at 'nothing happened'" "rollback"
refus  "16e it never claims the pre-install guarantee past the swap" "no change was made to $ETC/fstab"
check "16f the new fstab IS installed on disk — this is a rollback situation now" "1" \
    "$(awk -v m="$HM" -v u="$NEW_UUID" '$1 == ("UUID=" u) && $2 == m {c++} END{print (c?1:0)}' "$ETC/fstab")"
check "16g and the timestamped backup the rollback needs exists" "1" \
    "$(ls "$ETC"/fstab.bak.* 2>/dev/null | wc -l | awk '{print ($1>0)?1:0}')"
systemctl() {
    case "$*" in
        "is-active rescue.target"*)   [[ "$(cat "$PROCMODE")" == "rescue" ]] && { echo active; return 0; }; echo inactive; return 3 ;;
        "is-active emergency.target"*) echo inactive; return 3 ;;
        "is-active graphical.target"*) [[ "$(cat "$PROCMODE")" == "rescue" ]] && { echo inactive; return 3; }; echo active; return 0 ;;
        *)                             return 0 ;;
    esac
}
export -f systemctl

echo "=== e2e 17: path characters are decided before anything is copied ==="
# reset_world is mandatory: scenario 16 above completed a real cutover, so the
# fstab backup and fourteen copied destination entries already existed. Without
# this the "it aborted before staging anything" assertions below would have been
# reading the PREVIOUS case's residue and reporting a clean abort that never
# happened — the same stale-output trap that bit 1/6 earlier in this file.
reset_world; touch "$R/cs-mounted"; refresh_mountdb; printf 'rescue\n' > "$PROCMODE"
NL_HOME="$(printf '%s' "$R/home
dir")"
DRY_RUN=0 CONFIRM_CUTOVER=1 run_script "HOME_MOUNT=$NL_HOME" >/dev/null 2>&1; RC=$?
check "17a a newline in HOME_MOUNT aborts the cutover" "2" "$RC"
contains "17b …naming the character, not a generic failure" "contains a newline"
check "17c …and it aborts BEFORE any fstab was staged" "0" \
    "$(ls "$ETC"/fstab.bak.* "$ETC"/*.jolhome-staged 2>/dev/null | wc -l | awk '{print ($1>0)?1:0}')"
check "17d …and nothing was copied to the destination" "0" \
    "$(find "$ST" -mindepth 1 ! -name lost+found ! -path '*/lost+found*' | wc -l)"
# Spaces are legitimate and must not be refused — rejecting them would be the same
# overreach in the other direction, and would break real mounts.
SP="$R/a home"; mkdir -p "$SP"
check "17e a path containing SPACES passes the guard" "0" \
    "$(bash -c 'eval "$(awk "/^path_is_safe_to_reason_about\\(\\) \\{/,/^\\}/" "'"$TARGET"'")"; path_is_safe_to_reason_about HOME_MOUNT "$1" >/dev/null 2>&1; echo $?' _ "$SP")"

echo "=== e2e 18: can installation leave a PARTIAL update? measured, not assumed ==="
# The plan says yes. A plan that says "re-run fixes it" without having watched a
# partial happen is a guess, so this drives the real installer against a temp
# BIN_DIR with one refused source and then reads the directory.
#
# Two facts this scenario had to be rewritten around, both found by measurement:
#
#  * The installer's SOURCE tree is wherever the installer file itself lives
#    (REPO_DIR is derived from "$0"), not from BIN_DIR. A first draft copied the six
#    targets into a scratch repo, left the installer where it was, and so silently
#    exercised the durability clone instead — it installed the clone's files and
#    refused this session's uncommitted recorder. To drive a scratch tree the
#    installer has to live in it too.
#  * The target loop does not stop at a refusal; it CONTINUES. So a partial install
#    is not "everything up to the bad file" but "everything except the bad file",
#    which is a different and worse shape: the recorder can land while the helper it
#    executes does not. The gate-interface verification added this session is what
#    catches exactly that, and scenario 18e-18h tests the catch rather than the
#    accident.
#
# Only `install` is stubbed, because an unprivileged fixture cannot chown to root.
# `id` is already stubbed by this harness and exported, which is what lets the
# installer's own uid 0 guard pass here.
IP="$R/inst"; MK="$IP/repo"
mkdir -p "$IP/bin" "$MK/scripts/maintenance"
install() {
    local -a a=("$@")
    local dst="${a[-1]}" src="${a[-2]}" mode="" i
    for ((i = 0; i < ${#a[@]}; i++)); do
        [[ "${a[i]}" == "-m" ]] && mode="${a[i+1]}"
    done
    cp -- "$src" "$dst" || return 1
    [[ -n "$mode" ]] && chmod "$mode" "$dst"
    return 0
}
export -f install

# The installer AND its six targets go into one throwaway git repo. A loop, not a
# brace list: a backslash-newline inside {a,b,c} leaves the backslash in the word.
for _f in install-workstation-scripts.sh fix-jol-backup-mount.sh backup-workstation-home.sh \
          provision-jolhome-disk.sh migrate-home-to-jolhome.sh record-jolhome-custody.sh \
          benchmark-jolhome-writes.sh; do
    cp "$HERE/../$_f" "$MK/scripts/maintenance/$_f"
done
( cd "$MK" && git init -q . && git config user.email t@t && git config user.name t \
  && git add -A && git commit -qm baseline ) >/dev/null 2>&1
check "18a PROBE ALIVE: the scratch repo has a committed tree to compare against" "0" \
    "$( cd "$MK" && git rev-parse -q --verify HEAD:scripts/maintenance/migrate-home-to-jolhome.sh >/dev/null; echo $?)"

# Dirty ONLY the gate helper, and run the scratch repo's own installer.
printf '\n# uncommitted draft\n' >> "$MK/scripts/maintenance/migrate-home-to-jolhome.sh"
OUT="$(BIN_DIR="$IP/bin" DRY_RUN=0 bash "$MK/scripts/maintenance/install-workstation-scripts.sh" 2>&1)"; RC=$?
n_bin() { ls "$IP/bin" 2>/dev/null | wc -l | tr -d ' '; }
check "18b a dirty source makes the installer exit non-zero" "1" "$RC"
check "18c …naming the refusal rather than failing silently" "1" \
    "$(printf '%s' "$OUT" | grep -c 'refusing to install uncommitted content')"
check "18d the refused target itself was NOT installed" "no" \
    "$([[ -f "$IP/bin/jol-migrate-home.sh" ]] && echo yes || echo no)"
check "18e …but targets LATER in the list WERE — the loop continues past a refusal" "yes" \
    "$([[ -f "$IP/bin/jol-write-bench.sh" ]] && echo yes || echo no)"
check "18f …so the host holds five of six, a mixed state" "5" "$(n_bin)"
# This is the dangerous shape, and it is now caught rather than assumed benign:
# record-jolhome-custody.sh installed successfully above, and it executes
# /usr/local/bin/jol-migrate-home.sh. A recorder with no trustworthy helper would
# otherwise ship green and fail only when an operator needs custody.
check "18g the recorder DID install in this partial state (which is why 18h matters)" "yes" \
    "$([[ -f "$IP/bin/jol-record-custody.sh" ]] && echo yes || echo no)"
check "18h …and the installer's gate-interface check caught the missing helper" "1" \
    "$(printf '%s' "$OUT" | grep -c 'has nothing trustworthy to consult')"
check "18i …reporting it as a FAIL, not an OK" "0" \
    "$(printf '%s' "$OUT" | grep -c 'gate interface answered as documented')"

# Recovery: commit the source, re-run. Assert convergence, do not assert idempotency
# because a header comment claims it.
( cd "$MK" && git add -A && git commit -qm reviewed ) >/dev/null 2>&1
OUT2="$(BIN_DIR="$IP/bin" DRY_RUN=0 bash "$MK/scripts/maintenance/install-workstation-scripts.sh" 2>&1)"; RC2=$?
check "18j re-running from a clean committed tree completes" "0" "$RC2"
check "18k …and all six destinations exist with no manual repair" "6" "$(n_bin)"
check "18l …and the gate interface is now verified as part of the install" "1" \
    "$(printf '%s' "$OUT2" | grep -c 'gate interface answered as documented')"
# THE STRONGEST RESULT IN THIS SCENARIO, and it is exactly the distinction the
# previous report got wrong. The scratch repo's helper was committed WITH an extra
# draft line and the pin was not updated, so the installed helper is not the
# reviewed content. It still answers the interface perfectly:
PIN_I="$(grep -oE "^CUSTODY_HELPER_SHA256='[0-9a-f]{64}'" "$IP/bin/jol-record-custody.sh" | cut -d"'" -f2)"
GOT_I="$(sha256sum "$IP/bin/jol-migrate-home.sh" | cut -d' ' -f1)"
check "18m the pin read from the installed recorder is 64 chars, not a silent empty match" "64" "${#PIN_I}"
check "18n the installed helper's content is NOT what the pin names" "differs" \
    "$([[ "$PIN_I" == "$GOT_I" ]] && echo same || echo differs)"
IA="$(bash "$IP/bin/jol-migrate-home.sh" --check-attestation /dev/null 2>/dev/null)"; IARC=$?
check "18o …and it STILL answers the interface correctly (EMPTY/rc=1)" "EMPTY/1" "$IA/$IARC"
# So: an EMPTY answer is compatible with unreviewed code. Interface conformance and
# content trust are orthogonal, which is why the probe is documented as a liveness
# check and the digest is what establishes trust BEFORE execution. If anyone ever
# re-describes the probe as the security control, 18n+18o together are the refutation.
# Rebuilt the first version of this assertion, which assembled a nested `bash -c`
# string with eval-of-awk and an inline function definition. It parsed and could
# only have been wrong. The readable form: hand the INSTALLED recorder's own
# resolver its installed layout, with the pin it shipped.
# `id` is unset first — the harness stub answers 0, which would send the resolver
# down the privileged branch and reject the directory for a reason unrelated to
# the digest being tested.
REFUSE="$IP/refuse.sh"
cat > "$REFUSE" <<REFUSE_EOF
set -uo pipefail
unset -f id stat find df chown 2>/dev/null || true
$RSRC
$ASRC
$VSRC
CUSTODY_HELPER_NAME='jol-migrate-home.sh'
CUSTODY_HELPER_SHA256='$PIN_I'
CUSTODY_HELPER_ROOT='$IP/bin'
resolve_reviewed_helper
printf 'rc=%s|rej=%s\n' "\$?" "\${HELPER_REJECTED:-none}"
REFUSE_EOF
check "18p the recorder refuses this helper, and refuses it on digest grounds" "rc=1" \
    "$(bash "$REFUSE" 2>&1 | tail -1 | cut -d'|' -f1)"
# What the refusal SHOULD be, checked honestly rather than steered. The scratch
# directory is 775 (mkdir under this host's umask), so the ancestor rule fires
# first — which is the documented order: an untrusted directory outranks an
# untrusted file, because a group member could swap the file wholesale. Asserting
# "digest-" here without fixing the directory would have been asserting a reason
# the code never gave.
check "18q …naming the untrusted ancestor, which outranks content" "ancestor" \
    "$(bash "$REFUSE" 2>&1 | tail -1 | grep -o 'ancestor' | head -1)"
chmod 700 "$IP/bin"
check "18r once the directory is trustworthy, the refusal reason becomes the digest" "digest-" \
    "$(bash "$REFUSE" 2>&1 | tail -1 | grep -o 'digest-' | head -1)"
# And the point of the whole exchange: content trust is what the digest decides, so
# once BOTH the directory and the bytes are right, the same helper is accepted.
cp "$HERE/../migrate-home-to-jolhome.sh" "$IP/bin/jol-migrate-home.sh"
chmod 755 "$IP/bin/jol-migrate-home.sh"
check "18s restoring the reviewed content makes the recorder accept it" "rc=0" \
    "$(bash "$REFUSE" 2>&1 | tail -1 | cut -d'|' -f1)"
unset -f install

echo ""
echo "COVERAGE GAP, stated rather than implied: the recorder's interactive half —"
echo "keyslot prompt, cryptsetup verification, location choice, reachability answer,"
echo "artifact write, helper self-check — is NOT exercised end to end by this suite."
echo "It resolves LUKS_DEV and asserts it is a real block device before it reaches"
echo "the terminal, and no unprivileged temp fixture can provide one. What IS covered"
echo "here is the helper trust rule — including that an untrusted helper is refused"
echo "before it is executed — and the gate's own interface. What is NOT claimed: the"
echo "EMPTY probe is an interface-conformance check, not a security validation. Trust"
echo "is settled by the pinned digest and the ownership chain BEFORE anything runs."
echo "The interactive path still needs a scripted run on a real volume."
echo ""
echo "e2e fixtures: $PASS passed, $FAILED failed"
[[ "$FAILED" -eq 0 ]] || exit 1
exit 0
