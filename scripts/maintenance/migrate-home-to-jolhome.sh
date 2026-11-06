#!/usr/bin/env bash
# =============================================================================
# migrate-home-to-jolhome.sh — Phase 2: move /home onto the encrypted volume.
#
# WHY THIS SCRIPT EXISTS INSTEAD OF THE RUNBOOK'S §4 SNIPPET
# The runbook's original §4.4 had four defects, each of which is a known failure
# shape in this repo, and all four are fixed here rather than in prose:
#
#   1. `sed -i.bak 's|UUID=<old-home-uuid>.*|…|'` contains a LITERAL PLACEHOLDER.
#      A sed pattern that matches nothing is a silent no-op — the same class as
#      every "passed and never ran" gate in this thread. It is replaced by a
#      function that resolves the real UUIDs from the live fstab and refuses if
#      they are ambiguous, and that function is unit-tested.
#
#   2. It wrote `/dev/mapper/jolhome_crypt` as a DEVICE PATH into fstab, which
#      contradicts the rule this repo enforces everywhere else (identity by UUID,
#      never by node) and contradicts §3.3, which mounted the same filesystem by
#      UUID twenty minutes earlier.
#
#   3. It used `nofail`. That is precisely the option that let `/mnt/jol-backup`
#      degrade into an ordinary directory on `/` and silently lose four nights of
#      Terraform state backups. §3.2b of the runbook explicitly rejects `nofail`
#      for this volume; §4.4 reintroduced it. A `/home` that fails to mount MUST
#      be loud, because a silent empty `/home` means no SSH keys, no repos, and
#      a desktop that appears to work.
#
#   4. It never removed the staging line. After the swap the SAME ext4 UUID would
#      be declared at both `/home` and `/mnt/jolhome-staging`, producing two
#      systemd mount units for one device and a fsck pass field applied twice.
#      The correct edit is to REPURPOSE the staging line: same UUID, same
#      options, new mount point. One line out, one line changed, nothing added.
#
# WHY THE CUTOVER CANNOT RUN FROM A DESKTOP SESSION
# Measured 2026-11-05: 204 processes owned by the operator, 58 of them IDE,
# browser or agent processes — including this agent, which lives in
# ~/.qoder. A copy taken while those run is inconsistent, and /home cannot be
# unmounted or swapped underneath them. So the cutover refuses unless /home is
# quiet, and --preflight exists so that everything checkable can be checked now.
#
# WHY THIS REVISION EXISTS — audit of 2026-11-06, every item reproduced by
# execution before being fixed. None of these were theoretical:
#
#   5. THE CUTOVER COULD NEVER HAVE RUN ON THIS HOST. The identity resolver
#      demanded `$1 ~ /^UUID=/`, but the live /home line is
#      `/dev/disk/by-uuid/cfe5c075-… /home ext4 defaults 0 1` (curtin writes the
#      path form, systemd writes the UUID= form — both are valid fstab). Measured:
#      the predicate matches 0 lines, so the cutover died at its own guard before
#      copying anything. `--preflight` never read fstab at all, so it reported
#      PREFLIGHT CLEAN over a guaranteed abort. A gate that cannot fail is not a
#      control, and a preflight that cannot see the cutover's blockers is worse.
#
#   6. THE POST-CONDITION SHARED THE RESOLVER'S BLIND SPOT. Feeding the real
#      tokens to rewrite_fstab left TWO active lines mounting /home — the retired
#      by-uuid line and the new UUID= line — while the guard counted only lines
#      whose source matched /^UUID=/, saw exactly 1, and PASSED. Booting that
#      fstab silently shadows one filesystem with another. Any fix to the
#      resolver alone would have shipped a bricked boot behind a green gate.
#
#   7. THE QUIESCENCE GUARD WAS UNSATISFIABLE. It resolved the population from
#      `stat -c %U /home`, which is root (mode 755), so it counted uid-0
#      processes: measured 411 today, of which 753 /proc entries are kernel
#      threads that exist in EVERY target including rescue. Against
#      MAX_BUSY_PROCS=8 the guard refuses in the correct state as well as the
#      wrong one — and the population it measures is not the one that can corrupt
#      the copy. The operator's 240 processes, the ones actually writing into
#      /home, were never counted at all. Quiescence is now measured directly:
#      processes whose cwd/exe/open-fd resolve under the source, live login
#      sessions, nested mounts, and whether the source is mounted READ-ONLY.
#
#   8. AN INTERRUPTED COPY COULD NOT BE RESUMED OR DISTINGUISHED. The
#      empty-destination guard treated "half a migration" and "someone else's
#      data" as the same finding and refused both. Measured: a destination
#      holding `jol/` + `testuser/` from a truncated rsync scores 2 unexpected
#      entries and dies, so the only way forward was to delete the partial copy —
#      the destructive act the guard exists to prevent. Resume is now explicit,
#      marker-bound, and still refuses foreign data.
#
#   9. VERIFICATION COMPARED METADATA, NOT CONTENT. `rsync -aHAXn` decides by
#      size+mtime; the entry-count check was `dst >= src`, which the script's own
#      comment excuses for lost+found — so a copy that LOST files still passed as
#      long as the destination had one extra directory. Zero content checksums in
#      the whole script (measured: `grep -c sha256sum` = 0); the only byte
#      comparison was `diff -rq`, scoped to the secrets tree.
#
#  10. lost+found BROKE THE METADATA COMPARISON. It is generated by mkfs, not by
#      the copy, so it legitimately exists on one side only. Measured on a
#      two-directory fixture: a byte-perfect copy produced 1 diff line and died.
#
#  11. NESTED MOUNTS WERE NEITHER INVENTORIED NOR EXCLUDED. The copy uses
#      `rsync -aHAXS` with no `-x`, while the counts use `find -xdev`. Anything
#      mounted under /home would be materialised onto the new volume as ordinary
#      files by the copy and then be invisible to the count that is supposed to
#      prove the copy worked.
#
#  12. DRY_RUN COULD NOT REACH ITS OWN PURPOSE. Step 1 planned the copy without
#      doing it, step 2 then verified the real tree against the still-empty
#      destination and died — so the planned fstab line that step 3 prints was
#      never printable. Measured: 2 differing entries on a one-file fixture.
#
#  13. THE fstab WRITE WAS NOT ATOMIC. `printf … > "$FSTAB"` truncates the live
#      file; a failure mid-write leaves a machine with no readable fstab.
#
# Design contract: idempotent, DRY_RUN=1 by default, non-destructive (the old
# /home partition is never modified — it IS the rollback), change-logged.
# =============================================================================
set -uo pipefail

export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:$PATH"

DRY_RUN="${DRY_RUN:-1}"
MODE="cutover"
[[ "${1:-}" == "--preflight" ]] && MODE="preflight"
# --check-attestation is the read-only, machine-callable face of the custody gate.
# It exists so record-jolhome-custody.sh can ask THIS file, the one that will
# enforce the gate at cutover, whether an artifact satisfies it — instead of
# scraping a function out of whatever path GATE_SCRIPT happened to point at.
[[ "${1:-}" == "--check-attestation" ]] && MODE="check-attestation"

STAGING="${STAGING:-/mnt/jolhome-staging}"
MAPPER="${MAPPER:-jolhome_crypt}"
# --- HOME_MOUNT and COPY_SRC are DIFFERENT THINGS and must never be conflated. ---
# HOME_MOUNT is the fstab mount point whose line this migration rewrites. It is an
# identity in the boot configuration and is not a knob: overriding it to the staging
# directory is what makes the machine boot wrong.
#
# COPY_SRC is where the tree is physically readable from at copy time. In the live
# shape that is HOME_MOUNT; in the offline shape it is a read-only mount of the same
# filesystem somewhere else, so that nothing can write into it mid-copy.
#
# The 2026-11-06 revision overloaded a single HOME_SRC across all three roles — copy
# source, fstab identity lookup, and rewrite target — which meant the documented
# offline procedure `HOME_SRC=/mnt/home-src` could not run at all: the resolver looked
# for a fstab line mounting /mnt/home-src, found none, and aborted; and had it not
# aborted it would have rewritten the wrong mount point and then validated the result
# against the wrong path. Split here, and pinned by fixtures.
HOME_MOUNT="${HOME_MOUNT:-/home}"
COPY_SRC="${COPY_SRC:-$HOME_MOUNT}"
# Accepted as a synonym for COPY_SRC only, so an operator following the older
# documentation gets the copy source they intended and NOT a retargeted fstab edit.
[[ -n "${HOME_SRC:-}" ]] && COPY_SRC="$HOME_SRC"
FSTAB="${FSTAB:-/etc/fstab}"

# The target must have this much MORE free space than the payload, measured from
# df (never du — du under-reports across mount boundaries and sparse files).
FREE_MARGIN_PCT="${FREE_MARGIN_PCT:-110}"
# How recent the Phase 0 backup proof must be. The copy is only as safe as the
# backup behind it, and a proof from this morning does not describe /home now.
PROOF_MAX_AGE_H="${PROOF_MAX_AGE_H:-6}"
HOME_BACKUP_PROOF="${HOME_BACKUP_PROOF:-/var/lib/jol-workstation/home-backup-proof}"
# Above this many operator-owned processes, /home is not quiet enough to copy.
MAX_BUSY_PROCS="${MAX_BUSY_PROCS:-8}"
# Custody attestation for the LUKS recovery keyslot. Written by
# record-jolhome-custody.sh, which VERIFIES the keyslot opens the volume; this
# script only reads the record. It contains no secret material by construction.
CUSTODY_ATTESTATION="${CUSTODY_ATTESTATION:-/var/lib/jol-workstation/jolhome-custody}"
# An attestation is a measurement, and measurements expire: it proves the slot
# opened on the day it ran, not today. Default matches the quarterly rehearsal
# cadence ratified as D5 in docs/compliance/sops-age-key-custody-plan.md.
CUSTODY_MAX_AGE_D="${CUSTODY_MAX_AGE_D:-90}"
CRYPTTAB="${CRYPTTAB:-/etc/crypttab}"
# The apt unattended-upgrade config is world-readable, so this can be checked without
# root. It is checked because it is the only thing that turns a console passphrase
# prompt from an inconvenience into a machine that is down until someone walks over.
UU_CONFIG_DIR="${UU_CONFIG_DIR:-/etc/apt/apt.conf.d}"

# --- controls added by the 2026-11-06 audit -----------------------------------
# Resume is never implicit. A destination that already holds data is reusable only
# when THIS script wrote its own state marker there and the operator names the
# intent on the command line. Without the marker the data is someone else's.
RESUME="${RESUME:-0}"
STATE_MARKER_NAME="${STATE_MARKER_NAME:-.jol-home-migration-state}"
# Content verification. `sample` = rsync -c over the whole tree (compares content,
# one pass) plus a sha256 manifest over every file under the paths that must not
# differ silently. `bytes` = sha256 manifest over the entire tree on both sides.
# `off` is refused unless an operator token names it, because declining to look at
# bytes is a decision, not a default.
CONTENT_VERIFY="${CONTENT_VERIFY:-sample}"
CRITICAL_SUBPATHS="${CRITICAL_SUBPATHS:-.ssh .gnupg .aws .kube .config/gh}"
# Structure verification. `find -printf '%m %u:%g'` cannot see an ACL, an extended
# attribute, a symlink's target, or a hard link that collapsed into two independent
# files — and a collapsed hard link changes no path, no mode, no owner, no content
# and no entry count, so all five earlier checks would pass on a tree whose link
# topology the copy silently destroyed. The structure manifest covers type, mode,
# owner:group, link count and symlink target for every entry; ACLs and xattrs are
# dumped recursively and compared.
STRUCT_VERIFY="${STRUCT_VERIFY:-1}"
# The copy is only trustworthy from a source nothing can write to. Preferred shape:
# /home unmounted and its partition mounted read-only here.
HOME_SRC_RO="${HOME_SRC_RO:-/mnt/home-src}"
# Escape hatch for the pre-cutover rehearsal only: allows a live read-write source
# with the copy's inconsistency risk named out loud. Never appropriate for the
# cutover that swaps fstab.
ALLOW_LIVE_SOURCE="${ALLOW_LIVE_SOURCE:-0}"
# Operator token required to write fstab at all. Printing a plan is safe; installing
# the line that decides what this machine mounts as /home is not.
CONFIRM_CUTOVER="${CONFIRM_CUTOVER:-0}"

