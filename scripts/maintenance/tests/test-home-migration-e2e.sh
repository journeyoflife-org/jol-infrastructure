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
df() {
    local out="" path="${!#}"
    case "$1" in -B1) out="size,used,avail" ;; -k) out="${2#--output=}" ;; esac
    case "$out" in
        size,used,avail) printf '     Size       Used      Avail\n% 12d % 12d % 12d\n' \
                              $((100*1024*1024*1024)) $((78*1024*1024*1024)) $((9*1024*1024*1024)) ;;
        used)  printf 'Used\n%s\n' "$((78*1024*1024))" ;;
        avail) printf 'Avail\n%s\n' "$((928*1024*1024))" ;;
        *)     printf '?\n' ;;
    esac
    : "$path"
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
contains "and the remedy names the copy source it was given" "sudo mount -o ro /dev/disk/by-uuid/$OLD_UUID $HM"
contains "and states that HOME_MOUNT is the fstab target" "HOME_MOUNT stays $HM throughout"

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

echo ""
echo "e2e fixtures: $PASS passed, $FAILED failed"
[[ "$FAILED" -eq 0 ]] || exit 1
exit 0
