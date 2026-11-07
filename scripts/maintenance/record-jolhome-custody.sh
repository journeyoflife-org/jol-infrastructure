#!/usr/bin/env bash
# =============================================================================
# record-jolhome-custody.sh — prove the LUKS recovery keyslot opens the jolhome
# volume, then write the custody attestation that Phase 2's gate reads.
#
# WHY THIS EXISTS
# migrate-home-to-jolhome.sh used to only PRINT that the recovery keyslot "must
# already be in custody per the SOP". A control that cannot fail is not a control.
# This script supplies the missing evidence, and that script now refuses the
# cutover without it.
#
# WHY IT CANNOT LEAK WHAT IT IS PROOFING
# It never sees, reads, stores, echoes or hashes a passphrase. cryptsetup prompts
# on the operator's own controlling terminal and cryptsetup alone holds the input
# (AGENTS.md §0.1: never pass credentials as arguments or through a pipe this
# script controls). The artifact records that the verification SUCCEEDED plus
# public metadata — the LUKS header UUID, the slot index, the slot count, the
# custody location class — and `secret_recorded=no` states that plainly.
#
# A verification that fails writes NOTHING, so a slot occupied by a passphrase
# nobody can reproduce can never be recorded as custody. Two keyslots existing is
# not the same claim, and that distinction is the whole reason for this script.
#
# Design contract: idempotent, DRY_RUN=1 by default, root-only, change-logged,
# self-checking: the written artifact is re-read through the SAME custody_verdict
# function the gate uses, extracted from the script under test rather than copied,
# so the recorder cannot produce an artifact its own gate would reject.
# =============================================================================
set -uo pipefail
export PATH="/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin:$PATH"

DRY_RUN="${DRY_RUN:-1}"
MAPPER="${MAPPER:-jolhome_crypt}"
CRYPTTAB="${CRYPTTAB:-/etc/crypttab}"
ATTESTATION="${ATTESTATION:-/var/lib/jol-workstation/jolhome-custody}"
# The gate lives in migrate-home-to-jolhome.sh, and this recorder must consult it to
# prove the artifact it writes would be accepted. Three things are therefore fixed by
# constant and not by discovery: WHERE the helper is, WHOSE it is, and WHAT it must
# contain.
#
# HISTORY. The first version of this defaulted GATE_SCRIPT to a path inside the
# shared checkout (mode 664 jol:jol here) and awk-extracted the gate from it. The
# replacement kept a candidate list with a checkout fallback and accepted any helper
# writable by its own owner — and its last trust step was to EXECUTE the candidate and
# inspect its answer. Execution is the objective, not the evidence: code running as
# root has already acted before stdout is compared, so "it answered EMPTY" proves the
# interface was spoke, never that the code was reviewed.
CUSTODY_HELPER_NAME='jol-migrate-home.sh'
# The digest of the reviewed migrate-home-to-jolhome.sh. Changing the gate's source
# means changing this line in the same commit, and fixture group 31 fails if the two
# drift apart, so this cannot silently rot.
CUSTODY_HELPER_SHA256='9684e278969316a16bcb8dd937133d76644ae5164ba66e69ca53dff645693644'
# A test seam, and it is refused while privileged (see resolve_reviewed_helper). It
# relocates the DIRECTORY only: the name, the digest, the ownership and the symlink
# rules all still bind. Unprivileged use cannot produce an artifact at all, because
# the mutating path dies at the uid 0 check long before this is consulted.
CUSTODY_HELPER_ROOT="${CUSTODY_HELPER_ROOT:-/usr/local/bin}"
MIN_SLOTS="${MIN_SLOTS:-2}"

# Location classes the SOP recognises. Anything else is refused rather than
# accepted as free text, because a blank or invented location is exactly what a
# placeholder looks like in an audit — and a placeholder matched nothing once
# already in this repo's runbook.
LOC_CLASSES=(
    "vaultwarden:sops-custody"
    "usb-safe:DR-JOL"
    "offsite-sealed-envelope"
)