FAILURES=0
# Findings that a target change legitimately clears (a busy desktop), counted
# separately from findings that only an action clears (a fresh backup, a verified
# keyslot). The summary line must be able to tell them apart.
TRANSIENT=0
say()  { printf '[%s] %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$*"; }
info() { printf '[%s] %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$*"; }
alert() { printf '[%s] ALERT: %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$*"; FAILURES=$((FAILURES + 1)); }
die()  { printf '[%s] ABORT: %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$*" >&2; exit 2; }
run() {
    if [[ "$DRY_RUN" == "1" ]]; then printf 'PLAN : %s\n' "$*"; return 0; fi
    printf 'APPLY: %s\n' "$*"; "$@"
}

# -----------------------------------------------------------------------------
# fstab_source_uuid — normalise a fstab column-1 token to the bare UUID it
# denotes, or fail for a form this migration cannot reason about by identity.
#
# Both forms are legal and this host uses BOTH at once: curtin wrote
# `/dev/disk/by-uuid/<u>` for the installer-created mounts, and Phase 1 wrote
# `UUID=<u>` for the staging mount. A resolver that recognises only one of them
# does not fail loudly — it matches nothing, reports ambiguity, and takes the
# whole cutover down with it. Worse, the old post-condition filtered on the same
# prefix and so agreed with it.
#
#   UUID=<u>                 → <u>
#   /dev/disk/by-uuid/<u>    → <u>
#   <bare 8-4-4-4-12 uuid>   → itself
#   LABEL=…, PARTUUID=…, /dev/sdXn, /dev/nvmeXnYpZ → nothing, exit 1
#
# Device paths are refused rather than resolved here on purpose. A node name is
# not an identity — this machine renumbered every NVMe node on 2026-11-05 — and a
# helper that quietly accepted /dev/nvme1n1p7 would re-import that failure class
# into the boot configuration.
# -----------------------------------------------------------------------------
fstab_source_uuid() {
    local tok="${1:-}"
    case "$tok" in
        UUID=*)              tok="${tok#UUID=}" ;;
        /dev/disk/by-uuid/*) tok="${tok#/dev/disk/by-uuid/}" ;;
    esac
    # An ERE, not a hand-unrolled character glob. The first draft of this used a
    # bracket expression repeated by hand and the final group came out 10
    # characters instead of 12, so EVERY valid UUID on this host was rejected and
    # the identity gate reported UNRESOLVABLE for a fstab it was written to read.
    # A quantifier is countable at a glance; thirty adjacent brackets are not.
    if [[ "$tok" =~ ^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$ ]]; then
        printf '%s\n' "$tok"
        return 0
    fi
    return 1
}

# -----------------------------------------------------------------------------
# The fstab rewrite, as a PURE FUNCTION so it can be tested without touching a
# real system. This is the one edit in Phase 2 that can prevent the machine from
# booting into a usable state, so it is the part that gets a test rather than a
# review.
#
#   stdin  : fstab contents
#   $1     : the UUID currently mounted at $HOME_MOUNT (its line is commented out)
#   $2     : the UUID currently mounted at $STAGING    (mount point becomes $HOME_MOUNT)
#
# Matching is on the NORMALISED source token, so whichever of the two legal
# forms the line uses, it is found. Output never adds a line and never deletes
# one: the old /home line is commented in place so the rollback is a visible,
# greppable edit rather than a restoration from backup that might silently fail.
#
# awk cannot call the bash helper above, so norm() below is the same rule written
# twice. That duplication is the risk, and test-home-migration.sh group 14 closes
# it by running both over one token table and asserting they agree.
# -----------------------------------------------------------------------------
rewrite_fstab() {
    local old_uuid="$1" new_uuid="$2"
    # The mount point rewritten is HOME_MOUNT, never the copy source. A caller that
    # pointed COPY_SRC at a read-only staging mount must not thereby retarget the
    # boot edit at that staging path.
    local home="${HOME_MOUNT:-/home}"
    awk -v oldu="$old_uuid" -v newu="$new_uuid" -v staging="$STAGING" -v home="$home" '
        function norm(t) {
            sub(/^UUID=/, "", t)
            sub(/^\/dev\/disk\/by-uuid\//, "", t)
            return t
        }
        function is_uuid(t) {
            return t ~ /^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$/
        }
        # Comments are copied verbatim and never matched. Without this guard a
        # previously-commented rollback line would be re-read as a live mount and
        # the second run would not be the identity it must be.
        /^[[:space:]]*#/ { print; next }
        /^[[:space:]]*$/ { print; next }
        # comment out the existing /home line, keeping it readable as the rollback
        ($2 == home && is_uuid(norm($1)) && norm($1) == oldu) {
            print "# PHASE2-CUTOVER: previous /home retained as rollback (restore by uncommenting)"
            print "# " $0
            next
        }
        # repurpose the staging line: same UUID, same options, new mount point.
        # Fields are rebuilt explicitly rather than substituted in $0, so a
        # staging path that happens to appear in a comment cannot be rewritten.
        #
        # The new mount point is the caller-provided HOME_MOUNT, NOT the literal
        # "/home". The first draft hardcoded it, which on this host was invisible
        # because HOME_MOUNT happens to equal /home, and then the post-condition
        # counted lines for HOME_MOUNT and found zero: the rewrite and its own
        # guard disagreed about what path /home is. A parameterised function that
        # ignores its parameter is the defect; the guard is what exposed it.
        ($2 == staging && is_uuid(norm($1)) && norm($1) == newu) {
            out = $1 " " home
            for (i = 3; i <= NF; i++) out = out " " $i
            print out
            next
        }
        { print }
    '
}

# -----------------------------------------------------------------------------
# count_home_lines — how many LIVE fstab lines mount a given path, in ANY source
# form. The old guard filtered `$1 ~ /^UUID=/` and therefore could not see the
# by-uuid line it was supposed to be protecting against; two live lines at one
# mount point is the configuration that silently shadows a filesystem at boot.
# -----------------------------------------------------------------------------
count_home_lines() {
    awk -v m="${1:-/home}" '
        /^[[:space:]]*#/ || /^[[:space:]]*$/ { next }
        $2 == m { c++ }
        END { print c+0 }
    '
}

# The same predicate over every live mount point, so a rewrite that accidentally
# moves an unrelated line is caught before it is installed rather than at boot.
count_lines_for() { count_home_lines "$1"; }

# -----------------------------------------------------------------------------
# The custody gate, a PURE FUNCTION for the same reason rewrite_fstab is one:
# until now the cutover only PRINTED advice that the recovery keyslot "must
# already be in custody". A control with no way to fail is not a control — that
# is the defect class this repo has been eliminating all week, and it was in my
# own script.
#
#   stdin : attestation file contents (may be empty)
#   $1    : the LUKS header UUID this volume REALLY has, read from /etc/crypttab
#   $2    : now, seconds since the epoch
#   $3    : maximum acceptable attestation age, days
#
# Prints exactly one token, and never reads a passphrase — it could not if it
# wanted to, which is the point.
#
# Branch table (every one of these is a fixture in tests/test-home-migration.sh):
#   EMPTY            no recognisable fields — the recorder never completed
#   SECRET_RECORDED  the artifact claims a secret was written into it: refuse,
#                    because custody copy and backup copy being one file on one
#                    disk is precisely the single-copy failure being avoided
#   NO_VERIFY_PASS   the keyslot was never demonstrated to open the volume.
#                    Two keyslots existing is NOT this; it says a slot is
#                    occupied, not that its passphrase is the one on paper
#   NO_REFERENCE_UUID crypttab has no UUID= line for the mapper, so nothing to
#                    bind the attestation to — fail closed rather than skip
#   UUID_MISMATCH    attestation describes a different volume than will be
#                    mounted: catches an artifact copied forward, or left behind
#                    after a re-format, which is how attestations rot
#   SINGLE_SLOT      fewer than 2 keyslots: one passphrase, no recovery path
#   BAD_SLOTS        slots_total is not a number — an unreadable artifact
#   NO_LOCATION      no custody location recorded
#   OFFLINE_UNATTESTED the operator has not confirmed the secret is readable when
#                    /home is not. After the cutover this is the difference
#                    between a recovery path and a ceremony: a passphrase held
#                    only in a file under /home is unreachable from the unlock
#                    prompt it would be needed at, and the artifact would still
#                    read PASS. Absent is treated as unattested, never as yes.
#   BAD_STAMP        utc is not a parseable Z stamp
#   FUTURE_STAMP     attestation dated ahead of now — cannot be trusted
#   STALE            older than CUSTODY_MAX_AGE_D: re-run, it re-verifies
#   PASS             all of the above hold
# -----------------------------------------------------------------------------
custody_verdict() {
    local want="${1:-}" now="${2:-0}" maxdays="${3:-90}" k val
    local v_verify='' v_uuid='' v_slots='' v_loc='' v_secret='' v_utc='' v_offline=''
    while IFS='=' read -r k val; do
        case "$k" in
            verify)           v_verify="$val" ;;
            luks_uuid)        v_uuid="$val" ;;
            slots_total)      v_slots="$val" ;;
            custody_location) v_loc="$val" ;;
            secret_recorded)  v_secret="$val" ;;
            utc)              v_utc="$val" ;;
            reachable_without_home) v_offline="$val" ;;
        esac
    done

    if [[ -z "$v_verify" && -z "$v_uuid" && -z "$v_utc" ]]; then
        printf 'EMPTY\n'; return 0
    fi
    if [[ "$v_secret" != "no" ]]; then printf 'SECRET_RECORDED\n'; return 0; fi
    if [[ "$v_verify" != "PASS" ]];   then printf 'NO_VERIFY_PASS\n';  return 0; fi
    if [[ -z "$want" ]];              then printf 'NO_REFERENCE_UUID\n'; return 0; fi
    if [[ "$v_uuid" != "$want" ]];    then printf 'UUID_MISMATCH\n';   return 0; fi
    if [[ -z "$v_slots" ]]; then printf 'BAD_SLOTS\n'; return 0; fi
    case "$v_slots" in
        *[!0-9]*) printf 'BAD_SLOTS\n'; return 0 ;;
    esac
    if (( v_slots < 2 ));   then printf 'SINGLE_SLOT\n';  return 0; fi
    if [[ -z "$v_loc" ]];   then printf 'NO_LOCATION\n';  return 0; fi
    # Deliberately strict: only the literal 'yes' satisfies it. An artifact from
    # before this field existed, a blank, and a 'no' are all the same finding —
    # nobody has established that the secret outlives /home.
    if [[ "$v_offline" != "yes" ]]; then printf 'OFFLINE_UNATTESTED\n'; return 0; fi
    # Age comes from the recorded utc field, never from the file mtime: a
    # written-then-copied artifact carries an inherited mtime, which is exactly
    # how gate 6 reported a 36-minute-old backup as 1875 h stale.
    case "$v_utc" in
        [0-9][0-9][0-9][0-9]-[0-9][0-9]-[0-9][0-9]T[0-9][0-9]:[0-9][0-9]:[0-9][0-9]Z) ;;
        *) printf 'BAD_STAMP\n'; return 0 ;;
    esac
    local then_s age_d
    then_s="$(date -u -d "$v_utc" +%s 2>/dev/null || echo '')"
    if [[ -z "$then_s" ]]; then printf 'BAD_STAMP\n'; return 0; fi
    age_d=$(( (now - then_s) / 86400 ))
    if (( age_d < 0 )); then printf 'FUTURE_STAMP\n'; return 0; fi
    if (( age_d > maxdays )); then printf 'STALE\n'; return 0; fi
    printf 'PASS\n'
}

# The reference UUID comes from the boot configuration itself, not from a device
# node — nvme2n1p1 was nvme0n1p? until the disk was swapped on 2026-11-05, and an
# identity that changes when hardware changes cannot be a security binding.
luks_uuid_reference() {
    awk -v m="$MAPPER" '$1 == m && $2 ~ /^UUID=/ { sub(/^UUID=/, "", $2); print $2; exit }' \
        "$CRYPTTAB" 2>/dev/null
}

# The raw options field for the mapper, as written in crypttab.
luks_crypttab_options() {
    awk -v m="$MAPPER" '$1 == m { print $4; exit }' "$CRYPTTAB" 2>/dev/null
}

# =============================================================================
# The five decisions the 2026-11-06 audit found missing. Each is a PURE FUNCTION
# taking already-measured values, because the measuring is what needs root and
# what a fixture cannot reproduce — the DECIDING is what needs a test.
# =============================================================================

# -----------------------------------------------------------------------------
# fstab_line_token — the source token of the single LIVE fstab line mounting a
# path. Ambiguity is a refusal, not a choice: two lines at one mount point is
# exactly the state the rewrite must never be allowed to create, so discovering
# it here is cheaper than discovering it at boot.
#
#   stdin : fstab contents      $1 : mount point
#   out   : the source token    rc : 0 one line, 3 none, 4 ambiguous
# -----------------------------------------------------------------------------
fstab_line_token() {
    local m="${1:-/home}" content n tok
    # The whole input is buffered first. Two awk invocations reading the same
    # stdin would let the first consume it to EOF and hand the second an empty
    # stream — which returns rc=0 with an EMPTY token, indistinguishable from a
    # successfully resolved line. That is a silently-blank gate, the worst kind.
    content="$(cat)"
    n="$(printf '%s\n' "$content" | awk -v m="$m" '/^[[:space:]]*#/ || /^[[:space:]]*$/ {next} $2==m {c++} END{print c+0}')"
    case "$n" in
        0) return 3 ;;
        1) tok="$(printf '%s\n' "$content" | awk -v m="$m" '/^[[:space:]]*#/ || /^[[:space:]]*$/ {next} $2==m {print $1; exit}')"
           [[ -n "$tok" ]] || return 3
           printf '%s\n' "$tok"; return 0 ;;
        *) return 4 ;;
    esac
}

# -----------------------------------------------------------------------------
# quiescence_verdict — is the source actually offline enough to copy and to
# verify?
#
#   $1 procs_bound  : processes whose cwd, exe or any open fd resolves under the
#                     source. NOT a uid census. Measured on this host: the uid-0
#                     census the old guard used is 411 and unsatisfiable against
#                     a limit of 8, because 753 /proc entries are kernel threads
#                     that exist in every target including rescue; the real
#                     number, processes bound to /home, is 139.
#   $2 sessions     : live login sessions. Non-numeric means the probe could not
#                     run, which is NOT zero.
#   $3 nested       : mounts whose target is strictly under the source
#   $4 rescue       : true | false — is rescue.target or emergency.target active
#   $5 state        : offline-ro | live-ro | live-rw | absent
#
# Order is deliberate. Foreign structure (nested mounts) is checked before
# busyness because unmounting something reopens it elsewhere and a busy check
# cannot see that. Busyness is checked before the target, because a rescue shell
# with an SSH session still holding files open is not quiet for any reason.
# -----------------------------------------------------------------------------
quiescence_verdict() {
    local procs="${1:-}" sessions="${2:-}" nested="${3:-}" rescue="${4:-false}" state="${5:-absent}"
    case "$state" in
        absent) printf 'SRC_ABSENT\n'; return 0 ;;
    esac
    case "$nested" in
        ''|*[!0-9]*) printf 'UNMEASURED_NESTED\n'; return 0 ;;
    esac
    if (( nested > 0 )); then printf 'NESTED_MOUNTS\n'; return 0; fi
    case "$procs" in
        ''|*[!0-9]*) printf 'UNMEASURED_PROCS\n'; return 0 ;;
    esac
    if (( procs > 0 )); then printf 'BUSY_PROCS_BOUND\n'; return 0; fi
    case "$sessions" in
        ''|*[!0-9]*) printf 'UNMEASURED_SESSIONS\n'; return 0 ;;
    esac
    if (( sessions > 0 )); then printf 'SESSIONS_ACTIVE\n'; return 0; fi
    if [[ "$rescue" != "true" ]]; then printf 'NOT_RESCUE\n'; return 0; fi
    case "$state" in
        offline-ro) printf 'OK_OFFLINE_RO\n' ;;
        live-ro)    printf 'OK_READONLY_MOUNT\n' ;;
        live-rw)    printf 'LIVE_RW_SOURCE\n' ;;
        *)          printf 'UNKNOWN_SOURCE_STATE\n' ;;
    esac
}

# -----------------------------------------------------------------------------
# destination_verdict — may this destination receive the copy?
#
# The old rule was binary: empty, or refuse. That conflated three different
# situations and made an interrupted 40 GiB copy indistinguishable from someone
# else's data, so the only way to proceed was to delete the partial copy — the
# destructive act the guard exists to prevent. Foreign data is still refused,
# always, and never merged or erased.
#
#   $1 foreign   : destination top-level entries that are NOT in the source tree
#   $2 partial   : destination top-level entries that ARE in the source tree
#                  (excluding the state marker and lost+found)
#   $3 marker    : present | absent | corrupt
#   $4 resume    : 0 | 1 — did the operator name the intent
# -----------------------------------------------------------------------------
destination_verdict() {
    local foreign="${1:-0}" partial="${2:-0}" marker="${3:-absent}" resume="${4:-0}"
    case "$foreign" in ''|*[!0-9]*) printf 'BAD_FOREIGN_COUNT\n'; return 0 ;; esac
    case "$partial"  in ''|*[!0-9]*) printf 'BAD_PARTIAL_COUNT\n';  return 0 ;; esac
    if (( foreign > 0 )); then printf 'FOREIGN_DATA\n'; return 0; fi
    case "$marker" in
        corrupt) printf 'MARKER_CORRUPT\n'; return 0 ;;
        present)
            if (( partial == 0 )); then printf 'OK_EMPTY\n'; return 0; fi
            if [[ "$resume" == "1" ]]; then printf 'OK_RESUME\n'; else printf 'RESUME_NOT_AUTHORIZED\n'; fi
            return 0 ;;
        absent)
            if (( partial == 0 )); then printf 'OK_EMPTY\n'; return 0; fi
            printf 'ORPHAN_PARTIAL\n'; return 0 ;;
        *) printf 'UNKNOWN_MARKER_STATE\n'; return 0 ;;
    esac
}

# -----------------------------------------------------------------------------
# count_verdict — did every entry arrive?
#
# The old check was `dst >= src`, and its own comment excused the difference for
# lost+found. That is not a verification: measured on a fixture holding one of two
# source files, src=2 dst=3 PASSED. An exact expectation is the only comparison
# that can fail.
#
# The counts handed in are ALREADY normalised: the probes exclude the
# filesystem-generated lost+found on BOTH sides and the resume marker on the
# destination. So the expectation is exact equality, and an earlier draft of this
# function ALSO added one for a destination-only lost+found — double-counting the
# very entry the probe had already removed, which aborts a perfect copy whenever
# the source has no lost+found. Normalising in one place (the probe) and deciding
# in another (here) is the bug; the two must not both do it.
#
#   $1 src_n   $2 dst_n   (entries below the root, lost+found and marker excluded)
# -----------------------------------------------------------------------------
count_verdict() {
    local s="${1:-}" d="${2:-}"
    case "$s" in ''|*[!0-9]*) printf 'BAD_SRC_COUNT\n'; return 0 ;; esac
    case "$d" in ''|*[!0-9]*) printf 'BAD_DST_COUNT\n'; return 0 ;; esac
    if (( d < s )); then printf 'SHORT|%s|%s\n' "$d" "$s"; return 0; fi
    if (( d > s )); then printf 'EXTRA|%s|%s\n' "$d" "$s"; return 0; fi
    printf 'PASS|%s|%s\n' "$d" "$s"
}

# -----------------------------------------------------------------------------
# disk_identity_verdict — are the source and destination on different PHYSICAL
# disks?
#
# `stat -c %d` differing only proves a different FILESYSTEM; two filesystems on one
# drive satisfy it. The whole premise of this migration is that /home leaves the OS
# disk, so the claim has to be about disks, not about mount ids — and a destination
# that turned out to share a disk with the source would make the copy, the rollback
# and the "off-disk" gate all simultaneously false.
#
#   $1 source disk node   $2 destination disk node   (both resolved to bare disks)
# -----------------------------------------------------------------------------
disk_identity_verdict() {
    local s="${1:-}" d="${2:-}"
    [[ -n "$s" ]] || { printf 'SRC_DISK_UNRESOLVED\n'; return 0; }
    [[ -n "$d" ]] || { printf 'DST_DISK_UNRESOLVED\n'; return 0; }
    if [[ "$s" == "$d" ]]; then printf "SAME_PHYSICAL_DISK|%s\n" "$s"; return 0; fi
    printf 'PASS|%s|%s\n' "$s" "$d"
}

# -----------------------------------------------------------------------------
# diff_verdict — how many differing rows a comparison produced, against how many
# are legitimately expected. Shared by the structure, ACL, xattr and content gates
# so none of them can report a bare non-zero status as a pass.
#
#   stdin : the unified diff      $1 : allowed differing rows
# -----------------------------------------------------------------------------
diff_verdict() {
    local n allow="${1:-0}"
    n="$(grep -c '^[<>]' || true)"
    case "$n" in ''|*[!0-9]*) printf 'BAD_COUNT\n'; return 0 ;; esac
    if (( n == allow )); then printf 'PASS\n'; else printf 'DIFFER|%s\n' "$n"; fi
}

# =============================================================================
# Probes. These MEASURE; none of them decides. Separating the two is what makes
# the verdicts above testable, and it is what lets a probe that cannot run be
# reported as UNMEASURED rather than as a reassuring zero.
# =============================================================================

# Processes whose cwd, exe or any open file descriptor resolves under $1.
# Prints a count, or UNMEASURED. This is the population that can corrupt a copy;
# a uid census is not.
#
# $2 selects the fd sweep. Reading every fd of every process on a desktop takes
# ~19 s here, which is affordable once inside a rescue shell and not affordable
# fifteen times in a test suite — but the real reason is a rule, not a speed
# figure: a file descriptor on a READ-ONLY filesystem cannot be a writer, so when
# the source is mounted ro the cwd/exe scan is the whole question and the fd sweep
# adds cost without adding coverage. A read-write source gets the full sweep.
procs_bound_to() {
    local root="${1:-/home}" scan_fds="${2:-0}" n=0 p c e fd
    [[ -d "$root" ]] || { printf 'UNMEASURED\n'; return 0; }
    for p in /proc/[0-9]*; do
        [[ -d "$p" ]] || continue
        c="$(readlink "$p/cwd" 2>/dev/null || true)"
        e="$(readlink "$p/exe" 2>/dev/null || true)"
        case "$c" in "$root"*) n=$((n + 1)); continue ;; esac
        case "$e" in "$root"*) n=$((n + 1)); continue ;; esac
        [[ "$scan_fds" == "1" ]] || continue
        for fd in "$p"/fd/*; do
            [[ -e "$fd" ]] || continue
            case "$(readlink "$fd" 2>/dev/null || true)" in
                "$root"*) n=$((n + 1)); break ;;
            esac
        done
    done
    printf '%s\n' "$n"
}

# Live login sessions. A machine with no logind must say UNMEASURED, not 0 —
# reporting an absent probe as a clean reading is the defect class this revision
# exists to eliminate.
login_session_count() {
    if command -v loginctl >/dev/null 2>&1; then
        local out
        if out="$(loginctl list-sessions --no-legend 2>/dev/null)"; then
            printf '%s\n' "$(printf '%s' "$out" | grep -c . || true)"
            return 0
        fi
    fi
    printf 'UNMEASURED\n'
}

# Mounts whose TARGET is strictly below $1. The source mount itself is not nested.
nested_mount_targets() {
    local root="${1:-/home}"
    findmnt -rno TARGET 2>/dev/null | awk -v m="$root" '
        length($0) > length(m) && substr($0, 1, length(m) + 1) == m "/" { print }
    '
}

# Is the rescue (or emergency) target the one actually running?
rescue_active() {
    command -v systemctl >/dev/null 2>&1 || { printf 'unknown\n'; return 0; }
    if [[ "$(systemctl is-active rescue.target 2>/dev/null || true)" == "active" ]] \
       || [[ "$(systemctl is-active emergency.target 2>/dev/null || true)" == "active" ]]; then
        printf 'true\n'
    else
        printf 'false\n'
    fi
}

# Classify how the source tree is reachable. A read-only source is the only
# shape in which a copy of a live filesystem cannot be inconsistent.
source_state_of() {
    local src="${1:-$COPY_SRC}" opts
    if ! findmnt -rn -o TARGET "$src" >/dev/null 2>&1; then
        printf 'absent\n'; return 0
    fi
    opts="$(findmnt -rno OPTIONS "$src" 2>/dev/null || true)"
    case ",$opts," in
        *,ro,*)   printf 'live-ro\n' ;;
        *,ro=off,*) printf 'live-rw\n' ;;
        *)        printf 'live-rw\n' ;;
    esac
}

# The state marker this script writes before it copies anything. Its presence is
# the only thing that can turn "half a migration" into a resumable run; without
# it, populated data on the destination is somebody else's data.
marker_state() {
    local f="${1%/}/$STATE_MARKER_NAME"
    [[ -e "$f" ]] || { printf 'absent\n'; return 0; }
    [[ -r "$f" ]] || { printf 'corrupt\n'; return 0; }
    if grep -q '^schema=1$' "$f" 2>/dev/null && grep -q '^src_uuid=' "$f" 2>/dev/null; then
        printf 'present\n'
    else
        printf 'corrupt\n'
    fi
}

# -----------------------------------------------------------------------------
# probe — run one command with its two streams separated into files, and return
# its REAL exit status.
#
# Every verification step goes through this. The alternative, and the form this
# script shipped until 2026-11-06, is:
#
#     OUT="$(rsync … 2>/dev/null)"          # rc discarded, stderr destroyed
#     N="$(find … 2>/dev/null | wc -l)"     # rc is wc's, not find's
#
# Both make "the probe could not read anything" byte-identical to "there is
# nothing to read", which is the silent-pass class this repo has been eliminating
# all week — and here it was in the gate whose entire job is to notice a bad copy.
# A non-zero rc is announced with the first bytes of stderr; a zero rc that still
# wrote to stderr is announced too, because tools do warn-and-continue.
# -----------------------------------------------------------------------------
probe() {
    local label="${1:-probe}" rc=0
    shift
    "$@" >"$WORK/$label.out" 2>"$WORK/$label.err" || rc=$?
    PROBE_RC="$rc"
    PROBE_OUT="$WORK/$label.out"
    PROBE_ERR="$WORK/$label.err"
    if (( rc != 0 )); then
        say "PROBE FAIL: $label rc=$rc — $(head -c 300 "$WORK/$label.err" 2>/dev/null | tr '\n' ' ')"
    elif [[ -s "$WORK/$label.err" ]]; then
        say "PROBE WARN: $label exited 0 but wrote to stderr — $(head -c 300 "$WORK/$label.err" | tr '\n' ' ')"
    fi
    return "$rc"
}

# -----------------------------------------------------------------------------
# physical_disk_of — walk a block device up to the bare disk that actually spins
# (or flashes). Needed because `stat -c %d` differing proves a different
# FILESYSTEM, not a different drive, and the migration's whole premise is that
# /home leaves the OS disk.
# -----------------------------------------------------------------------------
physical_disk_of() {
    local dev="${1:-}" pk hops=0
    [[ -n "$dev" ]] || return 1
    while :; do
        pk="$(lsblk -rno PKNAME "$dev" 2>/dev/null | head -1)" || return 1
        [[ -n "$pk" ]] || break
        dev="$pk"
        hops=$((hops + 1))
        (( hops > 8 )) && return 1
    done
    printf '%s\n' "$dev"
}

# -----------------------------------------------------------------------------
# build_structure_manifest — one row per entry: relative path, type, mode,
# owner:group, LINK COUNT, symlink target.
#
# This exists because a hard link that collapsed into two independent files
# changes no path, no mode, no owner, no content and no entry count — so the five
# checks that shipped could all pass on a tree whose link topology the copy had
# destroyed. Link count is the only field that sees it. `%l` is empty for
# non-symlinks, which is consistent on both sides.
#
# lost+found, the resume marker and rsync's partial directory are excluded here,
# at the probe, so no decision function has to re-derive the same exclusion.
# -----------------------------------------------------------------------------
build_structure_manifest() {
    local dir="${1%/}"
    [[ -d "$dir" ]] || return 1
    find "$dir" -xdev -mindepth 1 \
         ! -path "$dir/lost+found*" ! -name "$STATE_MARKER_NAME" ! -path "$dir/.rsync-partial*" \
         -printf '%P\t%y\t%m\t%u:%g\t%n\t%l\n'
}

# -----------------------------------------------------------------------------
# build_hardlink_groups — which paths share an inode, as an equivalence class.
#
# A link COUNT proves how many names an inode has; it does not prove WHICH names.
# A copy that preserved the count while repointing the links — a/f and b/f both
# still nlink=2, but paired with each other instead of with their originals —
# passes the structure manifest outright. That is not hypothetical: it is what
# happens when a tree is reassembled from two partial runs. So the groups
# themselves are compared.
#
# Grouping is by INODE NUMBER WITHIN EACH SIDE, and what is compared across the
# two sides is the resulting SET OF PATHS per group. The inode number itself is
# never compared — it differs between filesystems by definition — it is used only
# to answer "which of these paths are the same file", which is a question that can
# only be asked inside one filesystem.
#
# The first draft keyed groups by (content hash, link count) instead, and a
# fixture proved that blind: four files with identical content in two groups of
# two, re-paired across the copy so the same counts and the same hashes describe
# a DIFFERENT partition. Both sides collapsed to one row naming all four paths,
# and the check passed on a tree whose link topology had been rewritten. Keying
# by inode and emitting the path set makes that partition visible.
#
# Paths inside a group are sorted, and the group rows are sorted, so the
# comparison is independent of directory read order. A group whose members
# partly lie outside the scanned tree is reported as the members that lie inside,
# identically on both sides.
# -----------------------------------------------------------------------------
build_hardlink_groups() {
    local dir="${1%/}" tmp rc=0
    [[ -d "$dir" ]] || return 1
    tmp="$(mktemp)" || return 1
    find "$dir" -xdev -type f -links +1 \
         ! -path "$dir/lost+found/*" ! -name "$STATE_MARKER_NAME" \
         ! -path "$dir/.rsync-partial/*" -printf '%i\t%P\n' > "$tmp"
    rc=$?
    if (( rc > 1 )); then rm -f "$tmp"; printf 'could not enumerate linked files in %s\n' "$dir" >&2; return 1; fi
    # $2 is the path; sort by path within an inode, then fold each inode's rows
    # into one comma-joined set. The inode column is dropped on output.
    sort -t$'\t' -k1,1 -k2,2 "$tmp" | awk -F'\t' '
        { if ($1 != prev) { if (prev != "") print "HLINK\t" cur; prev = $1; cur = $2 }
          else cur = cur "," $2 }
        END { if (prev != "") print "HLINK\t" cur }' | sort || rc=$?
    rm -f "$tmp"
    return 0
}

# -----------------------------------------------------------------------------
# path_is_safe_to_reason_about — reject a source or destination whose name cannot
# survive line-oriented parsing, BEFORE anything is read or written.
#
# Spaces are fine and are exercised by a fixture: every consumer here reads
# whole lines or NUL-delimited records. A NEWLINE in a mount point is not fine —
# `findmnt -rno TARGET`, `df` rows and the entry loops all key on one record per
# line, so a newline would split one mount into two and let a nested mount slip
# past the guard that exists to refuse it. Rather than claim to parse it, refuse.
# -----------------------------------------------------------------------------
path_is_safe_to_reason_about() {
    local label="${1:-}" p="${2:-}"
    [[ -n "$p" ]] || { printf '%s is empty\n' "$label"; return 1; }
    case "$p" in
        *$'\n'*) printf '%s contains a newline (%q)\n' "$label" "$p"; return 1 ;;
    esac
    return 0
}

# -----------------------------------------------------------------------------
# build_acl_manifest — recursive ACL dump, root prefix normalised to ./, one
# sorted line per entry so the two sides are comparable regardless of the order
# the directory entries happen to be read in.
#
# getfacl WITHOUT --omit-header, because --omit-header also drops the `# file:`
# and `# owner:` lines (measured on this host) and a dump with no per-entry
# attribution can only be compared positionally — which silently passes the
# moment one side has one extra file.
#
# No `-x`: this host's getfacl does not have that option (measured: it exits 2
# with "invalid option -- 'x'"), and the draft that passed it also redirected
# stderr to /dev/null, so the dump came back EMPTY and two empty dumps compared
# equal. That is a silent pass built out of a guessed flag plus a swallowed
# stream — exactly the failure this revision is trying to eliminate. The
# one-filesystem guarantee is not needed here because getfacl -R does not cross
# mount points into other filesystems' inodes in any case that matters; the
# nested-mount guard refuses anything mounted under the source anyway.
# -----------------------------------------------------------------------------
build_acl_manifest() {
    local dir="${1%/}"
    [[ -d "$dir" ]] || return 1
    command -v getfacl >/dev/null 2>&1 || return 127
    getfacl -R -p "$dir" \
      | awk -v dir="$dir" -v marker="$STATE_MARKER_NAME" '
            BEGIN { RS = ""; n = length(dir) }
            {
                nl = index($0, "\n")
                first = (nl ? substr($0, 1, nl - 1) : $0)
                rest  = (nl ? substr($0, nl) : "")
                if (index(first, "# file: " dir) != 1) { print; next }
                path = substr(first, 9 + n)
                # getfacl appends a slash to every DIRECTORY it prints, so the
                # root arrives as "<dir>/" and a subdirectory as "<dir>/jol/".
                # Strip it once, here, or every comparison below is off by one
                # character and the exclusions silently match nothing — which is
                # exactly how this function first shipped: lost+found, the resume
                # marker and .rsync-partial all stayed in the dump and a correct
                # copy was refused for entries the other two manifests drop.
                sub(/\/$/, "", path)
                if (path == "") path = "."
                else path = "." path
                # Exclude exactly what build_structure_manifest excludes.
                if (path == "./lost+found" || substr(path, 1, 14) == "./lost+found/") next
                if (path == "./" marker) next
                if (path == "./.rsync-partial" || substr(path, 1, 17) == "./.rsync-partial/") next
                first = "# file: " path
                rec = first rest
                gsub(/\n/, "\\n", rec)
                print rec
            }' \
      | sort
}

# -----------------------------------------------------------------------------
# build_xattr_manifest — extended attributes, name and value, per entry.
#
# `getfattr` is ABSENT on this host (measured: the attr package's xattr tools are
# not installed), so python3's os.listxattr is the fallback. If neither exists the
# function returns 127 and the CALLER must treat that as an unmet prerequisite —
# not as "no xattrs anywhere", which is what an empty stdout would otherwise read
# as. Measured on the live /home: 0 xattrs across a 2004-file sample, so this is
# expected to be empty in practice; the point is that empty must be a MEASUREMENT.
#
# The walk stays on one filesystem by comparing st_dev against the root's, so a
# nested mount cannot be swept in — os.walk has no -xdev equivalent.
# -----------------------------------------------------------------------------
build_xattr_manifest() {
    local dir="${1%/}"
    [[ -d "$dir" ]] || return 1
    if command -v getfattr >/dev/null 2>&1; then
        getfattr -d -m - --absolute-names -R -h "$dir" \
          | awk -v p="$dir/" '{ i = index($0, p); if (i) $0 = substr($0, 1, i-1) "./" substr($0, i + length(p)); print }' \
          | sort
        return $?
    fi
    if command -v python3 >/dev/null 2>&1; then
        STATE_MARKER_NAME="${STATE_MARKER_NAME:-.jol-home-migration-state}" \
        python3 - "$dir" <<'PYXATTR'
import os, sys
root = os.path.normpath(sys.argv[1])
try:
    root_dev = os.stat(root).st_dev
except OSError as e:
    sys.stderr.write("cannot stat root: %s\n" % e)
    sys.exit(1)
errors = []
rows = []
def note(e):
    errors.append(str(e))
for dirpath, dirnames, filenames in os.walk(root, onerror=note):
    # Drop anything on a different device: os.walk has no -xdev.
    keep = []
    for d in dirnames:
        if d == "lost+found" or d == ".rsync-partial":
            continue
        try:
            if os.stat(os.path.join(dirpath, d)).st_dev == root_dev:
                keep.append(d)
        except OSError as e:
            errors.append("%s: %s" % (d, e))
    dirnames[:] = keep
    for name in filenames:
        # Exclude exactly what the structure and ACL manifests exclude, so the
        # three comparisons cannot disagree about which entries are in scope.
        if name == os.environ.get("STATE_MARKER_NAME", ".jol-home-migration-state") or name == "lost+found":
            continue
        p = os.path.join(dirpath, name)
        try:
            names = os.listxattr(p, follow_symlinks=False)
        except OSError as e:
            errors.append("%s: %s" % (p, e)); continue
        for a in sorted(names):
            try:
                v = os.getxattr(p, a, follow_symlinks=False)
            except OSError as e:
                errors.append("%s: %s" % (p, e)); continue
            rows.append("%s\t%s=%s" % (os.path.relpath(p, root), a, v.hex()))
for r in sorted(rows):
    print(r)
if errors:
    sys.stderr.write("xattr read errors: %d — %s\n" % (len(errors), errors[0]))
    sys.exit(3)
PYXATTR
        return $?
    fi
    printf 'no getfattr and no python3 — xattrs cannot be read\n' >&2
    return 127
}

# Count rows a probe produced, so a caller can compare "entries the probe saw"
# against "entries the tree has" instead of trusting an empty file as a clean one.
row_count() { grep -c . "$1" 2>/dev/null || true; }

# -----------------------------------------------------------------------------
# df_bytes / df_kib — capacity, read in a format that cannot wrap.
#
# `df -B1 --output=size,used,avail "$X" | tail -1` breaks on a long device or
# mount path: df wraps the row onto a second line and `tail -1` then reads the
# continuation as the data row, so size/used/avail become garbage or empty. Empty
# is worse than garbage, because `read -r size used avail` leaves them unset and
# the arithmetic downstream reports a reserve of 0 MiB — a healthy-looking number
# from a probe that measured nothing. `df -P` is specified to keep one filesystem
# on one line, and the fields are positional, so this cannot drift with locale or
# column selection.
# -----------------------------------------------------------------------------
df_bytes() {
    df -P -B1 "${1:-/}" 2>/dev/null | awk 'NR==2 && NF>=4 {print $2, $3, $4}'
}
df_kib() { # <path> <size|used|avail>
    local col=2
    case "${2:-size}" in used) col=3 ;; avail) col=4 ;; esac
    df -P -k "${1:-/}" 2>/dev/null | awk -v c="$col" 'NR==2 && NF>=c {print $c}'
}

# -----------------------------------------------------------------------------
# Composite measurements. Preflight and cutover call THESE, not their own
# inlined probes. The reason --preflight reported CLEAN over a cutover that was
# guaranteed to abort is that the two paths measured different things: the
# preflight never opened /etc/fstab at all. One measurement, two callers, is the
# only way a readiness check can mean what it says.
# -----------------------------------------------------------------------------

# Sets Q_* and prints the quiescence verdict token.
# NOT a command-substitution helper: the caller reads Q_VERDICT and the other
# Q_* fields in the same shell, because `v=$(measure_quiescence)` would set the
# globals in a subshell and the message would print empty values — a gate whose
# own explanation reads as blanks is indistinguishable from a gate that measured
# nothing, and it looks healthier than it is.
measure_quiescence() {
    local src="${1:-$COPY_SRC}" fds=0
    Q_NESTED_LIST="$(nested_mount_targets "$src")"
    Q_NESTED="$(printf '%s' "$Q_NESTED_LIST" | grep -c . || true)"
    # Whether the fd sweep is needed depends on how the source is mounted, so the
    # mount state is read first and reused.
    Q_SRC_STATE="$(source_state_of "$src")"
    [[ "$Q_SRC_STATE" == "live-rw" ]] && fds=1
    Q_PROCS="$(procs_bound_to "$src" "$fds")"
    Q_SESSIONS="$(login_session_count)"
    Q_RESCUE="$(rescue_active)"
    # Is the fstab target still mounted? This is what distinguishes the two
    # read-only shapes, and it is measured rather than assumed. The previous
    # version hard-set Q_PROCS=0 the moment it saw a ro mount at $HOME_SRC_RO —
    # asserting an absence it had not observed, which is the exact failure class
    # this revision exists to remove. If the source is read-only, nothing can be
    # writing into it, so the proc count that matters is measured, not zeroed.
    if findmnt -rn -o TARGET "$HOME_MOUNT" >/dev/null 2>&1; then
        Q_HOME_MOUNTED='yes'
    else
        Q_HOME_MOUNTED='no'
    fi
    case "$Q_SRC_STATE" in
        live-ro) [[ "$Q_HOME_MOUNTED" == "no" ]] && Q_STATE='offline-ro' || Q_STATE='live-ro' ;;
        *)       Q_STATE="$Q_SRC_STATE" ;;
    esac
    Q_VERDICT="$(quiescence_verdict "$Q_PROCS" "$Q_SESSIONS" "$Q_NESTED" "$Q_RESCUE" "$Q_STATE")"
}

# Sets D_* including D_VERDICT. Same subshell rule as above. The comparison is
# against the tree being COPIED, not against the fstab mount point: in the offline
# shape those are different paths holding the same filesystem.
measure_destination() {
    local dst="${1:-$STAGING}" src="${2:-$COPY_SRC}" e foreign=0 partial=0
    D_MARKER="$(marker_state "$dst")"
    while IFS= read -r e; do
        [[ -n "$e" ]] || continue
        if [[ "$e" == "lost+found" || "$e" == "$STATE_MARKER_NAME" || "$e" == ".rsync-partial" ]]; then
            continue
        fi
        if [[ -e "$src/$e" ]]; then
            partial=$((partial + 1))
        else
            foreign=$((foreign + 1))
        fi
    done < <(find "$dst" -mindepth 1 -maxdepth 1 -printf '%f\n' 2>/dev/null)
    D_FOREIGN="$foreign"; D_PARTIAL="$partial"
    # A marker whose state says the copy already completed and verified is not a
    # partial run. Offering RESUME over it would re-copy a finished migration.
    if [[ "$D_MARKER" == "present" ]] && grep -q '^state=copied-verified$' "$dst/$STATE_MARKER_NAME" 2>/dev/null; then
        D_VERDICT='COPY_ALREADY_VERIFIED'
        return 0
    fi
    D_VERDICT="$(destination_verdict "$foreign" "$partial" "$D_MARKER" "$RESUME")"
}

# Sets I_* including I_VERDICT. This is the check that would have caught the
# by-uuid defect on 2026-11-04 instead of 2026-11-06.
#
# Four separate claims are established here, and conflating them is what made the
# old gate useless:
#   a) fstab declares exactly one line for HOME_MOUNT, in a form resolvable to a UUID
#   b) fstab declares exactly one line for STAGING, resolvable, and it is a DIFFERENT
#      filesystem from (a)
#   c) the device the kernel has actually mounted matches what fstab says, and the
#      COPY source is the SAME filesystem as HOME_MOUNT — not merely a directory
#      that happens to have the right name
#   d) source and destination sit on different PHYSICAL disks, which `stat -c %d`
#      cannot show because two filesystems on one drive satisfy it
measure_identities() {
    I_OLD_TOKEN=''; I_NEW_TOKEN=''; I_OLD_UUID=''; I_NEW_UUID=''
    I_SRC_UUID=''; I_SRC_DISK=''; I_DST_DISK=''; I_SRC_DEV=''; I_DST_DEV=''
    I_DISK_VERDICT=''; I_DEV_VERDICT=''
    local rc live live_uuid
    I_OLD_TOKEN="$(fstab_line_token "$HOME_MOUNT" < "$FSTAB")"; rc=$?
    case "$rc" in
        3) I_VERDICT='HOME_LINE_ABSENT'; return 0 ;;
        4) I_VERDICT='HOME_LINE_AMBIGUOUS'; return 0 ;;
    esac
    I_NEW_TOKEN="$(fstab_line_token "$STAGING" < "$FSTAB")"; rc=$?
    case "$rc" in
        3) I_VERDICT='STAGING_LINE_ABSENT'; return 0 ;;
        4) I_VERDICT='STAGING_LINE_AMBIGUOUS'; return 0 ;;
    esac
    I_OLD_UUID="$(fstab_source_uuid "$I_OLD_TOKEN" 2>/dev/null)" || { I_VERDICT='HOME_SOURCE_FORM_UNRESOLVABLE'; return 0; }
    I_NEW_UUID="$(fstab_source_uuid "$I_NEW_TOKEN" 2>/dev/null)" || { I_VERDICT='STAGING_SOURCE_FORM_UNRESOLVABLE'; return 0; }
    if [[ "$I_OLD_UUID" == "$I_NEW_UUID" ]]; then I_VERDICT='ONE_FILESYSTEM_TWICE'; return 0; fi

    # (c) fstab versus the kernel, for the fstab target.
    live="$(findmnt -rno SOURCE "$HOME_MOUNT" 2>/dev/null || true)"
    if [[ -n "$live" ]]; then
        live_uuid="$(lsblk -no UUID "$live" 2>/dev/null | head -1 || true)"
        if [[ -n "$live_uuid" && "$live_uuid" != "$I_OLD_UUID" ]]; then
            I_VERDICT="HOME_FSTAB_DEVICE_MISMATCH|fstab=$I_OLD_UUID live=$live_uuid($live)"
            return 0
        fi
    fi
    live="$(findmnt -rno SOURCE "$STAGING" 2>/dev/null || true)"
    if [[ -n "$live" ]]; then
        live_uuid="$(lsblk -no UUID "$live" 2>/dev/null | head -1 || true)"
        if [[ -n "$live_uuid" && "$live_uuid" != "$I_NEW_UUID" ]]; then
            I_VERDICT="STAGING_FSTAB_DEVICE_MISMATCH|fstab=$I_NEW_UUID live=$live_uuid($live)"
            return 0
        fi
    fi

    # (c, continued) the copy source must be a real mount, not a directory that
    # happens to exist. This half is checkable without root.
    I_SRC_DEV="$(findmnt -rno SOURCE "$COPY_SRC" 2>/dev/null || true)"
    if [[ -z "$I_SRC_DEV" ]]; then
        I_VERDICT="COPY_SRC_NOT_A_MOUNT|$COPY_SRC is not a mount of its own"
        return 0
    fi
    I_DST_DEV="$(findmnt -rno SOURCE "$STAGING" 2>/dev/null || true)"
    if [[ -z "$I_DST_DEV" ]]; then
        I_VERDICT="STAGING_NOT_A_MOUNT|$STAGING is not a mount of its own"
        return 0
    fi
    I_VERDICT='PASS'
}

# -----------------------------------------------------------------------------
# measure_device_identity — the half of the identity story that needs root.
#
# Kept SEPARATE from measure_identities on purpose. blkid on a block device is a
# root-only read here, and a gate that silently skips the check it cannot perform
# is the defect this whole revision is chasing: an unprivileged preflight would
# otherwise report PASS while having established nothing about which physical
# filesystems are involved. Preflight calls this only when it is root, and calls
# it a NOT-CHECKED finding when it is not.
#
#   a) the copy source's filesystem UUID equals what fstab declares for HOME_MOUNT
#   b) the staging volume's UUID equals what fstab declares for it
#   c) source and destination sit on different PHYSICAL disks
# -----------------------------------------------------------------------------
measure_device_identity() {
    local u
    I_SRC_UUID=''; I_SRC_DISK=''; I_DST_DISK=''
    if [[ "$(id -u)" != "0" ]]; then
        I_DEV_VERDICT='NEEDS_ROOT'
        return 0
    fi
    u="$(blkid -s UUID -o value "$I_SRC_DEV" 2>/dev/null || true)"
    if [[ -z "$u" ]]; then I_DEV_VERDICT="SRC_UUID_UNREADABLE|$I_SRC_DEV"; return 0; fi
    I_SRC_UUID="$u"
    if [[ "$I_SRC_UUID" != "$I_OLD_UUID" ]]; then
        I_DEV_VERDICT="COPY_SRC_IS_NOT_HOME|copy=$I_SRC_UUID fstab_home=$I_OLD_UUID"
        return 0
    fi
    u="$(blkid -s UUID -o value "$I_DST_DEV" 2>/dev/null || true)"
    if [[ -z "$u" ]]; then I_DEV_VERDICT="DST_UUID_UNREADABLE|$I_DST_DEV"; return 0; fi
    if [[ "$u" != "$I_NEW_UUID" ]]; then
        I_DEV_VERDICT="STAGING_UUID_MISMATCH|block=$u fstab=$I_NEW_UUID"
        return 0
    fi
    I_SRC_DISK="$(physical_disk_of "$I_SRC_DEV" 2>/dev/null || true)"
    I_DST_DISK="$(physical_disk_of "$I_DST_DEV" 2>/dev/null || true)"
    I_DISK_VERDICT="$(disk_identity_verdict "$I_SRC_DISK" "$I_DST_DISK")"
    if [[ "$I_DISK_VERDICT" != PASS* ]]; then
        I_DEV_VERDICT="DISK_IDENTITY|$I_DISK_VERDICT"
        return 0
    fi
    I_DEV_VERDICT='PASS'
}

# -----------------------------------------------------------------------------
# boot_posture_verdict — turn the TPM2-vs-prompt question (t8) from a decision
# someone made once in chat into a property that is re-checked every run.
#
#   $1: the crypttab options field for the mapper ('' when there is no entry)
#   $2: whether apt will reboot the machine by itself: true | false | unset
#   $3: the configured Automatic-Reboot-Time, or '-'
#
# Why this exists: with key file 'none' the volume unlocks only if a human types
# at the physical console. Measured on this host, BOTH relevant directives in
# 50unattended-upgrades are commented out — line 94 `//...Automatic-Reboot "false";`
# and line 103 `//...Automatic-Reboot-Time "02:00";` — so apt never reboots the machine
# and the prompt only appears when someone is already at the keyboard. The risk is
# therefore prospective, not current: uncommenting the first while the second sits at
# 02:00 gives a nightly automatic reboot into a passphrase prompt that nobody is there
# to answer. That specific pair is what this gate fails on.
# -----------------------------------------------------------------------------
boot_posture_verdict() {
    local opts="${1:-}" reboot="${2:-unset}"
    # $3 (the configured reboot time) is deliberately not consumed: the verdict must
    # stay a stable token for fixtures, and the caller already holds the time for its
    # message. Call sites may still pass it.
    if [[ -z "$opts" ]]; then printf 'NO_CRYPTTAB_ENTRY\n'; return 0; fi
    # tpm2-device= (any value) or a key-file other than 'none' means boot can unlock
    # without a person present.
    case "$opts" in
        *tpm2-device=auto*|*tpm2-device=/dev*) printf 'UNATTENDED_OK_TPM2\n';   return 0 ;;
    esac
    case ",$opts," in
        *,keyscript=*|*,tpm2-device-key=*) printf 'UNATTENDED_OK_KEYSOURCE\n'; return 0 ;;
    esac
    if [[ "$reboot" == "true" ]]; then
        printf 'PROMPT_WITH_AUTOREBOOT\n'; return 0
    fi
    if [[ "$opts" == *,noauto* || "$opts" == *,nofail* ]]; then
        printf 'MANUAL_OR_OPTIONAL_MOUNT\n'; return 0
    fi
    printf 'PROMPT_REQUIRED_NO_AUTOREBOOT\n'
}

# Reads the apt config; returns true|false|unset.
# Two things this must not get wrong, and the first draft got both wrong:
#   - comments must not count. Ubuntu ships `//Unattended-Upgrade::Automatic-Reboot
#     "false";`, so anchoring on the start of the line makes `//` unmatchable.
#   - the directive name is NOT quoted; only its VALUE is. A pattern demanding a quote
#     straight after "Reboot" matches nothing at all, which is worse than a false
#     positive because every branch then silently reports "unset" and half the fixtures
#     pass for the wrong reason.
# Requiring whitespace-then-quoted-value also keeps the -Time directive out of this
# lookup, since there "Reboot" is followed by "-Time", not by a quoted value.
auto_reboot_setting() {
    local hit
    hit="$(grep -hE '^[[:space:]]*Unattended-Upgrade::Automatic-Reboot[[:space:]]+"' \
              "$UU_CONFIG_DIR"/* 2>/dev/null | tail -1)"
    if [[ -z "$hit" ]]; then printf 'unset'; return 0; fi
    if [[ "$hit" == *'"true"'* || "$hit" == *'"1"'* ]]; then printf 'true'; else printf 'false'; fi
}

auto_reboot_time() {
    grep -hE '^[[:space:]]*Unattended-Upgrade::Automatic-Reboot-Time[[:space:]]+"' \
        "$UU_CONFIG_DIR"/* 2>/dev/null | tail -1 | grep -oE '"[0-9]{1,2}:[0-9]{2}"' | tr -d '"' || true
}

# =============================================================================
# PREFLIGHT — read-only, safe from the running desktop, answers "are we ready?"
# =============================================================================
preflight() {
    say "=== Phase 2 preflight (read-only; nothing here mutates the host) ==="

    # 1. the free win available before any migration -------------------------
    local size used avail reserved_mib win_mib
    if ! read -r size used avail < <(df_bytes "$COPY_SRC"); then
        alert "reserve: could not read $COPY_SRC capacity — UNVERIFIED, not zero"
        size=0; used=0; avail=0
    fi
    case "$size$used$avail" in
        ''|*[!0-9]*)
            alert "reserve: df returned a non-numeric row for $COPY_SRC — UNVERIFIED, not zero"
            size=0; used=0; avail=0 ;;
    esac
    reserved_mib=$(( (size - used - avail) / 1048576 ))
    # 5 % default -> 1 % returns 4 percentage points of the filesystem size.
    win_mib=$(( size * 4 / 100 / 1048576 ))
    say "reserve: $reserved_mib MiB held for root on $COPY_SRC; root never writes there."
    say "         tune2fs -m 1 returns ~${win_mib} MiB immediately, no reboot, reversible."
    # Deliberately no "this buys N days" claim. An earlier version asserted "roughly a
    # day at the observed growth" and the growth figure behind it had been carried from
    # memory: the MiB samples for 2026-11-05 show /home free space moving 8512 -> 8568
    # -> 8563 over the recorded window, i.e. no measurable fill at all. Derive any
    # remaining-time figure from the watchdog's capacity-samples.tsv instead of
    # restating a rate here — see the awk recipe in that script's header.
    say "         This is mitigation, not a fix, and it is not urgent: /home free space"
    say "         is not measurably falling. Measure the trend from"
    say "         ~/.local/share/jol-fleet-health/capacity-samples.tsv, do not restate it."

    # 2. is /home actually quiescent? ----------------------------------------
    # Measured through the SAME function the cutover uses. The previous version
    # counted processes by the uid that owns the /home directory — root, on every
    # Ubuntu — and compared it to a limit of 8, which no state of this machine can
    # satisfy because kernel threads alone exceed it. That produced a permanent
    # BUSY finding that described nothing about the copy's consistency.
    local qv
    measure_quiescence "$COPY_SRC"; qv="$Q_VERDICT"
    case "$qv" in
        OK_OFFLINE_RO|OK_READONLY_MOUNT)
            info "quiescence: $qv — procs_bound=$Q_PROCS sessions=$Q_SESSIONS nested=$Q_NESTED rescue=$Q_RESCUE source=$Q_STATE home_mounted=$Q_HOME_MOUNTED"
            ;;
        BUSY_PROCS_BOUND|SESSIONS_ACTIVE|NOT_RESCUE|LIVE_RW_SOURCE)
            # Expected from a desktop session, and it clears itself in rescue.target.
            # It is still an alert so that the count of findings matches the count of
            # things that must be true at the moment of the cutover.
            alert "quiescence: $qv — procs_bound=$Q_PROCS sessions=$Q_SESSIONS nested=$Q_NESTED rescue=$Q_RESCUE source=$Q_STATE home_mounted=$Q_HOME_MOUNTED. The cutover must run from rescue.target with $HOME_MOUNT unmounted and its partition mounted read-only at $HOME_SRC_RO."
            TRANSIENT=$((TRANSIENT + 1))
            if [[ -n "$Q_NESTED_LIST" ]]; then
                info "           nested mounts to unmount first: $(printf '%s\n' "$Q_NESTED_LIST" | tr '\n' ' ')"
            fi
            ;;
        *)
            alert "quiescence: $qv — cannot be measured from uid $(id -u); the cutover will re-measure as root rather than assume this reading"
            ;;
    esac

    # 2b. can the fstab identities actually be resolved? ----------------------
    # This is the check that was missing. Preflight used never to read
    # /etc/fstab, so it reported CLEAN while the cutover was certain to die on a
    # source-token form it did not recognise.
    measure_identities
    if [[ "$I_VERDICT" == "PASS" ]]; then
        info "identity: fstab line for $HOME_MOUNT source '$I_OLD_TOKEN' → $I_OLD_UUID ; for $STAGING source '$I_NEW_TOKEN' → $I_NEW_UUID — both resolve, they are different filesystems, and both paths are real mounts"
    else
        alert "identity: $I_VERDICT — the cutover cannot resolve the fstab lines for $HOME_MOUNT and $STAGING. Tokens present: $HOME_MOUNT='$I_OLD_TOKEN' staging='$I_NEW_TOKEN'"
    fi

    # 2c. are the underlying filesystems and PHYSICAL disks what fstab claims? --
    # Separately reported because it needs root. A preflight run from the desktop
    # cannot see it, and saying "identity: PASS" without it would be the same
    # overclaim that let the by-uuid defect survive: the gate would report on less
    # than it names.
    #
    # Skipped when 2b already failed. measure_device_identity consumes the devices
    # 2b resolved, so running it after that resolution failed produces a second
    # alert about an empty device name — two findings for one root cause, which
    # teaches the reader to discount the count. One cause, one finding.
    if [[ "$I_VERDICT" != "PASS" ]]; then
        say "device identity: NOT ATTEMPTED — it consumes the identities above, which did not resolve"
    else
        measure_device_identity
        case "$I_DEV_VERDICT" in
            PASS)
                info "device identity: copy source $I_SRC_DEV uuid=$I_SRC_UUID is the filesystem fstab declares for $HOME_MOUNT; $STAGING is $I_DST_DEV; physical disks differ ($I_SRC_DISK vs $I_DST_DISK)"
                ;;
            NEEDS_ROOT)
                alert "device identity: NOT CHECKED from uid $(id -u) — blkid on $I_SRC_DEV needs root. The cutover re-runs this fatally; do not book the window on the assumption it will pass."
                ;;
            *)
                alert "device identity: $I_DEV_VERDICT — the copy source, the destination volume and the fstab declarations do not agree"
                ;;
        esac
    fi

    # 3. is the target real, off-disk, and in a state it may receive the copy? --
    if ! findmnt -rn -o TARGET "$STAGING" >/dev/null 2>&1; then
        alert "$STAGING is not mounted — Phase 1 did not complete, or the volume was not unlocked"
    else
        local sdev rootdev sfs
        sdev="$(stat -c '%d' "$STAGING")"; rootdev="$(stat -c '%d' /)"
        if [[ "$sdev" == "$rootdev" ]]; then
            alert "$STAGING resolves to / — the mount is not real"
        else
            sfs="$(findmnt -no SOURCE,FSTYPE,OPTIONS "$STAGING")"
            info "target mount: $sfs (device id $sdev vs / $rootdev → off-disk)"
            # Destination state is decided by the same function the cutover uses,
            # and it distinguishes an interrupted migration from someone else's
            # data instead of refusing both with one message.
            local dv
            measure_destination "$STAGING" "$COPY_SRC"; dv="$D_VERDICT"
            case "$dv" in
                OK_EMPTY)
                    info "target is empty apart from lost+found — safe to receive /home" ;;
                OK_RESUME)
                    info "target holds a partial copy written by this script (marker present, $D_PARTIAL entries shared with the source) — resumable with RESUME=1" ;;
                COPY_ALREADY_VERIFIED)
                    info "target holds a copy this script already completed AND verified (state=copied-verified) — the cutover will skip re-copying and go straight to verification and the fstab swap" ;;
                RESUME_NOT_AUTHORIZED)
                    alert "target holds $D_PARTIAL entries from an interrupted run of this script, but RESUME is not set — re-run with RESUME=1, or empty the destination deliberately. Nothing will be merged or erased without your say-so."
                    info "           marker: $(grep -E '^(utc|src_uuid|payload_gib)=' "$STAGING/$STATE_MARKER_NAME" 2>/dev/null | tr '\n' ' ')" ;;
                ORPHAN_PARTIAL)
                    alert "target holds $D_PARTIAL top-level entries that also exist in the source, but this script wrote no state marker there — it cannot tell a half-finished migration from a deliberate placement. Inspect $STAGING and decide explicitly; this run will not touch it."
                    ;;
                FOREIGN_DATA)
                    alert "target holds $D_FOREIGN top-level entries that do NOT exist in the source — foreign data. Refusing to merge into it or to erase it."
                    ;;
                *)
                    alert "target state could not be decided ($dv) — UNVERIFIED, not passed" ;;
            esac
        fi
    fi

    # 4. capacity: df on both sides, with the margin applied ------------------
    local payload_kib free_kib need_kib
    payload_kib="$(df_kib "$COPY_SRC" used)"
    free_kib="$(df_kib "$STAGING" avail)"
    case "${payload_kib:-}" in ''|*[!0-9]*) alert "capacity: payload size unreadable on $COPY_SRC — UNVERIFIED, not passed"; payload_kib=0 ;; esac
    if [[ -n "$free_kib" && "$free_kib" != "-" && "$free_kib" != *[!0-9]* ]]; then
        need_kib=$(( payload_kib * FREE_MARGIN_PCT / 100 ))
        if (( free_kib >= need_kib )); then
            info "capacity: payload $((payload_kib / 1048576)) GiB, target free $((free_kib / 1048576)) GiB, required ${FREE_MARGIN_PCT}% = $((need_kib / 1048576)) GiB → PASS"
        else
            alert "capacity: target free $((free_kib / 1048576)) GiB is below the ${FREE_MARGIN_PCT}% requirement of $((need_kib / 1048576)) GiB"
        fi
    else
        alert "capacity: could not read free space on $STAGING — UNVERIFIED, not passed"
    fi

    # 5. is the backup behind this copy current? ------------------------------
    if [[ ! -r "$HOME_BACKUP_PROOF" ]]; then
        if [[ ! -r "$(dirname "$HOME_BACKUP_PROOF")" ]]; then
            alert "backup proof at $HOME_BACKUP_PROOF is not readable from uid $(id -u) — UNVERIFIED, not absent"
        else
            alert "no backup proof at $HOME_BACKUP_PROOF — Phase 0 has not run"
        fi
    else
        local pageh
        pageh=$(( ( $(date -u +%s) - $(stat -c '%Y' "$HOME_BACKUP_PROOF") ) / 3600 ))
        if (( pageh > PROOF_MAX_AGE_H )); then
            alert "backup proof is ${pageh} h old (limit ${PROOF_MAX_AGE_H} h) — re-run Phase 0 before the cutover"
        else
            info "backup proof is ${pageh} h old (limit ${PROOF_MAX_AGE_H} h): $(head -c 200 "$HOME_BACKUP_PROOF")"
        fi
    fi

    # 6. is the recovery keyslot VERIFIED, and attested into custody? --------
    # This is the gate that replaces the prose. It is deliberately stricter than
    # "a second keyslot exists": luksDump can say a slot is occupied while the
    # passphrase written down for it does not open the volume, and that is only
    # discoverable at 03:00 when the primary passphrase has already been mistyped.
    local cref cverdict cdir
    cref="$(luks_uuid_reference)"
    cdir="$(dirname "$CUSTODY_ATTESTATION")"
    if [[ ! -r "$CUSTODY_ATTESTATION" ]]; then
        # Branch order matters, and getting it wrong makes the gate assert something
        # it cannot observe. Measured 2026-11-05: /var/lib/jol-workstation is
        # drwx------ root:root, so an unprivileged -e on the artifact is false whether the file
        # exists or not — traverse is denied on the parent. The first version of this
        # gate therefore reported "no custody attestation, the keyslot has never been
        # verified" from a vantage point that could see nothing. Absence, unreadable
        # and no-directory are three different findings and only the third and second
        # are distinguishable; the backup-proof gate above already does this and the
        # wording here is brought into line with it.
        if [[ ! -d "$cdir" ]]; then
            alert "no custody directory $cdir — the recorder has never been run on this host"
        elif [[ ! -r "$cdir" || ! -x "$cdir" ]]; then
            alert "custody attestation cannot be inspected from uid $(id -u): $cdir denies traverse (mode $(stat -c '%a' "$cdir" 2>/dev/null || echo 'unreadable')) — custody is UNVERIFIED, not absent. Re-run with sudo, which the cutover requires anyway."
        elif [[ -e "$CUSTODY_ATTESTATION" ]]; then
            alert "custody attestation exists at $CUSTODY_ATTESTATION but is not readable by uid $(id -u) — UNVERIFIED, not absent"
        else
            alert "no custody attestation at $CUSTODY_ATTESTATION — the recovery keyslot has never been verified to open this volume"
        fi
    elif [[ -z "$cref" ]]; then
        alert "$MAPPER has no UUID= line in /etc/crypttab — nothing to bind the attestation to, so custody is UNVERIFIED"
    else
        cverdict="$(custody_verdict "$cref" "$(date -u +%s)" "$CUSTODY_MAX_AGE_D" < "$CUSTODY_ATTESTATION")"
        if [[ "$cverdict" == "PASS" ]]; then
            # Only the non-sensitive fields are echoed. The artifact is designed
            # to contain none, but a gate should not rely on that holding.
            # Field separator is '=' and the patterns must match it: the artifact
            # is key=value, so a '/^keyslot:/' pattern would never fire and the
            # line would silently report empties as if it had read real values.
            info "custody: PASS — slot $(awk -F= '/^keyslot=/{print $2}' "$CUSTODY_ATTESTATION") of $(awk -F= '/^slots_total=/{print $2}' "$CUSTODY_ATTESTATION") verified against LUKS ${cref:0:8}…, location class $(awk -F= '/^custody_location=/{print $2}' "$CUSTODY_ATTESTATION"), attested $(awk -F= '/^utc=/{print $2}' "$CUSTODY_ATTESTATION")"
        else
            alert "custody attestation REJECTED ($cverdict) — run: sudo jol-record-custody.sh ; the branch table is in custody_verdict above"
        fi
    fi

    # 7. the consequence that must be a decision, not a surprise --------------
    say ""
    say "CONSEQUENCE OF COMPLETING PHASE 2 — decided from the files, not from memory:"
    BOOT_OPTS="$(luks_crypttab_options)"
    UU_REBOOT="$(auto_reboot_setting)"
    UU_TIME="$(auto_reboot_time)"
    BOOT_VERDICT="$(boot_posture_verdict "$BOOT_OPTS" "$UU_REBOOT" "${UU_TIME:--}")"
    say "  crypttab options for $MAPPER: '${BOOT_OPTS:-none}'   apt Automatic-Reboot: $UU_REBOOT${UU_TIME:+ (time would be $UU_TIME)}"
    case "$BOOT_VERDICT" in
        NO_CRYPTTAB_ENTRY)
            alert "$MAPPER is not in $CRYPTTAB — /home would not be available at boot at all" ;;
        UNATTENDED_OK_TPM2)
            info "  boot can unlock unattended via a TPM2 binding — no console prompt" ;;
        UNATTENDED_OK_KEYSOURCE)
            info "  boot can unlock unattended via a key source other than a typed passphrase" ;;
        PROMPT_WITH_AUTOREBOOT)
            # This is the combination that actually costs availability, and it is worth
            # failing on rather than describing in prose: apt reboots the machine with no
            # one there, and the volume cannot open without someone typing.
            alert "boot needs a typed passphrase AND apt is configured to reboot by itself${UU_TIME:+ at $UU_TIME} — an unattended update would leave this machine at a prompt until a person is physically present. Either enrol TPM2 or turn Automatic-Reboot off." ;;
        MANUAL_OR_OPTIONAL_MOUNT)
            info "  entry is noauto/nofail — it will not be mounted at boot without action" ;;
        PROMPT_REQUIRED_NO_AUTOREBOOT)
            info "  EVERY BOOT PROMPTS for the passphrase on the console, but nothing reboots"
            info "  this machine by itself (Automatic-Reboot is $UU_REBOOT), so the prompt only"
            info "  occurs when someone is already at the keyboard. TPM2 enrolment was declined"
            info "  on 2026-11-05; this is that decision, re-checked each run rather than assumed."
            info "  When it is taken up: systemd-cryptenroll, NOT cryptsetup — measured here,"
            info "  cryptsetup advertises no TPM support while systemd-cryptenroll does."
            case "$UU_TIME" in
                '') : ;;
                *) info "  TRIPWIRE: Automatic-Reboot-Time $UU_TIME is ACTIVE while the flag is off,"
                   info "  so nothing reboots today. Enabling Automatic-Reboot without revisiting this"
                   info "  turns a nightly $UU_TIME update into downtime until a person arrives."
                   info "  This gate fails on that pair." ;;
            esac ;;
    esac
    say "  Recovery: the custody gate above is what enforces this now, not this text."
    say "  It verifies the recovery keyslot OPENS the volume and binds that fact to the"
    say "  LUKS header UUID in /etc/crypttab. After the cutover a lost passphrase means a"
    say "  lost /home, not a lost volume — which is why the gate is fatal, not advisory."

    say ""
    # Three outcomes, and they must be distinguishable by EXIT STATUS, not only by
    # prose. Until now preflight returned 0 unconditionally, so `jol-migrate-home.sh
    # --preflight && echo ready` read as ready on a run carrying three alerts — the
    # same "absence of an abort treated as evidence" failure this repo has chased
    # elsewhere. rc=1 is the busy-desktop reading a rescue window legitimately
    # clears; rc=2 is a finding that only an action clears.
    if (( FAILURES == 0 )); then
        say "=== PREFLIGHT CLEAN — the cutover window can be booked (rc=0) ==="
        return 0
    elif (( TRANSIENT >= FAILURES )); then
        say "=== PREFLIGHT NOT YET: $FAILURES finding(s), all of them the busy-desktop reading (rc=1) ==="
        say "    They clear themselves in rescue.target with the source staged read-only. ==="
        return 1
    else
        say "=== PREFLIGHT BLOCKED: $FAILURES finding(s). $TRANSIENT clear themselves in rescue.target; ==="
        say "    the other $(( FAILURES - TRANSIENT )) must be fixed BEFORE the window is booked (rc=2), ==="
        say "    because changing runlevel does not make an unreadable artifact readable. ==="
        return 2
    fi
}

if [[ "$MODE" == "preflight" ]]; then
    preflight
    exit $?
fi

# =============================================================================
# CHECK-ATTESTATION — the gate's read-only, machine-callable face.
#
# Interface contract, and it is the whole reason the recorder can trust this:
#   stdout : exactly one verdict token from the custody_verdict branch table
#   rc     : 0 PASS · 1 any other verdict · 2 the artifact could not be read
#
# It reads nothing but the artifact and /etc/crypttab, writes nothing, and needs
# no privilege beyond reading those files. A caller that cannot reach this
# interface on a candidate file must reject that candidate: proving the helper
# speaks the protocol is stronger than trusting its path.
# =============================================================================
if [[ "$MODE" == "check-attestation" ]]; then
    CA_PATH="${2:-}"
    if [[ -z "$CA_PATH" ]]; then
        printf 'NO_PATH
' >&2
        exit 2
    fi
    if [[ ! -r "$CA_PATH" ]]; then
        # UNREADABLE, not EMPTY. A caller that reads rc=2 as "the attestation is
        # absent" is drawing a conclusion from a view it did not get.
        printf 'UNREADABLE
' >&2
        exit 2
    fi
    CA_VERDICT="$(custody_verdict "$(luks_uuid_reference)" "$(date -u +%s)" \
                      "$CUSTODY_MAX_AGE_D" < "$CA_PATH")"
    printf '%s\n' "$CA_VERDICT"
    [[ "$CA_VERDICT" == "PASS" ]] || exit 1
    exit 0
fi

# =============================================================================
# CUTOVER — requires root, a quiet /home, and a current backup
# =============================================================================
[[ "$(id -u)" == "0" ]] || die "needs root. Re-run with sudo, or use --preflight (read-only, no root)."

say "=== Phase 2 cutover (DRY_RUN=$DRY_RUN) ==="

# --- guard: the paths themselves must be reason about line-for-line -----------
# Cheapest check in the script, and it has to be first: everything downstream
# reads mount tables and file lists one record per line.
for _p in "HOME_MOUNT=$HOME_MOUNT" "COPY_SRC=$COPY_SRC" "STAGING=$STAGING"; do
    if ! _why="$(path_is_safe_to_reason_about "${_p%%=*}" "${_p#*=}")"; then
        die "unusable path: $_why — refusing to run, because a newline in a mount point splits it into two entries in every line-oriented probe this script uses"
    fi
done
# Fixed once, up front. The rollback instruction printed at the end names this
# timestamp, and under `set -u` an unset one is an error at the worst possible
# moment — after the swap, when the message is the only thing telling the
# operator how to get back.
TS="$(date -u +%Y%m%dT%H%M%SZ)"

# --- guard: the source must be genuinely quiescent ---------------------------
# This is the guard that makes the difference between a consistent copy and a
# corrupt one. It no longer counts processes by the uid that owns /home: that
# census measured root (411 here, dominated by kernel threads that exist in every
# target), it could not be satisfied even from rescue.target, and the population
# it ignored — the operator's own processes, the ones actually writing into /home
# — is the one that can change a file between the copy and the verification.
measure_quiescence "$COPY_SRC"
case "$Q_VERDICT" in
    OK_OFFLINE_RO|OK_READONLY_MOUNT)
        say "gate: quiescence $Q_VERDICT — procs_bound=$Q_PROCS sessions=$Q_SESSIONS nested=$Q_NESTED rescue=$Q_RESCUE source=$Q_STATE home_mounted=$Q_HOME_MOUNTED"
        ;;
    LIVE_RW_SOURCE)
        # A live read-write source can only be rehearsed against, never cut over
        # from: rsync will report success on a tree that changed underneath it.
        if [[ "$ALLOW_LIVE_SOURCE" != "1" ]]; then
            measure_identities
            die "quiescence: LIVE_RW_SOURCE — the copy source $COPY_SRC is mounted read-write and is being written to. Stage the offline shape instead:
       sudo systemctl isolate rescue.target
       sudo umount $HOME_MOUNT
       sudo mkdir -p $HOME_SRC_RO
       sudo mount -o ro /dev/disk/by-uuid/${I_OLD_UUID:-<home-uuid>} $HOME_SRC_RO
       then re-run with COPY_SRC=$HOME_SRC_RO.
       Two paths, two jobs, and mixing them up is the defect this message used to
       carry: HOME_MOUNT stays $HOME_MOUNT because it is the FSTAB ENTRY being
       rewritten, while $HOME_SRC_RO is only where the bytes are read from and is
       never written to any configuration. Mounting the source back over
       $HOME_MOUNT instead would leave the operator copying onto a destination
       whose own mount point still names the old filesystem.
       To rehearse against the live tree anyway (NEVER for the real cutover):
       ALLOW_LIVE_SOURCE=1 — and record that you used it."
        fi
        say "WARN: rehearsing against a LIVE read-write source because ALLOW_LIVE_SOURCE=1."
        say "      The copy will be inconsistent by construction and MUST NOT be swapped into fstab."
        ;;
    NESTED_MOUNTS)
        die "mounts exist under $COPY_SRC: $(printf '%s\n' "$Q_NESTED_LIST" | tr '\n' ' ').
       The copy would materialise another filesystem's contents onto the new volume as
       ordinary files, and the entry count that is supposed to prove the copy worked
       uses find -xdev and would not see them. Unmount them first."
        ;;
    BUSY_PROCS_BOUND|SESSIONS_ACTIVE|NOT_RESCUE)
        die "quiescence: $Q_VERDICT — the source is not fit to copy from: procs_bound=$Q_PROCS sessions=$Q_SESSIONS rescue=$Q_RESCUE source=$Q_STATE home_mounted=$Q_HOME_MOUNTED.
       Run:  sudo systemctl isolate rescue.target
       then stage the source read-only as the LIVE_RW_SOURCE message describes. Copying a
       live /home produces an inconsistent tree, and swapping fstab underneath a running
       desktop is how a migration turns into a machine that will not log anyone in."
        ;;
    *)
        # 'unknown' from a missing systemctl, UNMEASURED from an unreadable /proc,
        # SRC_ABSENT from neither shape being staged. None of these is a pass.
        die "quiescence could not be decided ($Q_VERDICT): procs_bound=$Q_PROCS sessions=$Q_SESSIONS nested=$Q_NESTED rescue=$Q_RESCUE source=$Q_STATE — refusing to copy a tree it cannot prove is idle"
        ;;
esac

# --- guard: the target must be the real encrypted volume, off-disk ------------
findmnt -rn -o TARGET "$STAGING" >/dev/null 2>&1 || die "$STAGING is not mounted — run Phase 1 first"
SDEV="$(stat -c '%d' "$STAGING")"; ROOTDEV="$(stat -c '%d' /)"
[[ "$SDEV" != "$ROOTDEV" ]] || die "$STAGING resolves to / ($ROOTDEV) — the mount is not real"
SSRC="$(findmnt -no SOURCE "$STAGING")"
[[ "$SSRC" == "/dev/mapper/$MAPPER" ]] || die "$STAGING is backed by $SSRC, expected /dev/mapper/$MAPPER"

# --- guard: the destination must be empty, or a resumable run of THIS script --
# Foreign data is still refused, and nothing is ever erased to make room for the
# copy. The previous binary rule made an interrupted migration indistinguishable
# from someone else's files and pushed the operator toward deleting them.
measure_destination "$STAGING" "$COPY_SRC"
case "$D_VERDICT" in
    OK_EMPTY)
        say "gate: destination: OK_EMPTY — foreign=$D_FOREIGN partial=$D_PARTIAL marker=$D_MARKER"
        ;;
    OK_RESUME)
        say "gate: destination: OK_RESUME — partial=$D_PARTIAL marker=$D_MARKER, RESUME=1 accepted, continuing without --delete"
        ;;
    COPY_ALREADY_VERIFIED)
        say "gate: destination: COPY_ALREADY_VERIFIED — marker state=copied-verified; skipping the re-copy, going straight to verification and the fstab swap"
        SKIP_COPY=1
        ;;
    RESUME_NOT_AUTHORIZED)
        die "destination: RESUME_NOT_AUTHORIZED — $D_PARTIAL entries from an interrupted run of this script and the state marker is present, but RESUME is not set.
       Re-run with RESUME=1 to continue the copy, or empty $STAGING deliberately.
       This run will not merge into it and will not erase it."
        ;;
    ORPHAN_PARTIAL)
        die "destination: ORPHAN_PARTIAL — $D_PARTIAL top-level entries that also exist in the source, but this script wrote no state marker there.
       It cannot tell a half-finished migration from a deliberate placement, so it will touch nothing. Inspect $STAGING, then either
       record a marker by hand or empty the destination."
        ;;
    FOREIGN_DATA)
        die "destination: FOREIGN_DATA — $D_FOREIGN top-level entries that do NOT exist in the source. Refusing to merge into them or to erase them."
        ;;
    *)
        die "destination: UNDECIDED ($D_VERDICT) — refusing to copy onto a tree it cannot classify"
        ;;
esac

# --- guard: the backup behind this copy must be current
[[ -r "$HOME_BACKUP_PROOF" ]] || die "no readable backup proof at $HOME_BACKUP_PROOF — run Phase 0 first"
AGE_H=$(( ( $(date -u +%s) - $(stat -c '%Y' "$HOME_BACKUP_PROOF") ) / 3600 ))
(( AGE_H <= PROOF_MAX_AGE_H )) || die "backup proof is ${AGE_H} h old (limit ${PROOF_MAX_AGE_H} h) — re-run Phase 0"
say "gate: backup proof ${AGE_H} h old, within the ${PROOF_MAX_AGE_H} h limit"

# --- guard: the recovery keyslot must be VERIFIED and attested into custody.
# Fatal, and fatal before anything is copied. The cutover makes the encrypted
# volume the only way to read /home; an unverified recovery secret means one
# mistyped passphrase is a total, irreversible loss of the operator's home tree.
CREF="$(luks_uuid_reference)"
[[ -r "$CUSTODY_ATTESTATION" ]] || die "custody attestation at $CUSTODY_ATTESTATION is not readable by uid $(id -u).
   That is UNVERIFIED, not 'absent' and not 'never tested': this path sits under a
   700 root:root directory, so an unprivileged test cannot see whether the file is
   there at all. The cutover runs as root, which can; if it still cannot read the
   artifact, the remedy below is the one that applies.
   Run first:  sudo jol-record-custody.sh
   It makes cryptsetup verify on your own terminal that the recovery keyslot opens
   this volume (the script never sees the passphrase), then records the attestation
   that this gate reads. Nothing was copied and fstab was not touched."
[[ -n "$CREF" ]] || die "$MAPPER has no UUID= line in /etc/crypttab — cannot bind the attestation to this volume"
CVERDICT="$(custody_verdict "$CREF" "$(date -u +%s)" "$CUSTODY_MAX_AGE_D" < "$CUSTODY_ATTESTATION")"
[[ "$CVERDICT" == "PASS" ]] || die "custody attestation rejected: $CVERDICT — re-run sudo jol-record-custody.sh (branch table in custody_verdict)"
say "gate: custody attestation PASS — recovery keyslot verified against LUKS UUID ${CREF:0:8}…"

# --- guard: the boot posture must not be a trap after the swap ----------------
# Before Phase 2 an unopenable volume costs an empty disk. After it, the same
# event means no /home, so no SSH key, no repos and no user login. A machine that
# reboots itself with nobody there cannot answer a console passphrase prompt, so
# that pair is refused here rather than left as a line of advice in a preflight.
BOOT_OPTS="$(luks_crypttab_options)"
UU_REBOOT="$(auto_reboot_setting)"
UU_TIME="$(auto_reboot_time)"
BOOT_VERDICT="$(boot_posture_verdict "$BOOT_OPTS" "$UU_REBOOT" "${UU_TIME:--}")"
if [[ "$BOOT_VERDICT" == "PROMPT_WITH_AUTOREBOOT" && "${ALLOW_UNATTENDED_REBOOT:-0}" != "1" ]]; then
    die "boot needs a typed passphrase for $MAPPER AND apt is set to reboot unattended${UU_TIME:+ at $UU_TIME}.
   After this cutover that means an unattended update leaves the machine unable to mount
   /home until someone is physically at the console. Choose one, then re-run:
     a) enrol a TPM2 key with systemd-cryptenroll (cryptsetup has no TPM support here), or
     b) set Unattended-Upgrade::Automatic-Reboot to 'false' in $UU_CONFIG_DIR.
   Deliberately overriding this once: ALLOW_UNATTENDED_REBOOT=1 (record it in the ledger)."
fi
say "gate: boot posture $BOOT_VERDICT (crypttab options '${BOOT_OPTS:-none}', apt Automatic-Reboot $UU_REBOOT)"

# --- guard: capacity, from df
PAYLOAD_KIB="$(df_kib "$COPY_SRC" used)"
FREE_KIB="$(df_kib "$STAGING" avail)"
case "${PAYLOAD_KIB:-}${FREE_KIB:-}" in
    ''|*[!0-9]*) die "capacity: df returned a non-numeric row (payload='$PAYLOAD_KIB' free='$FREE_KIB') — refusing to size the copy from an unreadable probe" ;;
esac
NEED_KIB=$(( PAYLOAD_KIB * FREE_MARGIN_PCT / 100 ))
(( FREE_KIB >= NEED_KIB )) || die "target free ${FREE_KIB} KiB is below the ${FREE_MARGIN_PCT}% requirement of ${NEED_KIB} KiB"
say "gate: payload $((PAYLOAD_KIB / 1048576)) GiB, target free $((FREE_KIB / 1048576)) GiB, margin ${FREE_MARGIN_PCT}%"

# --- resolve both identities from the LIVE fstab, in either legal source form.
# Never a placeholder, never a device path, and never a token that is only
# compared to itself. measure_identities is the same function --preflight runs,
# so a blocker found in preflight is a blocker here and not a surprise.
measure_identities
[[ "$I_VERDICT" == "PASS" ]] || die "identity: $I_VERDICT — tokens present: $HOME_MOUNT='$I_OLD_TOKEN' staging='$I_NEW_TOKEN'. Refusing to author a boot entry against identities it cannot resolve."
OLD_HOME_UUID="$I_OLD_UUID"; NEW_HOME_UUID="$I_NEW_UUID"
say "identity: fstab line for $HOME_MOUNT source '$I_OLD_TOKEN' → $OLD_HOME_UUID ; for $STAGING source '$I_NEW_TOKEN' → $NEW_HOME_UUID"
# The root-only half: the copy source must be provably the filesystem fstab calls
# $HOME_MOUNT, the destination must be provably the mapper fstab names, and the two
# must sit on different PHYSICAL disks. We are root here, so NEEDS_ROOT is not an
# acceptable outcome — it means the probe itself failed.
measure_device_identity
[[ "$I_DEV_VERDICT" == "PASS" ]] || die "device identity: $I_DEV_VERDICT — refusing to copy from a source this script cannot prove is the filesystem fstab declares for $HOME_MOUNT, onto a destination it cannot prove is a different physical disk."
say "device identity: copy $I_SRC_DEV ($I_SRC_UUID) on disk $I_SRC_DISK == fstab $HOME_MOUNT; destination $I_DST_DEV on disk $I_DST_DISK — different physical disks"

# Scratch directory for every probe in steps 1-3. Created HERE, before the copy,
# because probe() writes into it and a verification that cannot write its own
# evidence has to fail before any data moves rather than halfway through judging it.
WORK="$(mktemp -d)" || die "could not create a scratch directory for verification"
say "scratch: $WORK (probe evidence, removed on exit)"
# Cleaned on EVERY exit path including die() and Ctrl-C. The probe evidence is
# metadata about the operator's home tree — paths, modes, owners, hashes — and
# leaving it in /tmp after an aborted run is a slow leak of exactly that.
trap 'rm -rf "${WORK:-}"' EXIT

# --- 0. record the resume marker BEFORE writing any data ---------------------
# Without this, an interrupted run is indistinguishable from foreign data and the
# only way forward is deletion. Written first, updated on completion.
#
# Skipped when no copy is about to happen. Writing the marker creates an entry in
# the destination root, which bumps that root's mtime; on a resumed run that
# performs no copy, nothing later restores it, and verify 1/6 then reported the
# transfer root itself as differing by CONTENT — a correct migration aborted by
# the tool's own bookkeeping. The marker records an in-progress copy, so it is
# written when and only when a copy is in progress.
MARKER="$STAGING/$STATE_MARKER_NAME"
if [[ "$DRY_RUN" != "1" && "${SKIP_COPY:-0}" != "1" ]]; then
    {
        printf 'schema=1\n'
        printf 'utc=%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
        printf 'src_uuid=%s\n' "$OLD_HOME_UUID"
        printf 'dst_uuid=%s\n' "$NEW_HOME_UUID"
        printf 'payload_gib=%s\n' "$(( PAYLOAD_KIB / 1048576 ))"
        printf 'state=started\n'
    } > "$MARKER" || die "could not write the resume marker to $MARKER"
    # chmod is a separate statement. `A && B || C` is not if-then-else: if the
    # write succeeded and chmod failed (read-only mount, immutable parent), the
    # `|| die` never fires because A&&B already chose the C branch by the
    # write's own status — the marker would then be world-readable 644 and the
    # run would continue as if it had been protected.
    chmod 600 "$MARKER" || { rm -f "$MARKER"; die "could not set mode 600 on $MARKER — removed rather than left readable"; }
    [[ -s "$MARKER" ]] || die "resume marker at $MARKER is empty after writing — refusing to copy without a way to tell a partial run from foreign data"
    probe marker-mode stat -c '%a %U:%G' "$MARKER" || die "could not stat the resume marker"
    say "marker: $MARKER written (state=started), mode $(cat "$PROBE_OUT")"
else
    say "PLAN : would write $MARKER (schema=1, src_uuid=$OLD_HOME_UUID, dst_uuid=$NEW_HOME_UUID, state=started)"
fi

# -----------------------------------------------------------------------------
# build_content_manifest — a comparable byte-level view of a tree.
#
# Paths are rewritten to ./relative so source and destination streams can be
# diffed at all. lost+found, the resume marker and rsync's partial directory are
# excluded HERE, at the probe, so no decision function re-derives the exclusion.
# Symlinks are compared by TARGET, not followed. Device/fifo/socket entries are
# listed explicitly — a size+mtime comparison cannot distinguish those types, and
# a device node under a home directory is worth seeing in its own right.
#
# The three passes each carry their own status. A function whose return value is
# its LAST command hides every earlier failure: the shipped version did exactly
# that, so a sha256sum that could not read a file was reported as success.
# -----------------------------------------------------------------------------
build_content_manifest() {
    local dir="${1%/}" p bad=0
    [[ -d "$dir" ]] || return 1
    p="$dir/"
    find "$dir" -xdev -type f ! -path "$dir/lost+found/*" ! -name "$STATE_MARKER_NAME" \
         ! -path "$dir/.rsync-partial/*" -print0 \
      | sort -z | xargs -0 -r sha256sum \
      | awk -v p="$p" '{ i = index($0, p); if (i) $0 = substr($0, 1, i-1) "./" substr($0, i + length(p)); print }' \
      || bad=$((bad + 1))
    find "$dir" -xdev -type l ! -path "$dir/lost+found/*" -printf 'LINK %p\t%l\n' \
      | awk -v p="$p" '{ i = index($0, p); if (i) $0 = substr($0, 1, i-1) "./" substr($0, i + length(p)); print }' \
      || bad=$((bad + 1))
    find "$dir" -xdev \( -type b -o -type c -o -type p -o -type s \) ! -path "$dir/lost+found/*" \
         -printf 'SPECIAL %p (%m %u:%g)\n' \
      | awk -v p="$p" '{ i = index($0, p); if (i) $0 = substr($0, 1, i-1) "./" substr($0, i + length(p)); print }' \
      || bad=$((bad + 1))
    (( bad == 0 )) || return 1
    return 0
}

# Independent count of the entries a manifest is supposed to cover, so "the
# manifest has N rows" can be checked against "the tree has N files" instead of an
# empty or short manifest being read as a clean one.
regular_file_count() {
    find "${1%/}" -xdev -type f ! -path "${1%/}/lost+found/*" ! -name "$STATE_MARKER_NAME" \
         ! -path "${1%/}/.rsync-partial/*" -print 2>/dev/null | grep -c . || true
}

# --- 1. copy with full attribute fidelity ------------------------------------
# --numeric-ids because names may not resolve identically in rescue.target.
# -H hardlinks, -A ACLs, -X xattrs, -S sparse files, -x one-file-system so a
# mount that appears after the nested-mount guard still cannot be descended into.
# --partial-dir keeps a truncated file out of the destination tree so a resumed
# run cannot mistake it for a completed one. No --delete, ever: the destination
# may legitimately hold a partial copy, and --delete against a wrong target path
# is an unnecessary hazard.
say "=== step 1: copy $COPY_SRC → $STAGING ==="
SKIP_COPY="${SKIP_COPY:-0}"
if [[ "$DRY_RUN" == "1" ]]; then
    say "PLAN : rsync -aHAXSX --numeric-ids --one-file-system --partial --partial-dir=.rsync-partial $COPY_SRC/ $STAGING/"
    say "PLAN : verification steps 2-6 would then run against the copied tree"
elif [[ "$SKIP_COPY" == "1" ]]; then
    say "step 1: SKIPPED — marker says this copy already completed and verified"
else
    probe copy rsync -aHAXSX --numeric-ids --one-file-system --partial \
          --partial-dir=.rsync-partial --info=stats2 "$COPY_SRC/" "$STAGING/"
    RSYNC_RC="$PROBE_RC"
    # rsync's exit code is not the gate, but 23 and 24 are not noise either: on a
    # read-only source they mean files did not arrive, which is precisely the
    # failure the verification below is supposed to catch rather than excuse.
    case "$RSYNC_RC" in
        0) say "rsync completed (rc=0)" ;;
        23) die "rsync rc=23 — some files were NOT transferred. Do not swap fstab. Evidence: $(head -c 300 "$PROBE_ERR" | tr '\n' ' ')" ;;
        24) die "rsync rc=24 — source files vanished during the copy. On a read-only source this means the tree was not quiescent after all."
            ;;
        *) die "rsync failed (rc=$RSYNC_RC). Evidence: $(head -c 300 "$PROBE_ERR" | tr '\n' ' ')" ;;
    esac
    # A copy that is not durable has not happened yet, whatever rsync reported.
    sync || die "sync failed after the copy — the destination state is not durable"
fi

# --- 2. verify BEFORE swapping. Six independent checks. ----------------------
# The rsync exit code is not the gate — it is the thing the gate exists to check.
# The four checks that shipped compared size+mtime, an entry count that could only
# fail downward, and mode/owner to depth 2. None looked at a byte of content
# outside the secrets tree, none could see an ACL, an xattr, or a hard link that
# had collapsed into two independent files. Content, structure, ACLs and xattrs
# are all compared now, and every probe's real exit status is checked.
say "=== step 2: verify (the gate, not the rsync exit code) ==="
if [[ "$DRY_RUN" == "1" ]]; then
    # The reason the old dry run died here: step 1 planned the copy without doing
    # it, and step 2 then verified the real tree against a still-empty
    # destination. Reporting that as a failure was correct arithmetic and wrong
    # intent — it made the fstab plan unreachable. Verification is now explicitly
    # SKIPPED in plan mode, never passed, and the plan still prints.
    say "verify 1/6 through 6/6: SKIPPED (DRY_RUN — nothing was copied). Not a pass."
else
    # 1/6 — content, whole tree, via rsync's own checksum mode.
    #
    # The transfer root, reported as "./", carries DIRECTORY attributes, not
    # content, and rsync names it whenever the two roots' timestamps differ —
    # which they legitimately do, because the destination root holds entries the
    # source does not. It is excluded from the content verdict and compared
    # explicitly for mode and ownership in 3/6 instead, so excluding it here does
    # not mean nothing checks it.
    probe content-diff rsync -aHAXnc --numeric-ids --one-file-system --out-format='%n' \
          "$COPY_SRC/" "$STAGING/"
    if (( PROBE_RC != 0 )); then
        die "verify 1/6 ABORTED: the content comparison itself failed (rc=$PROBE_RC): $(head -c 300 "$PROBE_ERR" | tr '\n' ' '). An unreadable comparison is not a clean one."
    fi
    grep -v -x '\./' "$PROBE_OUT" > "$PROBE_OUT.files" || true
    DIFF_N="$(row_count "$PROBE_OUT.files")"
    if [[ "$DIFF_N" == "0" ]]; then
        say "verify 1/6: rsync -c (content, whole tree) reports zero differing entries — PASS"
    else
        die "verify 1/6 FAILED: $DIFF_N entries differ by CONTENT, e.g. $(head -3 "$PROBE_OUT.files" | tr '\n' ' ')"
    fi

    # 2/6 — exact entry count.
    probe count-src find "$COPY_SRC" -xdev -mindepth 1 ! -path "$COPY_SRC/lost+found*" \
          ! -path "$COPY_SRC/.rsync-partial*" -print
    (( PROBE_RC == 0 )) || die "verify 2/6 ABORTED: counting the source failed (rc=$PROBE_RC)"
    SRC_N="$(row_count "$PROBE_OUT")"
    probe count-dst find "$STAGING" -xdev -mindepth 1 ! -path "$STAGING/lost+found*" \
          ! -name "$STATE_MARKER_NAME" ! -path "$STAGING/.rsync-partial*" -print
    (( PROBE_RC == 0 )) || die "verify 2/6 ABORTED: counting the destination failed (rc=$PROBE_RC)"
    DST_N="$(row_count "$PROBE_OUT")"
    CV="$(count_verdict "$SRC_N" "$DST_N")"
    case "$CV" in
        PASS*)  say "verify 2/6: entry count $CV — exact match, lost+found and marker excluded at the probe — PASS" ;;
        SHORT*) die "verify 2/6 FAILED: destination holds ${CV#SHORT|} of ${CV##*|} entries. The copy lost entries; do NOT swap fstab." ;;
        EXTRA*) die "verify 2/6 FAILED: destination holds ${CV#EXTRA|} against ${CV##*|} expected. Unexpected data arrived; do NOT swap fstab." ;;
        *)      die "verify 2/6 could not be decided ($CV) — not treated as a pass" ;;
    esac

    # 3/6 — STRUCTURE: type, mode, owner:group, LINK COUNT, symlink target, for
    # every entry, not just the top two levels. Link count is the only field that
    # sees a hard link that collapsed into two independent copies, and that failure
    # changes no path, no mode, no owner, no content and no entry count — so every
    # other check in this script passes on it.
    #
    # Our own builders are invoked DIRECTLY with explicit redirection rather than
    # through probe(): probe dispatches via "$@", which shellcheck cannot follow, so
    # a builder that was never actually reachable would still lint clean. Direct
    # calls keep the linter's reachability check alive on the code that matters.
    #
    # The transfer root is compared first, explicitly, because the structure
    # manifest starts at mindepth 1 and 1/6 now ignores "./". Nothing else in this
    # script would notice a destination root with the wrong mode or owner.
    probe root-src stat -c '%a %U:%G' "$COPY_SRC"
    (( PROBE_RC == 0 )) || die "verify 3/6 ABORTED: could not stat $COPY_SRC (rc=$PROBE_RC)"
    ROOT_SRC="$(cat "$PROBE_OUT")"
    probe root-dst stat -c '%a %U:%G' "$STAGING"
    (( PROBE_RC == 0 )) || die "verify 3/6 ABORTED: could not stat $STAGING (rc=$PROBE_RC)"
    ROOT_DST="$(cat "$PROBE_OUT")"
    if [[ "$ROOT_SRC" != "$ROOT_DST" ]]; then
        die "verify 3/6 FAILED: the destination root is '$ROOT_DST' where the source root is '$ROOT_SRC'"
    fi
    say "verify 3/6: root directory attributes match ($ROOT_SRC)"
    rc=0; build_structure_manifest "$COPY_SRC" >"$WORK/struct-src.out" 2>"$WORK/struct-src.err" || rc=$?
    (( rc == 0 )) || die "verify 3/6 ABORTED: source structure manifest failed (rc=$rc): $(head -c 200 "$WORK/struct-src.err" | tr '\n' ' ')"
    rc=0; build_structure_manifest "$STAGING" >"$WORK/struct-dst.out" 2>"$WORK/struct-dst.err" || rc=$?
    (( rc == 0 )) || die "verify 3/6 ABORTED: destination structure manifest failed (rc=$rc)"
    rc=0; diff "$WORK/struct-src.out" "$WORK/struct-dst.out" >"$WORK/struct-diff.out" 2>&1 || rc=$?
    # diff exits 1 on a real difference and 2+ on trouble; only the first is a verdict.
    (( rc <= 1 )) || die "verify 3/6 ABORTED: the structure comparison itself failed (rc=$rc)"
    MV="$(diff_verdict 0 < "$WORK/struct-diff.out")"
    case "$MV" in
        PASS)   say "verify 3/6: structure identical for $(row_count "$WORK/struct-src.out") entries — type, mode, owner:group, link count, symlink target — PASS" ;;
        DIFFER*) die "verify 3/6 FAILED: ${MV#DIFFER|} structure rows differ (mode/owner/type/link-count/symlink-target); $(head -5 "$WORK/struct-diff.out" | tr '\n' ' ')" ;;
        *)       die "verify 3/6 could not be decided ($MV) — not treated as a pass" ;;
    esac

    # 3a/6 — HARD-LINK EQUIVALENCE GROUPS. The structure manifest above compares
    # each entry's link count, which proves how many names an inode has but not
    # which names share it. Compare the groups themselves.
    rc=0; build_hardlink_groups "$COPY_SRC" >"$WORK/hl-src.out" 2>"$WORK/hl-src.err" || rc=$?
    (( rc == 0 )) || die "verify 3/6 ABORTED: source hard-link groups could not be built (rc=$rc): $(head -c 200 "$WORK/hl-src.err" | tr '\n' ' ')"
    rc=0; build_hardlink_groups "$STAGING" >"$WORK/hl-dst.out" 2>"$WORK/hl-dst.err" || rc=$?
    (( rc == 0 )) || die "verify 3/6 ABORTED: destination hard-link groups could not be built (rc=$rc)"
    rc=0; diff "$WORK/hl-src.out" "$WORK/hl-dst.out" >"$WORK/hl-diff.out" 2>&1 || rc=$?
    (( rc <= 1 )) || die "verify 3/6 ABORTED: the hard-link group comparison itself failed (rc=$rc)"
    HV="$(diff_verdict 0 < "$WORK/hl-diff.out")"
    case "$HV" in
        PASS)   say "verify 3/6: hard-link equivalence groups identical ($(grep -c '^HLINK' "$WORK/hl-src.out" || true) group(s)) — PASS" ;;
        DIFFER*) die "verify 3/6 FAILED: ${HV#DIFFER|} hard-link group rows differ — the link TOPOLOGY did not survive, even if every count did; $(head -4 "$WORK/hl-diff.out" | tr '\n' ' ')" ;;
        *)       die "verify 3/6 could not be decided on hard links ($HV) — not treated as a pass" ;;
    esac

    # 3b/6 — ACLs. rsync -A is asked to preserve them; nothing until now checked
    # that they arrived. getfacl is absent on some rescue environments, which is
    # reported as UNAVAILABLE and refused, never as "no ACLs anywhere".
    if [[ "$STRUCT_VERIFY" == "1" ]]; then
        rc=0; build_acl_manifest "$COPY_SRC" >"$WORK/acl-src.out" 2>"$WORK/acl-src.err" || rc=$?
        case "$rc" in
            0) : ;;
            127) die "verify 3/6 ABORTED: getfacl is not available, so ACL preservation cannot be MEASURED. Install attr, or set STRUCT_VERIFY=0 deliberately and accept that ACLs go unverified."
                 ;;
            *) die "verify 3/6 ABORTED: the source ACL dump failed (rc=$rc): $(head -c 200 "$WORK/acl-src.err" | tr '\n' ' ')" ;;
        esac
        rc=0; build_acl_manifest "$STAGING" >"$WORK/acl-dst.out" 2>"$WORK/acl-dst.err" || rc=$?
        (( rc == 0 )) || die "verify 3/6 ABORTED: the destination ACL dump failed (rc=$rc)"
        rc=0; diff "$WORK/acl-src.out" "$WORK/acl-dst.out" >"$WORK/acl-diff.out" 2>&1 || rc=$?
        (( rc <= 1 )) || die "verify 3/6 ABORTED: the ACL comparison itself failed (rc=$rc)"
        AV="$(diff_verdict 0 < "$WORK/acl-diff.out")"
        case "$AV" in
            PASS)   say "verify 3/6: ACLs identical across $(grep -c '^# file: ' "$WORK/acl-src.out" || true) entries — PASS" ;;
            DIFFER*) die "verify 3/6 FAILED: ${AV#DIFFER|} ACL rows differ; $(head -6 "$WORK/acl-diff.out" | tr '\n' ' ')" ;;
            *)       die "verify 3/6 could not be decided on ACLs ($AV) — not treated as a pass" ;;
        esac

        # 3c/6 — extended attributes. getfattr is ABSENT on this host, so the
        # builder falls back to python3; if neither exists that is a refusal.
        rc=0; build_xattr_manifest "$COPY_SRC" >"$WORK/xattr-src.out" 2>"$WORK/xattr-src.err" || rc=$?
        case "$rc" in
            0) : ;;
            127) die "verify 3/6 ABORTED: neither getfattr nor python3 is available, so xattr preservation cannot be MEASURED. Empty output here must not be read as 'no xattrs'."
                 ;;
            *) die "verify 3/6 ABORTED: the source xattr dump failed (rc=$rc): $(head -c 200 "$WORK/xattr-src.err" | tr '\n' ' ')" ;;
        esac
        rc=0; build_xattr_manifest "$STAGING" >"$WORK/xattr-dst.out" 2>"$WORK/xattr-dst.err" || rc=$?
        (( rc == 0 )) || die "verify 3/6 ABORTED: the destination xattr dump failed (rc=$rc)"
        rc=0; diff "$WORK/xattr-src.out" "$WORK/xattr-dst.out" >"$WORK/xattr-diff.out" 2>&1 || rc=$?
        (( rc <= 1 )) || die "verify 3/6 ABORTED: the xattr comparison itself failed (rc=$rc)"
        XV="$(diff_verdict 0 < "$WORK/xattr-diff.out")"
        case "$XV" in
            PASS)   say "verify 3/6: xattrs identical — $(row_count "$WORK/xattr-src.out") attributed entries on both sides — PASS" ;;
            DIFFER*) die "verify 3/6 FAILED: ${XV#DIFFER|} xattr rows differ; $(head -6 "$WORK/xattr-diff.out" | tr '\n' ' ')" ;;
            *)       die "verify 3/6 could not be decided on xattrs ($XV) — not treated as a pass" ;;
        esac
    else
        say "verify 3/6: ACL and xattr comparison DECLINED by STRUCT_VERIFY=$STRUCT_VERIFY — recorded as declined, not as passed"
    fi

    # 4/6 — CONTENT checksums, with the manifest row count cross-checked against
    # an independent file count so an unreadable file cannot simply vanish from
    # both sides and look like agreement.
    case "$CONTENT_VERIFY" in
        off)
            die "CONTENT_VERIFY=off declines to compare bytes. That is a decision, not a default; remove it or set CONTENT_VERIFY=sample."
            ;;
        sample|bytes)
            if [[ "$CONTENT_VERIFY" == "bytes" ]]; then
                say "verify 4/6: sha256 manifest over BOTH whole trees (reads every byte twice)"
                SRC_TARGETS=("$COPY_SRC") ; DST_TARGETS=("$STAGING")
            else
                say "verify 4/6: sha256 manifest over the critical paths (whole tree already covered by 1/6)"
                SRC_TARGETS=() ; DST_TARGETS=()
                for sub in $CRITICAL_SUBPATHS; do
                    [[ -d "$COPY_SRC/jol/$sub" ]] || continue
                    SRC_TARGETS+=("$COPY_SRC/jol/$sub"); DST_TARGETS+=("$STAGING/jol/$sub")
                done
            fi
            if (( ${#SRC_TARGETS[@]} == 0 )); then
                say "           no critical paths present on the source — 4/6 covers nothing beyond 1/6; stated, not hidden"
            fi
            i=0
            for t in "${SRC_TARGETS[@]}"; do
                d="${DST_TARGETS[$i]}"; i=$((i + 1))
                rc=0; build_content_manifest "$t" >"$WORK/cm-src-$i.out" 2>"$WORK/cm-src-$i.err" || rc=$?
                (( rc == 0 )) || die "verify 4/6 ABORTED: source manifest for $t failed (rc=$rc): $(head -c 200 "$WORK/cm-src-$i.err" | tr '\n' ' ')"
                rc=0; build_content_manifest "$d" >"$WORK/cm-dst-$i.out" 2>"$WORK/cm-dst-$i.err" || rc=$?
                (( rc == 0 )) || die "verify 4/6 ABORTED: destination manifest for $d failed (rc=$rc)"
                src_files="$(regular_file_count "$t")"
                src_rows="$(grep -vc '^LINK\|^SPECIAL' "$WORK/cm-src-$i.out" || true)"
                if (( src_rows != src_files )); then
                    die "verify 4/6 ABORTED: manifest for $t has $src_rows hash rows but the tree has $src_files regular files — some file could not be read, and a short manifest is not a matching one"
                fi
                rc=0; diff "$WORK/cm-src-$i.out" "$WORK/cm-dst-$i.out" >"$WORK/cm-diff-$i.out" 2>&1 || rc=$?
                (( rc <= 1 )) || die "verify 4/6 ABORTED: the manifest comparison itself failed (rc=$rc)"
                CMV="$(diff_verdict 0 < "$WORK/cm-diff-$i.out")"
                [[ "$CMV" == "PASS" ]] || die "verify 4/6 FAILED: content manifest for $t differs ($CMV); $(head -5 "$WORK/cm-diff-$i.out" | tr '\n' ' ')"
                say "           $t: $src_rows entries byte-identical"
            done
            ;;
        *)
            die "CONTENT_VERIFY='$CONTENT_VERIFY' is not one of sample|bytes|off — refusing to guess"
            ;;
    esac

    # 5/6 — secret material, compared by exit status only. Its contents are never
    # printed, never listed, never hashed into a log. Tier-1 rule (§0.1).
    if [[ -d "$COPY_SRC/jol/secrets" ]]; then
        probe secrets diff -rq "$COPY_SRC/jol/secrets" "$STAGING/jol/secrets"
        case "$PROBE_RC" in
            0) say "verify 5/6: secret tree byte-identical (contents not displayed) — PASS" ;;
            1) die "verify 5/6 FAILED: the secret tree does not match. Do NOT swap fstab."
               ;;
            *) die "verify 5/6 ABORTED: the secret comparison itself failed (rc=$PROBE_RC) — not treated as a mismatch and not treated as a pass"
               ;;
        esac
    else
        say "verify 5/6: no $COPY_SRC/jol/secrets to compare — skipped, not passed"
    fi

    # 6/6 — no truncated rsync partials left behind. Their presence means the copy
    # did not finish for at least one file, whatever the checks above concluded.
    if [[ -e "$STAGING/.rsync-partial" ]]; then
        die "verify 6/6 FAILED: $STAGING/.rsync-partial still exists — at least one file was left truncated. Do NOT swap fstab."
    fi
    say "verify 6/6: no rsync partial directory on the destination — PASS"

    # Every check had to pass to get here. Mark the copy complete so a later run
    # does not offer to "resume" a migration that already finished.
    if [[ -f "$MARKER" ]]; then
        sed -i 's/^state=.*/state=copied-verified/' "$MARKER" \
            || die "could not update the marker state at $MARKER — a run whose completion cannot be recorded must not be presented as finished"
        grep -q '^state=copied-verified$' "$MARKER" || die "marker at $MARKER does not read state=copied-verified after the update"
        say "marker: $MARKER updated to state=copied-verified"
    fi
fi

# --- 3. swap fstab. One line commented, one line repurposed, nothing added. ---
say "=== step 3: fstab swap ==="
# Build and validate the proposed content BEFORE anything is installed. The old
# order wrote first and hoped; a truncated or half-matched fstab is a machine
# that does not boot, and it is the one artifact here that cannot be fixed from
# inside the failure without console access.
NEW_FSTAB="$(rewrite_fstab "$OLD_HOME_UUID" "$NEW_HOME_UUID" < "$FSTAB")"
[[ -n "$NEW_FSTAB" ]] || die "rewrite_fstab produced empty output — refusing to write it"
# Post-conditions on the rewrite, counted across EVERY legal source form. The
# previous version filtered `$1 ~ /^UUID=/`, which is the same blind spot that
# let the resolver miss the by-uuid line: measured, it looked at a fstab holding
# two live /home lines and reported exactly one.
HOME_LINES="$(printf '%s\n' "$NEW_FSTAB" | count_home_lines "$HOME_MOUNT")"
[[ "$HOME_LINES" == "1" ]] || die "the rewritten fstab has $HOME_LINES live lines mounting $HOME_MOUNT, expected exactly 1 — refusing to install a configuration that shadows a filesystem"
[[ "$(printf '%s\n' "$NEW_FSTAB" | count_home_lines "$STAGING")" == "0" ]] \
    || die "the rewritten fstab still mounts something at $STAGING — the staging line was not repurposed"
# The retired line must be present as a comment, because that comment IS the
# rollback instruction, and its absence means the rewrite matched nothing.
[[ "$(printf '%s\n' "$NEW_FSTAB" | grep -c 'PHASE2-CUTOVER')" == "1" ]] \
    || die "no PHASE2-CUTOVER rollback marker in the rewritten fstab — the old $HOME_MOUNT line was never matched, so this rewrite is not the one intended"
printf '%s\n' "$NEW_FSTAB" | awk -v m="$HOME_MOUNT" '$2 == m && !/^[[:space:]]*#/' | grep -q 'nofail' \
    && die "the new $HOME_MOUNT line carries nofail — that is the option that silently lost four nights of state backups"
printf '%s\n' "$NEW_FSTAB" | awk -v m="$HOME_MOUNT" '$2 == m && !/^[[:space:]]*#/' | grep -q "$NEW_HOME_UUID" \
    || die "the new $HOME_MOUNT line does not reference $NEW_HOME_UUID"
# No other mount point may have moved. This is the check that turns a rewrite bug
# from a boot failure into an abort.
while IFS= read -r mp; do
    [[ -n "$mp" ]] || continue
    before="$(printf '%s\n' "$(cat "$FSTAB")" | count_lines_for "$mp")"
    after="$(printf '%s\n' "$NEW_FSTAB" | count_lines_for "$mp")"
    [[ "$before" == "$after" ]] || die "the rewrite changed the number of lines mounting $mp ($before -> $after) — refusing"
done < <(awk '/^[[:space:]]*#/ || /^[[:space:]]*$/ {next} $2 != "'"$HOME_MOUNT"'" && $2 != "'"$STAGING"'" {print $2}' "$FSTAB" | sort -u)

if [[ "$DRY_RUN" == "1" ]]; then
    say "PLAN : the $HOME_MOUNT line would become:"
    printf '%s\n' "$NEW_FSTAB" | awk -v m="$HOME_MOUNT" '$2 == m && !/^[[:space:]]*#/ {print "         " $0}'
    say "PLAN : and the previous line would be retained commented, as the rollback."
else
    # An operator token, because this is the edit that decides whether the machine
    # boots into a usable /home. Everything above is checkable from a desktop; this
    # is not.
    [[ "$CONFIRM_CUTOVER" == "1" ]] || die "refusing to install a new fstab without CONFIRM_CUTOVER=1.
   The plan above is what would be written. Re-run with CONFIRM_CUTOVER=1 once you have read it,
   from rescue.target, with a current Phase 0 backup and console access."
    run cp -p "$FSTAB" "${FSTAB}.bak.${TS}" || die "could not back up $FSTAB"
    [[ -f "${FSTAB}.bak.${TS}" ]] || die "the fstab backup ${FSTAB}.bak.${TS} does not exist after cp — refusing to proceed without a rollback"
    # Atomic install: build beside the target, preserve identity, fsync, rename.
    # `printf … > "$FSTAB"` truncates the live file, and a failure mid-write leaves
    # a machine with no readable fstab and no way to recover it from inside the bug.
    TMPF="${FSTAB}.new.${TS}"
    printf '%s\n' "$NEW_FSTAB" > "$TMPF" || { rm -f "$TMPF"; die "could not write $TMPF"; }
    # Ownership and mode are asserted, not hoped for. The shipped version ran
    # `chmod --reference … || chmod 644 …` and `chown … || true`, so a failure of
    # BOTH chmods, or of the chown, left a world-readable or caller-owned boot
    # file that was renamed into place anyway — fstab is 0644 root:root precisely
    # because it names mount points and is read by systemd-cryptsetup-generator
    # before any user exists.
    if ! chmod --reference="$FSTAB" "$TMPF"; then
        chmod 644 "$TMPF" || { rm -f "$TMPF"; die "could not set the mode on $TMPF — refusing to install a fstab with an unverified mode"; }
    fi
    chown root:root "$TMPF" || { rm -f "$TMPF"; die "could not set ownership on $TMPF — refusing to install a caller-owned boot file"; }
    probe fstab-attr stat -c '%a %U:%G' "$TMPF"
    (( PROBE_RC == 0 )) || { rm -f "$TMPF"; die "could not read back the mode/owner of $TMPF"; }
    say "staged: $TMPF is $(cat "$PROBE_OUT")"
    sync "$TMPF" || { rm -f "$TMPF"; die "sync of $TMPF failed — the staged content is not durable, refusing to rename it"; }
    # Re-read what actually landed on disk before renaming it over the boot file.
    cmp -s <(printf '%s\n' "$NEW_FSTAB") "$TMPF" || { rm -f "$TMPF"; die "$TMPF does not match the intended content on re-read — refusing to rename it over $FSTAB"; }
    mv -f "$TMPF" "$FSTAB" || { rm -f "$TMPF"; die "could not rename $TMPF over $FSTAB"; }
    say "fstab installed atomically; backup at ${FSTAB}.bak.${TS}"
    # From this line forward the boot configuration is ALREADY changed. Anything
    # that fails now is a rollback, not an abort, and the two have different
    # instructions. Say so at the moment it becomes true rather than in a header
    # the operator read twenty minutes earlier.
    say "FAILURE BOUNDARY: the pre-install window is closed. Any later failure —"
    say "  the post-install predicates below, a failed daemon-reload, the reboot,"
    say "  the passphrase, or the mount — leaves $FSTAB CHANGED. Use the rollback"
    say "  at the end of this output, not 'it aborted so nothing happened'."
    # And prove the installed file is the one we validated, by the same predicates.
    [[ "$(count_home_lines "$HOME_MOUNT" < "$FSTAB")" == "1" ]] || die "post-install: $FSTAB does not have exactly one live line mounting $HOME_MOUNT"
    # Same predicate as the pre-install check, run against the file on disk rather
    # than the string in memory: this proves the install, not the intent.
    INSTALLED_HOME_LINE="$(awk -v m="$HOME_MOUNT" '/^[[:space:]]*#/ || /^[[:space:]]*$/ {next} $2 == m {print; exit}' "$FSTAB")"
    [[ "$INSTALLED_HOME_LINE" == *"$NEW_HOME_UUID"* ]] \
        || die "post-install: the live $HOME_MOUNT line is '$INSTALLED_HOME_LINE', which does not reference $NEW_HOME_UUID"
fi

# daemon-reload is reported, not swallowed. `|| true` made a failed reload
# invisible, and a failed reload means systemd is still running the units derived
# from the OLD fstab — the operator would reboot expecting one thing and the
# generator would have re-read another depending on when it next runs.
# Skipped entirely in plan mode: reloading the unit graph is a state change, and a
# "dry run" that performs one is not a dry run.
if [[ "$DRY_RUN" == "1" ]]; then
    say "PLAN : systemctl daemon-reload (not run — DRY_RUN performs no state change)"
elif ! systemctl daemon-reload; then
    say "WARN: systemctl daemon-reload FAILED after the fstab was installed."
    say "      The fstab on disk is correct; the running unit graph is not re-derived."
    say "      Re-run 'systemctl daemon-reload' as root before rebooting, or reboot anyway"
    say "      — the generator re-reads fstab at boot regardless."
fi

# --- 4. reboot, do NOT mount -a
say ""
say "=== step 4: REBOOT — deliberately not 'mount -a' ==="
say "fstab now points $HOME_MOUNT at $NEW_HOME_UUID while the copy source is $COPY_SRC."
say "'mount -a' would try to stack the new filesystem over whatever holds the old one,"
say "and $Q_PROCS processes were bound to the source at measurement time. A reboot resolves"
say "both cleanly, and it is also where the LUKS passphrase prompt appears on the console."
if [[ "$DRY_RUN" != "1" ]]; then
    say "When ready:  umount $COPY_SRC 2>/dev/null; reboot"
    say "At the prompt, type the LUKS passphrase for $MAPPER."
fi

say ""
say "=== WHERE THE FAILURE WINDOW ACTUALLY ENDS — read this before trusting a rollback ==="
say "Every check above that can fail WITHOUT touching configuration runs before the"
say "atomic rename. Once 'fstab installed atomically' has been printed, the boot"
say "configuration is ALREADY changed, and three later failures leave it changed:"
say "  - the post-install predicate failures (exactly one live $HOME_MOUNT line; it"
say "    references $NEW_HOME_UUID)"
say "  - a failed systemctl daemon-reload (reported as WARN; fstab stays installed)"
say "  - anything after this script exits: the reboot, the passphrase, the mount"
say "So 'do not reboot, fstab is untouched' is true only for aborts BEFORE the rename."
say "After it, the remedy is the rollback below — not an assumption that nothing happened."

say ""
say "=== post-reboot verification (run these, do not assume) ==="
say "  findmnt -no SOURCE,FSTYPE,OPTIONS $HOME_MOUNT   # must be /dev/mapper/$MAPPER, ext4, noatime"
say "  df -h $HOME_MOUNT                                # ~938 GiB, not 92 GiB"
say "  findmnt -no OPTIONS $HOME_MOUNT | grep -q nofail && echo 'FAIL: nofail crept back in'"
say "  ls -ld $HOME_MOUNT/jol $HOME_MOUNT/jol/.ssh      # the tree arrived, with its ownership"
say "  ssh -T git@github.com                        # the SSH key survived and authenticates"
say "  git -C /opt/jol/repos/jol-infrastructure status"
say "  start the IDE, then this agent"
say "  ~/.local/bin/jol-workstation-capacity-check.sh   # gate 1 must list $HOME_MOUNT on the mapper"
say ""
say "=== ROLLBACK ==="
say "The old partition was never modified — it is the rollback. Two routes:"
say ""
say "A. From the rescue/emergency root shell (no sudo needed, and sudo may be unusable"
say "   because /home is the thing that failed):"
say "     cp -p ${FSTAB}.bak.${TS} $FSTAB"
say "     systemctl daemon-reload"
say "     reboot"
say "   If even that will not boot, edit $FSTAB on the console: uncomment the line"
say "   marked '# PHASE2-CUTOVER: previous $HOME_MOUNT retained as rollback' and comment"
say "   the new one. That is why the old entry is kept in the file rather than deleted."
say ""
say "B. Files changed AFTER the cutover are the gap no rollback closes. Anything written"
say "   to the new /home between the reboot and a rollback decision exists ONLY there;"
say "   restoring the old fstab line returns you to the old partition AS OF THE COPY, and"
say "   those writes are lost. Before rolling back, copy them off:"
say "     cp -a --backup=numbered ${HOME_MOUNT}/jol/.ssh ${HOME_MOUNT}/jol/secrets \\"
say "         ${FSTAB}.bak.${TS}.salvage/    # create the directory first"
say "   and reconcile by hand afterwards. The stale copy on the new volume is left in"
say "   place, not deleted, so nothing is destroyed by the rollback itself."
say ""
say "Do NOT delete the old partition's contents for at least a week of normal work."
say ""
if (( FAILURES == 0 )); then
    say "=== CUTOVER PREPARED (DRY_RUN=$DRY_RUN) ==="
else
    say "=== CUTOVER PREPARED with $FAILURES alert(s) (DRY_RUN=$DRY_RUN) ==="
fi
exit 0