say() { printf '[%s] %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$*"; }
die() { printf '[%s] ABORT: %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$*" >&2; exit 2; }

# -----------------------------------------------------------------------------
# trust_verdict — the decision, as pure data.
#
# It is separated from the collection because the ORDER of these tests is the
# security property, and an order cannot be asserted by a test that has to cause
# the failure it is checking for. Every argument here is a fact gathered without
# executing the candidate.
#
#   $1 is_link  $2 is_reg  $3 readable  $4 owner_uid  $5 want_owner_uid
#   $6 perm_writable_by_group_or_other  $7 parents_trusted  $8 got_sha  $9 want_sha
#
# Rejection short-circuits in this sequence: symlink, non-regular, unreadable,
# owner, writability, ancestors, CONTENT, and only a caller that reached the end of
# that list is allowed to run the interface probe.
# -----------------------------------------------------------------------------
trust_verdict() {
    local is_link="${1:-}" is_reg="${2:-}" readable="${3:-}" owner="${4:-}"
    local want_owner="${5:-}" writable="${6:-}" parents="${7:-}" got="${8:-}" want="${9:-}"
    if [[ "$is_link" == "yes" ]];   then printf 'SYMLINK\n';        return 0; fi
    if [[ "$is_reg" != "yes" ]];    then printf 'NOT_REGULAR\n';    return 0; fi
    if [[ "$readable" != "yes" ]];  then printf 'UNREADABLE\n';     return 0; fi
    if [[ "$owner" != "$want_owner" ]]; then printf 'OWNER_NOT_WANTED\n'; return 0; fi
    if [[ "$writable" == "yes" ]];  then printf 'WRITABLE_BY_OTHERS\n'; return 0; fi
    if [[ "$parents" != "yes" ]];   then printf 'PARENTS_UNTRUSTED\n';  return 0; fi
    # The digest gate. Everything above is filesystem metadata, and metadata does
    # not identify content: a root-owned 755 file with a root-owned root in its
    # ancestry is still just a file until its bytes are known.
    if [[ -z "$got" || "$got" != "$want" ]]; then printf 'DIGEST_MISMATCH\n'; return 0; fi
    printf 'TRUSTED\n'
}

# -----------------------------------------------------------------------------
# ancestors_trusted — every directory above the helper must be as controlled as
# the helper itself. A root-owned 755 file inside a group-writable directory can be
# REPLACED wholesale by that group — rename/unlink need no write bit on the file —
# so checking the file alone certifies nothing about the file that is finally
# opened. Symlinks in the chain are refused for the same reason: they let the
# checked path and the opened path diverge.
# -----------------------------------------------------------------------------
ancestors_trusted() { # <path> <want_owner_uid> <strict:yes|no>  -> yes | "no <dir> <reason>"
    local d parent uid bad='' stop_at=''
    d="$(dirname "${1:-}")"
    # STRICT (privileged) walks the whole chain to /. Non-strict checks the
    # immediate directory only. That asymmetry is deliberate and it exists because
    # a first draft applied the strict walk to the dev seam too, and the seam lives
    # under /tmp — root-owned and 1777 — so the seam could never satisfy its own
    # rule. An unsatisfiable control does not make anything safer; it gets turned
    # off. The seam cannot write an artifact regardless, so nothing is conceded.
    [[ "${3:-yes}" == "no" ]] && stop_at="$d"
    while [[ "$d" != "/" && "$d" != "." && -d "$d" ]]; do
        [[ -L "$d" ]] && { bad="$d symlink"; break; }
        uid="$(stat -c '%u' "$d" 2>/dev/null || echo '')"
        [[ "$uid" != "${2:-}" ]] && { bad="$d owner-$uid"; break; }
        [[ -n "$(find "$d" -maxdepth 0 -perm /022 -print 2>/dev/null)" ]] \
            && { bad="$d mode-$(stat -c '%a' "$d")"; break; }
        [[ -n "$stop_at" && "$d" == "$stop_at" ]] && break
        parent="$(dirname "$d")"
        [[ "$parent" == "$d" ]] && break
        d="$parent"
    done
    # / itself: an untrusted root directory makes every claim below it void.
    if [[ -z "$bad" && "${3:-yes}" == "yes" ]]; then
        [[ "$(stat -c '%u' / 2>/dev/null || echo '')" == "${2:-}" ]] || bad="/ owner"
        [[ -n "$(find / -maxdepth 0 -perm /022 -print 2>/dev/null)" ]] && bad="/ mode"
    fi
    [[ -z "$bad" ]] && { printf 'yes\n'; return 0; }
    printf 'no %s\n' "$bad"
}

# -----------------------------------------------------------------------------
# resolve_reviewed_helper — exactly one candidate, verified from inert facts,
# executed only after its content matches a committed digest.
#
# There is no candidate list any more. "Try the next, less trusted location" is
# what made the strict path optional: an absent or replaced /usr/local/bin helper
# used to degrade to a checkout instead of failing, and a control that silently
# falls back is a preference. Absence now aborts with the remedy named.
#
# Sets HELPER, HELPER_PROVENANCE, HELPER_REJECTED.
# -----------------------------------------------------------------------------
resolve_reviewed_helper() {
    local uid want_owner path got probe rc parents
    HELPER=''; HELPER_PROVENANCE=''; HELPER_REJECTED=''
    uid="$(id -u)"
    path="$CUSTODY_HELPER_ROOT/$CUSTODY_HELPER_NAME"

    # --- environment overrides are refused while privileged ------------------
    # The seam exists for fixtures. Under uid 0 it is not a seam, it is a
    # configuration channel into a root-executed code path, so it is closed.
    if [[ "$uid" == "0" && "$CUSTODY_HELPER_ROOT" != "/usr/local/bin" ]]; then
        HELPER_REJECTED=" $path(privileged-root-override-$CUSTODY_HELPER_ROOT)"
        return 1
    fi
    # The owner the file must have: root while privileged. While unprivileged the
    # recorder cannot write an artifact at all, so the dev seam demands only that
    # the helper belong to whoever is running the test — and the digest rule above
    # it is identical in both cases, which is what keeps the seam honest.
    if [[ "$uid" == "0" ]]; then want_owner=0; else want_owner="$uid"; fi

    # Every fact below is gathered WITHOUT executing the candidate. There is no
    # short-circuit here either: the sequence is decided in one place, by
    # trust_verdict, so the ordering is a property of the code rather than of
    # however many guards a reader happens to notice.
    local is_link is_reg readable owner mode writable parents
    is_link="$( [[ -L "$path" ]] && echo yes || echo no )"
    is_reg="$(  [[ -f "$path" ]] && echo yes || echo no )"
    readable="$( [[ -r "$path" ]] && echo yes || echo no )"
    owner="$(stat -c '%u' "$path" 2>/dev/null || echo '')"
    mode="$(stat -c '%a' "$path" 2>/dev/null || echo '')"
    writable="$( [[ -n "$(find "$path" -maxdepth 0 -perm /022 -print 2>/dev/null)" ]] && echo yes || echo no )"
    local strict=yes
    [[ "$uid" == "0" ]] || strict=no
    parents="$(ancestors_trusted "$path" "$want_owner" "$strict")"

    # Content identity, gathered by reading bytes and hashing — never by running.
    got="$(sha256sum "$path" 2>/dev/null | cut -d' ' -f1 || true)"

    case "$(trust_verdict "$is_link" "$is_reg" "$readable" "$owner" "$want_owner" \
                       "$writable" "$([[ "$parents" == yes ]] && echo yes || echo no)" \
                       "$got" "$CUSTODY_HELPER_SHA256")" in
        TRUSTED) : ;;
        SYMLINK)            HELPER_REJECTED=" $path(symlink)";                     return 1 ;;
        NOT_REGULAR)        HELPER_REJECTED=" $path(not-regular)";                 return 1 ;;
        UNREADABLE)         HELPER_REJECTED=" $path(unreadable)";                  return 1 ;;
        OWNER_NOT_WANTED)   HELPER_REJECTED=" $path(owner-$(stat -c '%U' "$path" 2>/dev/null||echo '?')-want-uid-$want_owner)"; return 1 ;;
        WRITABLE_BY_OTHERS) HELPER_REJECTED=" $path(mode-$mode-writable)";         return 1 ;;
        PARENTS_UNTRUSTED)  HELPER_REJECTED=" ancestor${parents#no}";              return 1 ;;
        DIGEST_MISMATCH)    HELPER_REJECTED=" $path(digest-${got:0:12}-want-${CUSTODY_HELPER_SHA256:0:12})"; return 1 ;;
    esac

    # Only now is execution allowed, and only of the interface — never of a file
    # whose content is not the reviewed one. This is a liveness check on a contract
    # already established by the digest, NOT the trust decision itself.
    probe="$(bash "$path" --check-attestation /dev/null 2>/dev/null)"; rc=$?
    if [[ "$probe" != "EMPTY" || "$rc" != "1" ]]; then
        HELPER_REJECTED=" $path(interface-$probe/rc-$rc)"
        return 1
    fi

    HELPER="$path"
    if [[ "$uid" == "0" ]]; then
        HELPER_PROVENANCE='installed-pinned'
    else
        HELPER_PROVENANCE='dev-seam-pinned'
    fi
    return 0
}

# --- --clear: the negative control, mirroring backup-workstation-home.sh ------
# Removing the artifact must make the gate refuse. An operator can prove that in
# one command, which is the only way to know the gate is alive rather ornamental.
if [[ "${1:-}" == "--clear" ]]; then
    [[ "$(id -u)" -eq 0 ]] || die "--clear needs root (the attestation is root-owned)"
    if [[ -e "$ATTESTATION" ]]; then
        rm -f "$ATTESTATION" || die "could not remove $ATTESTATION"
        say "Cleared $ATTESTATION — migrate-home-to-jolhome.sh will now refuse the cutover."
        say "Re-run this recorder to restore it. The keyslot itself is untouched."
    else
        say "$ATTESTATION was already absent — nothing removed, gate already refuses."
    fi
    exit 0
fi

# DRY_RUN is deliberately reachable WITHOUT root, because "what would this do?" is
# a question the operator should be able to ask before deciding to escalate. Every
# mutating path still requires uid 0. Slot enumeration is a root-only read, so an
# unprivileged plan reports it as NOT MEASURED — never as zero slots, which is the
# absent-measured-as-a-number failure this repo has now been bitten by twice.
if [[ "$DRY_RUN" != "1" && "$(id -u)" -ne 0 ]]; then
    die "needs root for DRY_RUN=0: the artifact is written 600 root:root and cryptsetup must read the LUKS header. Use DRY_RUN=1 to see the plan unprivileged."
fi

say "=== record-jolhome-custody.sh (DRY_RUN=$DRY_RUN, host=$(hostname)) ==="

# --- resolve the volume from the boot config, never from a device node --------
# The node was nvme0n1p? until the disk was swapped on 2026-11-05; an identity
# that changes with hardware cannot be a security binding. crypttab names the
# LUKS header by UUID, and udev symlinks that UUID, so the chain is:
# MAPPER -> crypttab UUID -> /dev/disk/by-uuid/<uuid> -> real node.
LUKS_UUID="$(awk -v m="$MAPPER" '$1 == m && $2 ~ /^UUID=/ { sub(/^UUID=/, "", $2); print $2; exit }' "$CRYPTTAB" 2>/dev/null)"
[[ -n "$LUKS_UUID" ]] || die "$MAPPER has no UUID= line in $CRYPTTAB — Phase 1 did not complete, or crypttab was edited"
case "$LUKS_UUID" in
    *[!0-9a-fA-F-]*|'') die "crypttab gave an unusable UUID for $MAPPER: '$LUKS_UUID'" ;;
esac

BYUUID="/dev/disk/by-uuid/$LUKS_UUID"
[[ -e "$BYUUID" ]] || die "$BYUUID does not exist — udev has not published the LUKS header UUID for this volume"
LUKS_DEV="$(readlink -f "$BYUUID")"
[[ -b "$LUKS_DEV" ]] || die "$BYUUID -> $LUKS_DEV is not a block device"
say "volume: $MAPPER -> UUID=$LUKS_UUID -> $LUKS_DEV"

# --- how many keyslots, and which one is the recovery secret? -----------------
if [[ "$(id -u)" -eq 0 ]]; then
    DUMP="$(cryptsetup luksDump "$LUKS_DEV" 2>&1)" \
        || die "cryptsetup luksDump failed on $LUKS_DEV: $(printf '%s' "$DUMP" | head -1)"
    SLOT_LIST="$(printf '%s\n' "$DUMP" | sed -n '/^Keyslots:/,/^Tokens:/p' | grep -oE '^  [0-9]+: luks2' | grep -oE '[0-9]+' | sort -n | tr '\n' ' ')"
    SLOT_COUNT="$(printf '%s' "$SLOT_LIST" | wc -w)"
    say "keyslots occupied: $SLOT_COUNT ($SLOT_LIST)"
    (( SLOT_COUNT >= MIN_SLOTS )) || die "only $SLOT_COUNT keyslot(s) on $LUKS_DEV. Add a recovery slot first (provision-jolhome-disk.sh step 3); this script will not invent one."
else
    SLOT_LIST=''
    SLOT_COUNT=0
    say "keyslots occupied: NOT MEASURED — cryptsetup luksDump needs root. Plan only; nothing is asserted about the slot count."
fi

if [[ "$DRY_RUN" == "1" ]]; then
    # Read-only and safe unprivileged: resolve_reviewed_helper gathers filesystem
    # facts and, at most, runs the pinned helper's --check-attestation against
    # /dev/null. Reporting it here is the point — the operator learns NOW whether
    # the trust chain can be satisfied, rather than after typing a passphrase into
    # cryptsetup at the end of an interactive run.
    if resolve_reviewed_helper; then
        say "gate helper: $HELPER (provenance: $HELPER_PROVENANCE)"
        say "       sha256 $CUSTODY_HELPER_SHA256 — the reviewed content is present and trusted"
    else
        say "FAIL (DRY_RUN=0 would abort HERE, before any prompt): no trusted gate helper (rejected:$HELPER_REJECTED)"
        say "       Run install-workstation-scripts.sh FIRST. There is deliberately no"
        say "       fallback, so the prerequisite is checked before the terminal is opened"
        say "       and before cryptsetup is invoked: no passphrase would be requested by a"
        say "       run that cannot complete. Reporting it here is so you do not have to"
        say "       find out by starting the interactive run."
    fi
    say "PLAN : prompt for the recovery slot index, then run"
    say "       cryptsetup luksOpen --test-passphrase --key-slot <N> $LUKS_DEV"
    say "       (cryptsetup reads the passphrase from YOUR terminal; this script never does)"
    say "PLAN : write $ATTESTATION (mode 600, root:root) with the public metadata only"
    say "PLAN : re-read it through 'jol-migrate-home.sh --check-attestation' against the"
    say "       pinned helper — root-owned, non-writable, in a non-writable chain, and"
    say "       sha256-identical to the reviewed gate source. Delete the artifact if not PASS."
    say "       NOTE: the EMPTY answer the probe checks is an INTERFACE conformance test."
    say "       It is not what makes the helper trusted; the digest does, before execution."
    say ""
    say "Nothing was verified and nothing was written. Re-run with DRY_RUN=0."
    exit 0
fi

# --- resolve the gate helper NOW, before anything is asked of the operator -----
# This is the fail-fast half of the trust chain. It runs before the terminal check
# and long before the passphrase prompt, because the failure it prevents is the one
# that costs the operator most: an interactive run that consumes a real passphrase
# entry and then deletes its own artifact. A prerequisite discovered at line 400 is
# not a prerequisite check.
#
# The self-check further down resolves AGAIN rather than reusing this result. That
# is deliberate and not redundancy: between here and there sit the keyslot prompt,
# a human typing a passphrase, the location choice and the reachability answer —
# minutes during which the filesystem can change. Settling trust at the front and
# re-settling it at the point of use is the only honest ordering.
if ! resolve_reviewed_helper; then
    die "no trusted gate helper at $CUSTODY_HELPER_ROOT/$CUSTODY_HELPER_NAME (rejected:$HELPER_REJECTED)
Nothing has been asked of you yet, and nothing was written — deliberately. This
recorder will not prompt for a recovery passphrase and then discover it has nothing
trustworthy to check the result against.
Expected content sha256 $CUSTODY_HELPER_SHA256.
Fix: sudo env DRY_RUN=0 <checkout>/scripts/maintenance/install-workstation-scripts.sh
If the gate source legitimately changed, update CUSTODY_HELPER_SHA256 in the same
commit as the source; fixture group 31 fails CI if the two drift apart."
fi
say "gate helper accepted: $HELPER (provenance: $HELPER_PROVENANCE)"

# --- the interactive part: needs a real terminal, and refuses without one -----
# Silent failure here would be the worst kind: a gate recording a verification
# that never happened.
if [[ ! -r /dev/tty || ! -w /dev/tty ]]; then
    # One die, not two: die() exits, so a follow-up die is dead code and the
    # operator would have read half a reason. Multi-line strings must live inside
    # a single call.
    die "no usable controlling terminal (/dev/tty). The passphrase must be typed by a human
directly into cryptsetup; running this over 'ssh -T' or from cron is refused, because a
non-interactive run could only read the secret from a pipe or argument — both forbidden."
fi

printf 'Which keyslot holds the RECOVERY secret? [%s] ' "$SLOT_LIST"
read -r SLOT < /dev/tty || die "could not read the slot index from /dev/tty — nothing was written"
case "$SLOT" in
    ''|*[!0-9]*) die "'$SLOT' is not a keyslot number — nothing was written" ;;
esac
if ! printf '%s' " $SLOT_LIST " | grep -q " $SLOT "; then
    die "keyslot $SLOT is not occupied on this volume (occupied: $SLOT_LIST) — nothing was written"
fi

say "Verifying keyslot $SLOT opens $LUKS_DEV."
say "cryptsetup will prompt. This script does not see, capture or store what you type."
if cryptsetup luksOpen --test-passphrase --key-slot "$SLOT" "$LUKS_DEV"; then
    VERIFY=PASS
    say "keyslot $SLOT verified — the secret recorded in custody does open this volume"
else
    VERIFY=FAIL
    say "keyslot $SLOT did NOT open the volume."
    die "verification FAILED — no attestation written. Recording custody of a secret that does
not unlock the volume is worse than recording nothing, because it makes the cutover look
protected while the recovery path is fiction. Fix the recovery secret first, then re-run."
fi

# --- custody location: an allowlist, not free text ----------------------------
say "Where is the recovery passphrase held? (one class per line)"
for i in "${!LOC_CLASSES[@]}"; do printf '  %s) %s\n' "$((i + 1))" "${LOC_CLASSES[$i]}"; done
printf 'Choose [1-%s]: ' "${#LOC_CLASSES[@]}"
read -r CHOICE < /dev/tty || die "could not read the location choice — nothing was written"
case "$CHOICE" in
    ''|*[!0-9]*) die "'$CHOICE' is not one of the listed classes — nothing was written" ;;
esac
if (( CHOICE < 1 || CHOICE > ${#LOC_CLASSES[@]} )); then
    die "choice $CHOICE out of range (1-${#LOC_CLASSES[@]}) — nothing was written"
fi
LOCATION="${LOC_CLASSES[$((CHOICE - 1))]}"

# --- can this secret outlive /home? -----------------------------------------
# After the cutover the passphrase is typed at a boot prompt with no /home
# mounted. A recovery secret whose only readable copy lives under /home is
# therefore unreachable at precisely the moment it is needed, and the attestation
# would still read PASS. This is asked rather than assumed because the gate cannot
# see where a human has written something down.
#
# LABEL IT HONESTLY: `reachable_without_home=yes` is an OPERATOR ATTESTATION. No
# code here proves it — nothing can, because the thing being asserted is where a
# human keeps a secret. The gate records that the question was asked and answered
# yes, which is strictly better than never asking, and it is not equivalent to a
# rehearsal. The proof is a drill: lose the primary passphrase deliberately and
# confirm the recovery copy is reachable at the console.
say "Where the recovery passphrase is held must be readable when /home is NOT mounted."
say "After the cutover the passphrase is typed at a boot prompt: no /home, no IDE, no browser"
say "session, and no file under /home is reachable."
printf 'Is the secret reachable in that state? [yes/NO] '
read -r OFFLINE < /dev/tty || die "could not read the reachability answer — nothing was written"
case "$OFFLINE" in
    yes|YES|y|Y) : ;;
    *) die "answered '$OFFLINE' — the custody gate requires the secret to be reachable without /home.
Move it to one of the listed location classes outside /home (Vaultwarden over the network, the
LUKS stick in the safe, or a sealed off-site envelope), then re-run. Nothing was written." ;;
esac

# --- write atomically, 600 root:root, no secret material ----------------------
ATTEST_DIR="$(dirname "$ATTESTATION")"
[[ -d "$ATTEST_DIR" ]] || { mkdir -p "$ATTEST_DIR" || die "could not create $ATTEST_DIR"; }
chmod 700 "$ATTEST_DIR" 2>/dev/null || true
chown root:root "$ATTEST_DIR" 2>/dev/null || true

TMP_AT="$ATTESTATION.tmp.$$"
UTC_NOW="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
ATTESTER="${SUDO_USER:-root}"
{
    printf 'schema=1\n'
    printf 'utc=%s\n'        "$UTC_NOW"
    printf 'host=%s\n'       "$(hostname)"
    printf 'mapper=%s\n'     "$MAPPER"
    printf 'luks_uuid=%s\n'  "$LUKS_UUID"
    printf 'keyslot=%s\n'    "$SLOT"
    printf 'slots_total=%s\n' "$SLOT_COUNT"
    printf 'verify=%s\n'     "$VERIFY"
    printf 'verify_cmd=cryptsetup luksOpen --test-passphrase --key-slot %s\n' "$SLOT"
    printf 'custody_location=%s\n' "$LOCATION"
    # Readable with /home unmounted. The gate refuses an artifact that omits this
    # field, so an attestation recorded before the question existed cannot silently
    # authorise a cutover either — it has to be re-run and re-verified.
    printf 'reachable_without_home=yes\n'
    printf 'attested_by=%s\n' "$ATTESTER"
    printf 'secret_recorded=no\n'
} > "$TMP_AT" || die "could not write $TMP_AT"
chmod 600 "$TMP_AT" || die "could not set mode 600 on the attestation"
chown root:root "$TMP_AT" || die "could not set ownership on the attestation"

# --- self-check: the artifact must satisfy the gate that will read it ---------
# The gate is consulted through its own read-only interface, in a file whose
# CONTENT has been verified against a committed digest before it was executed, and
# whose location, ownership and directory chain are root-controlled — rather than
# by extracting a function out of whatever path GATE_SCRIPT named.
#
# Order matters here and is the point: trust is settled by inert facts (path,
# symlink status, owner, mode, ancestors, digest) and only then is the file run.
# The EMPTY probe afterwards verifies that the pinned file still speaks the
# documented interface — it is a liveness/conformance check, not the trust
# decision, and it must never be described as one. Verifying an answer by
# executing the thing under test proves nothing about it: a substituted helper
# prints whatever its author wanted, and by then it has already run as root.
# Re-resolve at the point of use (see the fail-fast block above for why both exist).
if ! resolve_reviewed_helper; then
    rm -f "$TMP_AT"
    die "the gate helper stopped being trustworthy between the pre-check and here (re-check failed). Rejected:$HELPER_REJECTED
There is deliberately no fallback: this recorder will not consult a copy it cannot
prove is the reviewed one. Expected content sha256 $CUSTODY_HELPER_SHA256.
Remedy: run install-workstation-scripts.sh, and if the source has legitimately
changed, update CUSTODY_HELPER_SHA256 here in the same commit as the gate source
(fixture group 31 fails if the two drift).
Nothing was written: an artifact I cannot check is not an attestation."
fi
say "self-check helper: $HELPER (provenance: $HELPER_PROVENANCE, sha256 $CUSTODY_HELPER_SHA256)"
if [[ "$HELPER_PROVENANCE" == "dev-seam-pinned" ]]; then
    say "NOTE: DEV SEAM — unprivileged, so no artifact can be written by this run."
    say "      The digest and interface rules still applied; only the root-owner rule"
    say "      is relaxed to the calling uid, and that is a test accommodation, not a"
    say "      production state."
fi
SELF="$(bash "$HELPER" --check-attestation "$TMP_AT" 2>/dev/null)"; SELF_RC=$?
case "$SELF" in
    PASS|EMPTY|SECRET_RECORDED|NO_VERIFY_PASS|NO_REFERENCE_UUID|UUID_MISMATCH|\
    SINGLE_SLOT|BAD_SLOTS|NO_LOCATION|OFFLINE_UNATTESTED|BAD_STAMP|FUTURE_STAMP|STALE|\
    UNREADABLE|NO_PATH)
        ;;
    *)
        rm -f "$TMP_AT"
        die "the gate helper printed an unrecognised verdict ('$SELF', rc=$SELF_RC) — refusing to install an artifact on the strength of an answer this script cannot interpret"
        ;;
esac
if [[ "$SELF" != "PASS" ]]; then
    rm -f "$TMP_AT"
    die "the artifact I just wrote would be REJECTED by the gate ($SELF) — nothing installed"
fi

mv -f "$TMP_AT" "$ATTESTATION" || die "could not install $ATTESTATION"
say "attestation installed: $ATTESTATION ($(stat -c '%a %U:%G' "$ATTESTATION"))"
say "recorded: keyslot $SLOT of $SLOT_COUNT, location class $LOCATION, attested by $ATTESTER"
say "NOT recorded: any passphrase. secret_recorded=no is a field the gate enforces."
say ""
say "Next:  $HELPER --preflight                    # custody must read PASS"
say "Drill: sudo $0 --clear                               # proves the gate actually refuses"
say "Per SOP: add a §3 row to docs/compliance/sops-age-key-custody-plan.md (locations only)."
