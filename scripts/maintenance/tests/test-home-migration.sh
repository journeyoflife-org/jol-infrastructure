#!/usr/bin/env bash
# =============================================================================
# test-home-migration.sh — fixtures for the Phase 2 fstab rewrite.
#
# Scope: `rewrite_fstab` is the single edit in Phase 2 that decides what the
# machine mounts as /home at the next boot, so it is the part that gets a test
# rather than a review. The rsync, the verification gates and the reboot are
# exercised by the operator against the real host; a fixture cannot simulate a
# 78 GiB copy or a rescue target.
#
# Convention (per scripts/maintenance/tests/): the function is EXTRACTED from the
# script under test with awk and sourced, never copied, so a fixture cannot drift
# from the implementation. The extraction range is bounded by the next section
# marker — an unbounded range silently swallowed a gate once already in this repo.
# =============================================================================
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TARGET="$HERE/../migrate-home-to-jolhome.sh"

PASS=0; FAILED=0
ok()   { PASS=$((PASS + 1)); printf '  ok   %s\n' "$1"; }
bad()  { FAILED=$((FAILED + 1)); printf '  FAIL %s\n' "$1"; }
check() { # check <desc> <expected> <actual>
    if [[ "$2" == "$3" ]]; then ok "$1"; else bad "$1 — expected [$2] got [$3]"; fi
}

[[ -r "$TARGET" ]] || { echo "cannot read $TARGET"; exit 2; }

# --- extract rewrite_fstab verbatim from the script under test ---------------
FUNC="$(awk '/^rewrite_fstab\(\) \{/,/^\}/' "$TARGET")"
if [[ -z "$FUNC" ]] || ! grep -q 'awk -v oldu' <<<"$FUNC"; then
    echo "extraction failed: rewrite_fstab not found between its markers in $TARGET"; exit 2
fi
# STAGING is referenced by the function; the fixtures set it explicitly so a
# change to the script's default cannot silently change what is being tested.
eval "$FUNC"

OLD_UUID="11111111-1111-1111-1111-111111111111"
NEW_UUID="22222222-2222-2222-2222-222222222222"

# A synthetic fstab that reproduces the real one's shape: a /home line by UUID,
# a staging line by UUID created by Phase 1, and noise around both.
mk_fstab() {
    cat <<EOF
# /etc/fstab — synthetic fixture
UUID=aaaaaaaa-0000-0000-0000-000000000003 /               ext4 errors=remount-ro 0 1
UUID=$OLD_UUID /home          ext4 defaults,relatime 0 2
UUID=aaaaaaaa-0000-0000-0000-000000000004 /opt/jol       ext4 defaults 0 2
UUID=$NEW_UUID /mnt/jolhome-staging ext4 defaults,noatime,errors=remount-ro 0 2
EOF
}

echo "=== fixture group 1: the swap itself ==="
STAGING="/mnt/jolhome-staging"
OUT="$(mk_fstab | rewrite_fstab "$OLD_UUID" "$NEW_UUID")"

check "exactly one uncommented line mounts /home" "1" \
    "$(printf '%s\n' "$OUT" | awk '$2=="/home" && $1 ~ /^UUID=/ {c++} END{print c+0}')"
check "that line carries the NEW uuid" "UUID=$NEW_UUID" \
    "$(printf '%s\n' "$OUT" | awk '$2=="/home" && $1 ~ /^UUID=/ {print $1}')"
check "the old /home line is commented, not deleted" "1" \
    "$(printf '%s\n' "$OUT" | grep -c "^# UUID=$OLD_UUID /home")"
check "a rollback marker is present above it" "1" \
    "$(printf '%s\n' "$OUT" | grep -c 'PHASE2-CUTOVER: previous /home retained as rollback')"
check "no line still mounts the staging path" "0" \
    "$(printf '%s\n' "$OUT" | awk -v s="$STAGING" '$2==s && $1 ~ /^UUID=/ {c++} END{print c+0}')"
check "active mount lines go 4 -> 3 (the old /home is retired, not duplicated)" "3" \
    "$(printf '%s\n' "$OUT" | grep -vcE '^\s*(#|$)')"

echo "=== fixture group 2: options are preserved verbatim ==="
# The rewrite must not invent, drop or normalise mount options. noatime was a
# deliberate Phase 1 decision and errors=remount-ro is the fsck behaviour.
check "noatime survived" "1" \
    "$(printf '%s\n' "$OUT" | awk '$2=="/home" && $1 ~ /^UUID=/ {print $4}' | grep -c noatime)"
check "errors=remount-ro survived" "1" \
    "$(printf '%s\n' "$OUT" | awk '$2=="/home" && $1 ~ /^UUID=/ {print $4}' | grep -c 'errors=remount-ro')"
check "fsck pass field survived as 2" "2" \
    "$(printf '%s\n' "$OUT" | awk '$2=="/home" && $1 ~ /^UUID=/ {print $6}')"
check "the old /home's relatime was NOT carried over" "0" \
    "$(printf '%s\n' "$OUT" | awk '$2=="/home" && $1 ~ /^UUID=/ {print $4}' | grep -c relatime)"

echo "=== fixture group 3: idempotency ==="
# A second run must not produce a second /home line or re-comment anything.
OUT2="$(printf '%s\n' "$OUT" | rewrite_fstab "$OLD_UUID" "$NEW_UUID")"
check "re-running yields exactly one /home line" "1" \
    "$(printf '%s\n' "$OUT2" | awk '$2=="/home" && $1 ~ /^UUID=/ {c++} END{print c+0}')"
check "re-running is byte-identical (true idempotence)" "$OUT" "$OUT2"
check "re-running did not add a second rollback marker" "1" \
    "$(printf '%s\n' "$OUT2" | grep -c 'PHASE2-CUTOVER')"

echo "=== fixture group 4: the staging path in a comment must not be rewritten ==="
# This is why the function rebuilds fields explicitly instead of substituting in
# $0: a path appearing in a comment or an option string must never be touched.
COMMENT_FSTAB="$(cat <<EOF
UUID=$OLD_UUID /home ext4 defaults 0 2
# TODO: /mnt/jolhome-staging is the Phase 1 staging mount
UUID=$NEW_UUID /mnt/jolhome-staging ext4 defaults,noatime 0 2
EOF
)"
COUT="$(printf '%s\n' "$COMMENT_FSTAB" | rewrite_fstab "$OLD_UUID" "$NEW_UUID")"
check "the comment line is untouched" "1" \
    "$(printf '%s\n' "$COUT" | grep -c '^# TODO: /mnt/jolhome-staging is the Phase 1 staging mount$')"
check "the real staging line was still repurposed" "1" \
    "$(printf '%s\n' "$COUT" | awk '$2=="/home" && $1 ~ /^UUID=/ {print $1}' | grep -c "$NEW_UUID")"

echo "=== fixture group 5: unrelated lines are never modified ==="
check "the / line is unchanged" "1" \
    "$(printf '%s\n' "$OUT" | grep -c 'UUID=aaaaaaaa-0000-0000-0000-000000000003 / *ext4 errors=remount-ro 0 1')"
check "the /opt/jol line is unchanged" "1" \
    "$(printf '%s\n' "$OUT" | grep -c 'UUID=aaaaaaaa-0000-0000-0000-000000000004 /opt/jol *ext4 defaults 0 2')"
check "the header comment is unchanged" "1" \
    "$(printf '%s\n' "$OUT" | grep -c '^# /etc/fstab — synthetic fixture$')"

echo "=== fixture group 6: a wrong UUID must not match anything ==="
# Guards against the placeholder defect in the runbook's original §4.4: a UUID
# that matches nothing must leave the fstab unchanged rather than half-edit it.
WOUT="$(mk_fstab | rewrite_fstab "does-not-exist" "$NEW_UUID")"
# TWO lines mounting /home is the correct output of a deliberately dumb function
# given a UUID that matches nothing: the original stays active because it was
# never matched, and the staging line was still repurposed. The safety property
# lives in the CALLER's post-condition (group 7), not in the rewrite. Asserting 1
# here would have encoded a false expectation and hidden the guard's real job.
check "an unmatched old UUID leaves TWO /home lines — the caller must abort on this" "2" \
    "$(printf '%s\n' "$WOUT" | awk '$2=="/home" && $1 ~ /^UUID=/ {c++} END{print c+0}')"
check "an unmatched old UUID still repurposes staging (caller must pre-check)" "1" \
    "$(printf '%s\n' "$WOUT" | awk '$2=="/home" && $1 ~ /^UUID=/ {print $1}' | grep -c "$NEW_UUID")"
WOUT2="$(mk_fstab | rewrite_fstab "$OLD_UUID" "does-not-exist")"
check "an unmatched new UUID leaves /home commented AND unmounted — caller's guard must catch this" "0" \
    "$(printf '%s\n' "$WOUT2" | awk '$2=="/home" && $1 ~ /^UUID=/ {c++} END{print c+0}')"
check "…and the staging line is still present, so the fstab is recoverable" "1" \
    "$(printf '%s\n' "$WOUT2" | awk -v s="$STAGING" '$2==s && $1 ~ /^UUID=/ {c++} END{print c+0}')"

echo "=== fixture group 7: the caller's post-condition is what catches group 6 ==="
# rewrite_fstab is deliberately dumb. The script asserts on its OUTPUT — exactly
# one UUID line mounting /home — which is the check that turns fixture group 6's
# second case from a bricked boot into an abort. Reproduce that assertion here.
assert_one_home_line() {
    printf '%s\n' "$1" | awk -v m="/home" '$2 == m && $1 ~ /^UUID=/ {c++} END{exit (c+0 == 1 ? 0 : 1)}'
}
if assert_one_home_line "$OUT";  then ok  "post-condition accepts a correct rewrite"; else bad "post-condition rejected a correct rewrite"; fi
if assert_one_home_line "$WOUT2"; then bad "post-condition ACCEPTED a rewrite with no /home — the guard is dead"; else ok "post-condition rejects a rewrite that leaves no /home mounted"; fi
# The two-line case from group 6 is the one that would actually brick a boot:
# two filesystems declared at /home means the second silently shadows the first.
if assert_one_home_line "$WOUT"; then bad "post-condition ACCEPTED two /home lines — the guard is dead"; else ok "post-condition rejects a rewrite that leaves TWO /home lines"; fi
if printf '%s\n' "$OUT" | awk '$2=="/home" && $1 ~ /^UUID=/' | grep -q nofail; then
    bad "the rewritten /home line carries nofail"
else
    ok "the rewritten /home line does not carry nofail"
fi

echo "=== fixture group 8: custody_verdict — extraction is proven, not assumed ==="
# Same rule as rewrite_fstab: extract from the script under test, and ABORT if the
# extraction came back empty. A fixture group that silently extracts nothing is
# how gate 6's fixtures passed while testing nothing.
CFUNC="$(awk '/^custody_verdict\(\) \{/,/^\}/' "$TARGET")"
if [[ -z "$CFUNC" ]] || ! grep -q 'SECRET_RECORDED' <<<"$CFUNC"; then
    echo "extraction failed: custody_verdict not found between its markers in $TARGET"; exit 2
fi
eval "$CFUNC"

REF_UUID="4fc2ae29-3dd3-43c7-b43b-325ba9ed2690"
# A fixed "now" keeps the age branches deterministic rather than clock-dependent.
NOW="$(date -u -d '2026-11-05T16:00:00Z' +%s)"
FRESH_UTC="2026-11-05T15:00:00Z"

# Builds a complete, valid artifact; each fixture mutates exactly one field so a
# red fixture names the branch that broke instead of the whole gate.
att() { # att <utc> <luks_uuid> <slots> <verify> <location> <secret_recorded> [reachable]
    # `${7-yes}` and NOT `${7:-yes}`. The colon form replaces an explicitly passed
    # EMPTY string with the default too, which silently turned the "blank answer is
    # unattested" fixture into a PASS for the wrong reason: the helper had answered
    # the question on the operator's behalf. An empty answer has to stay empty.
    local reach="${7-yes}"
    printf 'schema=1\nutc=%s\nhost=ubuntu\nmapper=jolhome_crypt\nluks_uuid=%s\nkeyslot=1\nslots_total=%s\nverify=%s\nverify_cmd=cryptsetup luksOpen --test-passphrase\ncustody_location=%s\nreachable_without_home=%s\nattested_by=jol\nsecret_recorded=%s\n' \
        "$1" "$2" "$3" "$4" "$5" "$reach" "$6"
}
check "a complete fresh attestation PASSES" "PASS" \
    "$(att "$FRESH_UTC" "$REF_UUID" 2 PASS vaultwarden:sops-custody no | custody_verdict "$REF_UUID" "$NOW" 90)"
check "an empty artifact is EMPTY, not a silent pass" "EMPTY" \
    "$(printf '' | custody_verdict "$REF_UUID" "$NOW" 90)"

echo "=== fixture group 9: every rejection branch fires, one field at a time ==="
check "the keyslot was never verified -> NO_VERIFY_PASS" "NO_VERIFY_PASS" \
    "$(att "$FRESH_UTC" "$REF_UUID" 2 FAIL vaultwarden:sops-custody no | custody_verdict "$REF_UUID" "$NOW" 90)"
check "an unverified artifact that also leaks a secret is caught as the leak first" "SECRET_RECORDED" \
    "$(att "$FRESH_UTC" "$REF_UUID" 2 FAIL vaultwarden:sops-custody yes | custody_verdict "$REF_UUID" "$NOW" 90)"
check "secret_recorded=yes alone -> SECRET_RECORDED" "SECRET_RECORDED" \
    "$(att "$FRESH_UTC" "$REF_UUID" 2 PASS vaultwarden:sops-custody yes | custody_verdict "$REF_UUID" "$NOW" 90)"
check "a missing secret_recorded field fails closed, not permissively" "SECRET_RECORDED" \
    "$(printf 'utc=%s\nluks_uuid=%s\nslots_total=2\nverify=PASS\ncustody_location=x\n' "$FRESH_UTC" "$REF_UUID" | custody_verdict "$REF_UUID" "$NOW" 90)"
check "attestation for a DIFFERENT volume -> UUID_MISMATCH" "UUID_MISMATCH" \
    "$(att "$FRESH_UTC" "deadbeef-0000-0000-0000-000000000000" 2 PASS vaultwarden:sops-custody no | custody_verdict "$REF_UUID" "$NOW" 90)"
check "no crypttab reference UUID -> NO_REFERENCE_UUID (cannot skip)" "NO_REFERENCE_UUID" \
    "$(att "$FRESH_UTC" "$REF_UUID" 2 PASS vaultwarden:sops-custody no | custody_verdict "" "$NOW" 90)"
check "one keyslot means no recovery path -> SINGLE_SLOT" "SINGLE_SLOT" \
    "$(att "$FRESH_UTC" "$REF_UUID" 1 PASS vaultwarden:sops-custody no | custody_verdict "$REF_UUID" "$NOW" 90)"
check "a non-numeric slot count is refused, not read as zero" "BAD_SLOTS" \
    "$(att "$FRESH_UTC" "$REF_UUID" two PASS vaultwarden:sops-custody no | custody_verdict "$REF_UUID" "$NOW" 90)"
check "empty custody location -> NO_LOCATION" "NO_LOCATION" \
    "$(att "$FRESH_UTC" "$REF_UUID" 2 PASS '' no | custody_verdict "$REF_UUID" "$NOW" 90)"
# The credential has to survive the state it would be needed in. After the
# cutover the passphrase is typed at a boot prompt with no /home mounted, so a
# secret readable only from under /home is not a recovery path at all — and an
# artifact that never answered the question must not be read as an answer.
check "reachable_without_home=no -> OFFLINE_UNATTESTED" "OFFLINE_UNATTESTED" \
    "$(att "$FRESH_UTC" "$REF_UUID" 2 PASS vaultwarden:sops-custody no no | custody_verdict "$REF_UUID" "$NOW" 90)"
check "a blank answer is unattested, not assumed yes" "OFFLINE_UNATTESTED" \
    "$(att "$FRESH_UTC" "$REF_UUID" 2 PASS vaultwarden:sops-custody no '' | custody_verdict "$REF_UUID" "$NOW" 90)"
check "an artifact written before the field existed is refused, not grandfathered" "OFFLINE_UNATTESTED" \
    "$(printf 'utc=%s\nluks_uuid=%s\nslots_total=2\nverify=PASS\ncustody_location=x\nsecret_recorded=no\n' "$FRESH_UTC" "$REF_UUID" | custody_verdict "$REF_UUID" "$NOW" 90)"
check "a tz-hybrid stamp (no Z) -> BAD_STAMP" "BAD_STAMP" \
    "$(att '2026-11-05 15:00' "$REF_UUID" 2 PASS vaultwarden:sops-custody no | custody_verdict "$REF_UUID" "$NOW" 90)"
check "an attestation dated in the future -> FUTURE_STAMP" "FUTURE_STAMP" \
    "$(att '2026-12-01T00:00:00Z' "$REF_UUID" 2 PASS vaultwarden:sops-custody no | custody_verdict "$REF_UUID" "$NOW" 90)"

echo "=== fixture group 10: the age limit actually discriminates at the boundary ==="
# 89 days passes, 91 days fails, against a 90-day limit. Without both sides this is
# another vacuous gate: a limit that can never fire looks identical to a working one.
check "89 days old is still within a 90-day limit" "PASS" \
    "$(att '2026-08-08T16:00:00Z' "$REF_UUID" 2 PASS vaultwarden:sops-custody no | custody_verdict "$REF_UUID" "$NOW" 90)"
check "91 days old is STALE" "STALE" \
    "$(att '2026-08-06T16:00:00Z' "$REF_UUID" 2 PASS vaultwarden:sops-custody no | custody_verdict "$REF_UUID" "$NOW" 90)"
check "the limit is honoured when tightened to 1 day" "STALE" \
    "$(att '2026-11-03T16:00:00Z' "$REF_UUID" 2 PASS vaultwarden:sops-custody no | custody_verdict "$REF_UUID" "$NOW" 1)"

echo "=== fixture group 11: cross-file contract — the recorder writes what the gate parses ==="
# The dangerous direction: the gate reads a field the recorder stopped writing.
# That does not error, it silently degrades to a rejection branch forever, or worse
# to an empty value that a laxer branch accepts. Assert the subset relationship.
REC="$HERE/../record-jolhome-custody.sh"
if [[ ! -r "$REC" ]]; then
    bad "recorder $REC is missing — the custody contract cannot be checked"
else
    # Fields the gate reads, derived from its OWN case labels rather than
    # hardcoded here. Renaming a field in the gate then changes the expectation
    # instead of quietly keeping the fixture green — the same trap that let a
    # placeholder sed pattern pass as a working rewrite.
    PARSED="$(printf '%s\n' "$CFUNC" | awk '/^[ \t]*[a-z_]+\)[ \t]+v_/{ sub(/^[ \t]*/,""); sub(/\).*/,""); print }' | sort -u | tr '\n' ' ')"
    WRITTEN="$(grep -oE "printf '[a-z_]+=" "$REC" | sed "s/printf '//; s/=//" | sort -u | tr '\n' ' ')"
    check "the gate parses exactly the seven intended fields" \
        "custody_location luks_uuid reachable_without_home secret_recorded slots_total utc verify " "$PARSED"
    check "the gate parses no accidental eighth field" "7" "$(printf '%s' "$PARSED" | wc -w)"
    check "the recorder writes at least as many fields as the gate parses" "1" \
        "$(( $(printf '%s' "$WRITTEN" | wc -w) >= $(printf '%s' "$PARSED" | wc -w) ))"
    MISSING=''
    for f in $PARSED; do
        case " $WRITTEN " in
            *" $f "*) : ;;
            *) MISSING="$MISSING $f" ;;
        esac
    done
    check "every parsed field is written by the recorder (empty means all present)" "" "$MISSING"
fi

echo "=== fixture group 12: boot posture (t8) — a decision turned into a property ==="
BV="$(awk '/^boot_posture_verdict\(\) \{/,/^\}/' "$TARGET")"
if [[ -z "$BV" ]] || ! grep -q 'PROMPT_WITH_AUTOREBOOT' <<<"$BV"; then
    echo "extraction failed: boot_posture_verdict not found in $TARGET"; exit 2
fi
eval "$BV"
check "no crypttab entry is its own verdict, not 'prompt'" "NO_CRYPTTAB_ENTRY" \
    "$(boot_posture_verdict '' unset -)"
check "key=none with no unattended reboot -> prompt required, tolerated" "PROMPT_REQUIRED_NO_AUTOREBOOT" \
    "$(boot_posture_verdict 'luks' false -)"
check "key=none with unset reboot is still the tolerated case" "PROMPT_REQUIRED_NO_AUTOREBOOT" \
    "$(boot_posture_verdict 'luks' unset -)"
check "key=none AND apt rebooting itself -> the failing pair" "PROMPT_WITH_AUTOREBOOT" \
    "$(boot_posture_verdict 'luks' true 02:00)"
# Order matters: a TPM2 binding removes the prompt, so it must be decided BEFORE the
# reboot flag. Reversing these two branches would report a safely-unattended volume as
# a failure, i.e. a false alarm on the one configuration that is actually fine.
check "a TPM2 binding outranks the reboot flag" "UNATTENDED_OK_TPM2" \
    "$(boot_posture_verdict 'luks,tpm2-device=auto' true 02:00)"
check "an explicit tpm2 device path is also unattended-capable" "UNATTENDED_OK_TPM2" \
    "$(boot_posture_verdict 'luks,tpm2-device=/dev/tpmrm0' true -)"
check "a keyscript means no human is needed at boot" "UNATTENDED_OK_KEYSOURCE" \
    "$(boot_posture_verdict 'luks,keyscript=/usr/sbin/foo' true -)"
check "noauto is reported as a manual mount, not a prompt" "MANUAL_OR_OPTIONAL_MOUNT" \
    "$(boot_posture_verdict 'luks,noauto' false -)"
check "bare 'keyscript' text is not mistaken for an option token" "PROMPT_REQUIRED_NO_AUTOREBOOT" \
    "$(boot_posture_verdict 'luks' false -)"

echo "=== fixture group 13: reading apt config — comments must not count as settings ==="
ARS="$(awk '/^auto_reboot_setting\(\) \{/,/^\}/' "$TARGET")"
ART="$(awk '/^auto_reboot_time\(\) \{/,/^\}/' "$TARGET")"
if [[ -z "$ARS" ]] || [[ -z "$ART" ]]; then
    echo "extraction failed: auto_reboot_setting/time not found in $TARGET"; exit 2
fi
eval "$ARS"; eval "$ART"
CFG="$(mktemp -d)"; trap 'rm -rf "$CFG"' EXIT
aptcfg() { rm -rf "$CFG"; mkdir -p "$CFG"; printf '%s\n' "$1" > "$CFG/50unattended-upgrades"; }
# Bound for the sourced function, its only consumer; across the `.` the linter cannot
# see the use, so it reads as unused.
# shellcheck disable=SC2034
UU_CONFIG_DIR="$CFG"

# POSITIVE CONTROL FIRST. The first version of auto_reboot_setting had a regex that
# matched nothing, so EVERY case returned "unset" and most assertions passed as a side
# effect of the probe being dead. A negative is only worth anything after the same
# probe has been shown able to say yes.
aptcfg 'Unattended-Upgrade::Automatic-Reboot "true";'
check "PROBE ALIVE: a plainly-enabled directive reads as true" "true" "$(auto_reboot_setting)"

aptcfg '// Unattended-Upgrade::Automatic-Reboot "true";'
check "a COMMENTED-OUT 'true' must read as unset, not true" "unset" "$(auto_reboot_setting)"
aptcfg 'Unattended-Upgrade::Automatic-Reboot "true";'
check "an uncommented true is detected" "true" "$(auto_reboot_setting)"
aptcfg 'Unattended-Upgrade::Automatic-Reboot "false";'
check "an uncommented false is detected as false" "false" "$(auto_reboot_setting)"
aptcfg '//Unattended-Upgrade::Automatic-Reboot-Time "02:00";'
check "the -Time directive must never match the setting lookup" "unset" "$(auto_reboot_setting)"
aptcfg 'Unattended-Upgrade::Automatic-Reboot-Time "02:00";'
# POSITIVE CONTROL for the time reader too, for the same reason.
check "PROBE ALIVE: the reboot time is readable when set" "02:00" "$(auto_reboot_time)"
check "…and the setting itself stays unset when only the time is configured" "unset" "$(auto_reboot_setting)"
aptcfg '//Unattended-Upgrade::Automatic-Reboot-Time "02:00";'
check "a commented -Time yields no time either" "" "$(auto_reboot_time)"
aptcfg '// nothing enabled here'
check "comment-only file reads as unset" "unset" "$(auto_reboot_setting)"
rm -rf "$CFG"; mkdir -p "$CFG"
check "an empty config dir reads as unset, not false" "unset" "$(auto_reboot_setting)"
check "and no reboot time is invented" "" "$(auto_reboot_time)"

echo ""
echo "=== fixture group 14: fstab_source_uuid — the two forms this host uses at once ==="
SU="$(awk '/^fstab_source_uuid\(\) \{/,/^\}/' "$TARGET")"
if [[ -z "$SU" ]] || ! grep -q 'by-uuid' <<<"$SU"; then
    echo "extraction failed: fstab_source_uuid not found in $TARGET"; exit 2
fi
eval "$SU"
REAL_OLD="/dev/disk/by-uuid/cfe5c075-9637-4b8d-9912-d8e6acdc2472"
REAL_NEW="UUID=15325864-4913-4983-a8cb-d214aa33f516"
check "the curtin path form resolves" "cfe5c075-9637-4b8d-9912-d8e6acdc2472" "$(fstab_source_uuid "$REAL_OLD")"
check "the systemd UUID= form resolves" "15325864-4913-4983-a8cb-d214aa33f516" "$(fstab_source_uuid "$REAL_NEW")"
check "a bare uuid resolves to itself" "15325864-4913-4983-a8cb-d214aa33f516" "$(fstab_source_uuid '15325864-4913-4983-a8cb-d214aa33f516')"
# POSITIVE CONTROLS ABOVE, NEGATIVES BELOW. The first draft of this helper unrolled
# the character class by hand and the last group came out 10 characters instead of
# 12, which rejected EVERY real UUID on this host while accepting nothing at all —
# a gate that fails closed is still a gate that never lets the migration run.
check "a 10-char final group must be refused, not silently accepted" "REFUSED" \
    "$(fstab_source_uuid 'UUID=15325864-4913-4983-a8cb-d214aa33f5' >/dev/null 2>&1 && echo ACCEPTED || echo REFUSED)"
check "a 13-char final group must be refused" "REFUSED" \
    "$(fstab_source_uuid 'UUID=15325864-4913-4983-a8cb-d214aa33f5161' >/dev/null 2>&1 && echo ACCEPTED || echo REFUSED)"
check "a 12-char final group must be accepted" "ACCEPTED" \
    "$(fstab_source_uuid "$REAL_NEW" >/dev/null 2>&1 && echo ACCEPTED || echo REFUSED)"
for bad in 'LABEL=home' 'PARTUUID=12345678' '/dev/nvme1n1p7' '/dev/sda1' '' 'UUID=not-a-uuid'; do
    check "refuses the non-identity form [$bad]" "REFUSED" \
        "$(fstab_source_uuid "$bad" >/dev/null 2>&1 && echo ACCEPTED || echo REFUSED)"
done

echo "=== fixture group 15: the awk norm() inside rewrite_fstab must agree with bash ==="
# The rule is written twice because awk cannot call bash. That duplication is the
# risk this group exists to close: if the two drift, rewrite_fstab silently stops
# matching the very lines the resolver claims to have resolved.
NORM_AWK="$(awk '/^rewrite_fstab\(\) \{/,/^\}/' "$TARGET" | sed -n '/function norm(t)/,/^        }/p')"
ISUUID_AWK="$(awk '/^rewrite_fstab\(\) \{/,/^\}/' "$TARGET" | sed -n '/function is_uuid(t)/,/^        }/p')"
if [[ -z "$NORM_AWK" ]] || [[ -z "$ISUUID_AWK" ]]; then
    echo "extraction failed: norm()/is_uuid() not found inside rewrite_fstab"; exit 2
fi
# The two extracted functions and the main rule are joined with NEWLINES, not
# spaces. Joined with a space, line 5 becomes `} function is_uuid(t) {` — one
# rule's closing brace and a function definition on the same line, which mawk
# rejects. A rejected program prints nothing and exits, so the fixture would read
# as "awk disagrees" rather than "the harness never compiled".
AWK_NORM_PROG="$NORM_AWK
$ISUUID_AWK
{ normed = norm(\$1); if (is_uuid(normed)) { print normed } else { print \"REFUSED\" } }"
awk_norm() { # <token> — the same normalisation, run through the real awk source
    printf '%s\n' "$1" | awk "$AWK_NORM_PROG"
}
# The probe must be shown able to say NO before its NOs mean anything: an awk
# program that failed to compile returns empty for every input, which would have
# made all five "agree" checks below pass on garbage.
check "PROBE ALIVE: a non-identity token is refused by the awk path too" "REFUSED" "$(awk_norm '/dev/nvme1n1p7')"
check "PROBE ALIVE: awk norm() resolves the UUID= form" "15325864-4913-4983-a8cb-d214aa33f516" "$(awk_norm "$REAL_NEW")"
check "PROBE ALIVE: awk norm() resolves the by-uuid path form" "cfe5c075-9637-4b8d-9912-d8e6acdc2472" "$(awk_norm "$REAL_OLD")"
for tok in "$REAL_OLD" "$REAL_NEW" 'LABEL=home' '/dev/nvme1n1p7' 'UUID=15325864-4913-4983-a8cb-d214aa33f5'; do
    a="$(fstab_source_uuid "$tok" 2>/dev/null || echo REFUSED)"
    b="$(awk_norm "$tok")"
    check "bash and awk agree on [$tok]" "$a" "$b"
done

echo "=== fixture group 16: fstab_line_token against the real host shape ==="
FLT="$(awk '/^fstab_line_token\(\) \{/,/^\}/' "$TARGET")"
if [[ -z "$FLT" ]] || ! grep -q 'return 4' <<<"$FLT"; then
    echo "extraction failed: fstab_line_token not found in $TARGET"; exit 2
fi
eval "$FLT"
# Reproduces /etc/fstab lines 13-14 and 28 verbatim in shape, including the
# curtin COMMENT that names /home — the line that must never be counted.
curtin_fstab() { cat <<EOF
# /home was on /dev/nvme0n1p7 during curtin installation
$REAL_OLD /home ext4 defaults 0 1
$REAL_NEW /mnt/jolhome-staging ext4 defaults,noatime,errors=remount-ro 0 2
EOF
}
TOK="$(curtin_fstab | fstab_line_token /home)"; FRC=$?
check "the by-uuid /home line IS found (rc=0, not the old 0-match refusal)" "0" "$FRC"
check "and its token is the path form, unchanged" "$REAL_OLD" "$TOK"
check "the curtin comment naming /home is not counted as a mount" "1" \
    "$(curtin_fstab | awk -v m=/home '/^[[:space:]]*#/{next} $2==m{c++} END{print c+0}')"
check "the staging line resolves too" "$REAL_NEW" "$(curtin_fstab | fstab_line_token /mnt/jolhome-staging)"
check "a mount point with no line returns 3 (absent)" "3" \
    "$( (curtin_fstab | fstab_line_token /nope) >/dev/null 2>&1; echo $?)"
DUP_FSTAB="$(curtin_fstab; printf '%s\n' 'UUID=99999999-9999-9999-9999-999999999999 /home ext4 defaults 0 1')"
check "two live lines at /home return 4 (ambiguous), never a silent pick" "4" \
    "$( (printf '%s\n' "$DUP_FSTAB" | fstab_line_token /home) >/dev/null 2>&1; echo $?)"
# The stdin-exhaustion bug this suite caught on its first run: the helper reads
# the input twice, so buffering is load-bearing, not style.
check "reading stdin twice still yields the token, not an empty success" "$REAL_OLD" "$(curtin_fstab | fstab_line_token /home)"

echo "=== fixture group 17: rewrite against the mixed-form fstab — the shipped regression ==="
STAGING="/mnt/jolhome-staging"
OLD_UUID="cfe5c075-9637-4b8d-9912-d8e6acdc2472"
NEW_UUID="15325864-4913-4983-a8cb-d214aa33f516"
CHL="$(awk '/^count_home_lines\(\) \{/,/^\}/' "$TARGET")"
if [[ -z "$CHL" ]]; then echo "extraction failed: count_home_lines"; exit 2; fi
eval "$CHL"
MOUT="$(rewrite_fstab "$OLD_UUID" "$NEW_UUID" < <(curtin_fstab))"
check "exactly ONE live line mounts /home, counted across both source forms" "1" \
    "$(printf '%s\n' "$MOUT" | count_home_lines /home)"
check "nothing still mounts the staging path" "0" "$(printf '%s\n' "$MOUT" | count_home_lines /mnt/jolhome-staging)"
check "the retired by-uuid line is COMMENTED, not left live" "1" \
    "$(printf '%s\n' "$MOUT" | grep -c "^# $REAL_OLD /home")"
check "a rollback marker was written (absent means nothing matched)" "1" \
    "$(printf '%s\n' "$MOUT" | grep -c 'PHASE2-CUTOVER')"
check "the new live /home line carries the staging uuid" "$REAL_NEW" \
    "$(printf '%s\n' "$MOUT" | awk '$2=="/home" && !/^#/{print $1}')"
check "the new line kept noatime and errors=remount-ro from the staging line" "1" \
    "$(printf '%s\n' "$MOUT" | awk '$2=="/home" && !/^#/' | grep -c 'noatime,errors=remount-ro')"
MOUT2="$(printf '%s\n' "$MOUT" | rewrite_fstab "$OLD_UUID" "$NEW_UUID")"
check "re-running is byte-identical (the commented line must not be re-matched)" "$MOUT" "$MOUT2"

echo "=== fixture group 18: the OLD post-condition's blind spot is now impossible ==="
# Measured on the real host before the fix: rewrite_fstab fed the by-uuid token
# left TWO live lines mounting /home, and the guard counted only /^UUID=/ lines,
# saw exactly 1, and PASSED. A fix to the resolver alone would have shipped a
# shadowed mount behind a green gate. This fixture builds the broken output
# directly and asserts the new counter sees it.
BLIND="$(cat <<EOF
$REAL_OLD /home ext4 defaults 0 1
UUID=$NEW_UUID /home ext4 defaults,noatime 0 2
EOF
)"
check "the old /^UUID=/ filter would have said 1 (proving the blind spot was real)" "1" \
    "$(printf '%s\n' "$BLIND" | awk '$2=="/home" && $1 ~ /^UUID=/{c++} END{print c+0}')"
check "count_home_lines says 2 and the cutover must abort" "2" \
    "$(printf '%s\n' "$BLIND" | count_home_lines /home)"

echo "=== fixture group 19: quiescence_verdict — every branch, one input at a time ==="
QV="$(awk '/^quiescence_verdict\(\) \{/,/^\}/' "$TARGET")"
if [[ -z "$QV" ]] || ! grep -q 'BUSY_PROCS_BOUND' <<<"$QV"; then
    echo "extraction failed: quiescence_verdict not found in $TARGET"; exit 2
fi
eval "$QV"
check "the correct shape: no bound procs, no sessions, rescue, read-only offline" "OK_OFFLINE_RO" \
    "$(quiescence_verdict 0 0 0 true offline-ro)"
check "a remounted read-write /home with nothing open is still a live source" "LIVE_RW_SOURCE" \
    "$(quiescence_verdict 0 0 0 true live-rw)"
check "remounted ro at /home is acceptable" "OK_READONLY_MOUNT" \
    "$(quiescence_verdict 0 0 0 true live-ro)"
check "one process bound to the source blocks the copy" "BUSY_PROCS_BOUND" \
    "$(quiescence_verdict 1 0 0 true live-ro)"
check "139 bound procs (today's real reading) blocks it too" "BUSY_PROCS_BOUND" \
    "$(quiescence_verdict 139 0 0 true live-rw)"
check "a login session blocks it even with zero bound procs" "SESSIONS_ACTIVE" \
    "$(quiescence_verdict 0 1 0 true live-ro)"
check "not being in rescue blocks it — the count alone is not enough" "NOT_RESCUE" \
    "$(quiescence_verdict 0 0 0 false live-ro)"
check "a nested mount outranks busyness" "NESTED_MOUNTS" \
    "$(quiescence_verdict 50 4 2 true live-rw)"
check "no source at all is its own finding, not a zero" "SRC_ABSENT" \
    "$(quiescence_verdict 0 0 0 true absent)"
check "an unmeasurable proc count is UNMEASURED, never read as 0" "UNMEASURED_PROCS" \
    "$(quiescence_verdict '' 0 0 true live-ro)"
check "'unknown' from a missing systemctl is UNMEASURED, not false" "UNMEASURED_PROCS" \
    "$(quiescence_verdict unknown 0 0 true live-ro)"
check "an unmeasurable session count is UNMEASURED, not zero" "UNMEASURED_SESSIONS" \
    "$(quiescence_verdict 0 UNMEASURED 0 true live-ro)"
check "an unmeasurable nested count is UNMEASURED, not zero" "UNMEASURED_NESTED" \
    "$(quiescence_verdict 0 0 UNMEASURED true live-ro)"
check "an unrecognised source state is refused, not defaulted" "UNKNOWN_SOURCE_STATE" \
    "$(quiescence_verdict 0 0 0 true weird)"

echo "=== fixture group 20: destination_verdict — resume, orphan, and foreign data ==="
DV="$(awk '/^destination_verdict\(\) \{/,/^\}/' "$TARGET")"
if [[ -z "$DV" ]] || ! grep -q 'ORPHAN_PARTIAL' <<<"$DV"; then
    echo "extraction failed: destination_verdict not found in $TARGET"; exit 2
fi
eval "$DV"
check "an empty destination receives the copy" "OK_EMPTY" "$(destination_verdict 0 0 absent 0)"
check "a partial copy WITH a marker and RESUME=1 resumes" "OK_RESUME" "$(destination_verdict 0 2 present 1)"
check "the same partial copy WITHOUT RESUME=1 is refused, not silently merged" "RESUME_NOT_AUTHORIZED" \
    "$(destination_verdict 0 2 present 0)"
check "a partial copy with NO marker cannot be attributed to this script" "ORPHAN_PARTIAL" \
    "$(destination_verdict 0 2 absent 1)"
check "RESUME=1 does not license foreign data" "FOREIGN_DATA" "$(destination_verdict 1 0 present 1)"
check "one foreign entry outranks everything else" "FOREIGN_DATA" "$(destination_verdict 1 9 present 1)"
check "a corrupt marker is its own finding, not 'absent'" "MARKER_CORRUPT" "$(destination_verdict 0 3 corrupt 1)"
check "a marker with nothing behind it is just an empty tree" "OK_EMPTY" "$(destination_verdict 0 0 present 0)"
check "a non-numeric foreign count is refused, not read as zero" "BAD_FOREIGN_COUNT" "$(destination_verdict x 0 absent 0)"

echo "=== fixture group 21: count_verdict — the exactness the old 'dst >= src' lacked ==="
CVF="$(awk '/^count_verdict\(\) \{/,/^\}/' "$TARGET")"
if [[ -z "$CVF" ]] || ! grep -q 'SHORT' <<<"$CVF"; then
    echo "extraction failed: count_verdict not found in $TARGET"; exit 2
fi
eval "$CVF"
# The counts handed in are normalised AT THE PROBE, so the expectation is exact
# equality. An earlier draft of count_verdict ALSO added one for a destination-only
# lost+found — double-counting the entry the probe had already removed. That made a
# perfect copy of a source with no lost+found read as SHORT and abort. Group 22
# proves the exclusion happens; this group proves the decision no longer re-does it.
check "exact match passes" "PASS|5|5" "$(count_verdict 5 5)"
check "one missing destination entry is SHORT" "SHORT|4|5" "$(count_verdict 5 4)"
check "a zero destination after a claimed copy is SHORT" "SHORT|0|10" "$(count_verdict 10 0)"
check "one extra destination entry is EXTRA, never excused" "EXTRA|6|5" "$(count_verdict 5 6)"
# The old rule, reproduced on the tree that defeated it: half the source missing,
# one stray directory gained. dst >= src held, so the gate PASSED.
check "OLD RULE WOULD PASS this: dst>=src while entries were lost AND gained" "1" \
    "$(( 3 >= 2 ))"
check "NEW RULE catches it as EXTRA (3 against 2)" "EXTRA|3|2" "$(count_verdict 2 3)"
check "a non-numeric source count is refused" "BAD_SRC_COUNT" "$(count_verdict '' 5)"
check "a non-numeric destination count is refused" "BAD_DST_COUNT" "$(count_verdict 5 x)"

echo "=== fixture group 22: structure manifest — lost+found, hard links, symlinks ==="
# The metadata comparison this replaces refused a byte-perfect copy because
# lost+found is generated by mkfs and exists on one side only (measured: 1 diff
# line, 2-directory fixture). It was fixed by excluding the entry at the probe
# rather than by excusing it in a decision function — so this group tests the
# PROBE, and group 21 then only has to decide about real entries.
# shellcheck disable=SC2034  # read by the eval'd builders below
STATE_MARKER_NAME=".jol-home-migration-state"
BSM="$(awk '/^build_structure_manifest\(\) \{/,/^\}/' "$TARGET")"
# The sentinel is a string that MUST be in the function, checked so a failed
# extraction aborts rather than testing nothing. It must be chosen from what the
# code actually says: an earlier needle here looked for the word "link", which the
# function spells as the printf field %n, so a perfectly good extraction was
# reported as "not found" — a harness that fails for the wrong reason teaches the
# reader to distrust every failure it prints.
if [[ -z "$BSM" ]] || ! grep -q -- '-printf' <<<"$BSM" || ! grep -q 'lost+found' <<<"$BSM"; then
    echo "extraction failed: build_structure_manifest not found in $TARGET"; exit 2
fi
eval "$BSM"
SL=$(mktemp -d); trap 'rm -rf "$SL" "${CM:-}" "${MDIR:-}"' EXIT
mkdir -p "$SL/src/jol" "$SL/dst/jol" "$SL/dst/lost+found"
chmod 700 "$SL/dst/lost+found"
echo same > "$SL/src/jol/a"; echo same > "$SL/dst/jol/a"
sm="$(build_structure_manifest "$SL/src" | sort)"
dm="$(build_structure_manifest "$SL/dst" | sort)"
check "PROBE ALIVE: the source manifest lists its one entry" "1" "$(printf '%s\n' "$sm" | grep -c 'jol/a')"
check "a destination-only lost+found does NOT appear in its manifest" "0" "$(printf '%s\n' "$dm" | grep -c 'lost+found')"
check "so a byte-perfect copy with a destination-only lost+found now compares equal" "0" \
    "$(diff <(printf '%s\n' "$sm") <(printf '%s\n' "$dm") | grep -c '^[<>]' || true)"
mkdir -p "$SL/dst/stray"
check "…and one unexpected destination directory IS seen" "1" \
    "$(diff <(printf '%s\n' "$sm") <(build_structure_manifest "$SL/dst" | sort) | grep -c '^> .*stray')"
rm -rf "$SL/dst/stray"

# Hard links: the failure NO other check in this script can see. Same path set,
# same modes, same owners, same contents, same entry count — only the link count
# differs, and -H collapsed it into two independent files.
ln "$SL/src/jol/a" "$SL/src/jol/b"          # two names, one inode on the source
echo same > "$SL/dst/jol/b"                   # two inodes on the destination
sm="$(build_structure_manifest "$SL/src" | sort)"
dm="$(build_structure_manifest "$SL/dst" | sort)"
check "PROBE ALIVE: source jol/b carries link count 2" "1" "$(printf '%s\n' "$sm" | grep -c 'jol/b.*2')"
check "a COLLAPSED HARD LINK is detected by the structure manifest" "2" \
    "$(diff <(printf '%s\n' "$sm") <(printf '%s\n' "$dm") | grep -c '^[<>].*jol/b')"
check "…while the entry count is IDENTICAL on both sides (so 2/6 alone would pass)" "equal" \
    "$([[ $(printf '%s\n' "$sm" | grep -c .) == $(printf '%s\n' "$dm" | grep -c .) ]] && echo equal || echo differs)"
ln -sf ../elsewhere "$SL/dst/jol/b" 2>/dev/null; rm -f "$SL/src/jol/b" "$SL/dst/jol/b"

# Symlink targets are compared without following them.
ln -s /nowhere "$SL/src/jol/link"; ln -s /elsewhere "$SL/dst/jol/link"
check "a changed symlink TARGET is a structure difference (one row each side)" "2" \
    "$(diff <(build_structure_manifest "$SL/src" | sort) <(build_structure_manifest "$SL/dst" | sort) | grep -c 'link')"
check "a missing directory is an error, not an empty manifest that matches" "1" \
    "$(build_structure_manifest "$SL/nonexistent" >/dev/null 2>&1; echo $?)"

echo "=== fixture group 22b: ACLs and xattrs are MEASURED, not assumed ==="
DVF="$(awk '/^diff_verdict\(\) \{/,/^\}/' "$TARGET")"
if [[ -z "$DVF" ]]; then echo "extraction failed: diff_verdict"; exit 2; fi
eval "$DVF"
BAM="$(awk '/^build_acl_manifest\(\) \{/,/^\}/' "$TARGET")"
BXM="$(awk '/^build_xattr_manifest\(\) \{/,/^\}/' "$TARGET")"
if [[ -z "$BAM" ]] || [[ -z "$BXM" ]]; then
    echo "extraction failed: build_acl_manifest/build_xattr_manifest"; exit 2
fi
eval "$BAM"; eval "$BXM"
if command -v getfacl >/dev/null 2>&1 && command -v setfacl >/dev/null 2>&1; then
    mkdir -p "$SL/a2" "$SL/b2"
    echo x > "$SL/a2/f"; echo x > "$SL/b2/f"
    # POSITIVE CONTROL FIRST, and it is the one that caught the bug in this very
    # builder: the draft passed `-x`, which this host's getfacl rejects with rc=2,
    # and `2>/dev/null` turned that into an EMPTY dump. Two empty dumps compare
    # equal, so "ACLs identical" was reported about a tree nobody had read.
    check "PROBE ALIVE: the ACL dump is not empty (one record for the dir, one for the file)" "2" \
        "$(build_acl_manifest "$SL/a2" | grep -c .)"
    check "PROBE ALIVE: identical trees give identical ACL dumps" "0" \
        "$(diff <(build_acl_manifest "$SL/a2") <(build_acl_manifest "$SL/b2") | grep -c '^[<>]' || true)"
    setfacl -m u:nobody:rw "$SL/a2/f"
    check "an ACL present on one side IS detected" "1" \
        "$(diff <(build_acl_manifest "$SL/a2") <(build_acl_manifest "$SL/b2") | grep -c 'nobody')"
    check "the ACL dump keeps per-entry attribution (no --omit-header)" "1" \
        "$(build_acl_manifest "$SL/a2" | grep -c '^# file: \./f')"
    check "…and it resolves the root itself as ./, not as an absolute temp path" "1" \
        "$(build_acl_manifest "$SL/a2" | grep -c '^# file: \.\\n')"
    check "the builder's exit status is 0 on a readable tree" "0" \
        "$(build_acl_manifest "$SL/a2" >/dev/null 2>&1; echo $?)"
else
    check "getfacl absent — the builder must return 127, not an empty success" "127" \
        "$(build_acl_manifest "$SL" >/dev/null 2>&1; echo $?)"
fi
# The xattr builder must never let "cannot read" look like "nothing to read".
check "xattr builder refuses a missing directory rather than emitting empty" "1" \
    "$(build_xattr_manifest "$SL/nonexistent" >/dev/null 2>&1; echo $?)"
check "xattr builder on a real tree runs to completion" "0" \
    "$(build_xattr_manifest "$SL/src" >/dev/null 2>&1; echo $?)"

echo "=== fixture group 23: content manifests catch what size+mtime cannot ==="
BCM="$(awk '/^build_content_manifest\(\) \{/,/^\}/' "$TARGET")"
if [[ -z "$BCM" ]] || ! grep -q 'sha256sum' <<<"$BCM"; then
    echo "extraction failed: build_content_manifest not found in $TARGET"; exit 2
fi
eval "$BCM"
# shellcheck disable=SC2034  # read by the eval'd helpers below
STATE_MARKER_NAME=".jol-home-migration-state"
CM=$(mktemp -d); trap 'rm -rf "$CM"' EXIT
mkdir -p "$CM/src/jol" "$CM/dst/jol" "$CM/dst/lost+found"
printf 'aaaa\n' > "$CM/src/jol/same-size.txt"
printf 'aaaa\n' > "$CM/dst/jol/same-size.txt"
# Same size, same mtime, different bytes — the exact case rsync's default
# size+mtime heuristic is blind to, and the case the old verify 1/4 shipped.
printf 'bbbb\n' > "$CM/src/jol/corrupt.txt"
printf 'cccc\n' > "$CM/dst/jol/corrupt.txt"
touch -d '2026-11-01T00:00:00' "$CM/src/jol/corrupt.txt" "$CM/dst/jol/corrupt.txt"
chmod 700 "$CM/dst/lost+found"
METADATA_BLIND="$(rsync -aHAXn --numeric-ids --out-format='%n' "$CM/src/" "$CM/dst/" 2>/dev/null | grep -c . || true)"
CHECKSUM_SEES="$(rsync -aHAXnc --numeric-ids --out-format='%n' "$CM/src/" "$CM/dst/" 2>/dev/null | grep -c . || true)"
check "PROOF the old gate was blind: size+mtime reports 0 differing entries" "0" "$METADATA_BLIND"
check "and content mode reports the one file that actually differs" "1" "$CHECKSUM_SEES"
SM_M="$(build_content_manifest "$CM/src" | sort)"; DM_M="$(build_content_manifest "$CM/dst" | sort)"
check "the manifest diff finds it where the metadata gate did not" "DIFFER|2" \
    "$(diff <(printf '%s\n' "$SM_M") <(printf '%s\n' "$DM_M") | diff_verdict 0)"
check "manifest paths are relative, so the two trees are comparable at all" "1" \
    "$(printf '%s\n' "$SM_M" | grep -c '^\S*  \./jol/corrupt.txt$')"
check "lost+found is excluded from the destination manifest" "0" \
    "$(printf '%s\n' "$DM_M" | grep -c 'lost+found')"
# Symlink targets are compared without following them.
ln -s /nowhere "$CM/src/jol/dangling"; ln -s /elsewhere "$CM/dst/jol/dangling"
check "a changed symlink TARGET is a manifest difference (one row each side)" "2" \
    "$(diff <(build_content_manifest "$CM/src" | sort) <(build_content_manifest "$CM/dst" | sort) | grep -c 'dangling')"
check "a missing manifest directory is an error, not an empty pass" "1" \
    "$(build_content_manifest "$CM/nonexistent" >/dev/null 2>&1; echo $?)"

echo "=== fixture group 24: measure_destination against real temporary trees ==="
MD="$(awk '/^measure_destination\(\) \{/,/^\}/' "$TARGET")"
MS="$(awk '/^marker_state\(\) \{/,/^\}/' "$TARGET")"
if [[ -z "$MD" ]] || [[ -z "$MS" ]]; then echo "extraction failed: measure_destination/marker_state"; exit 2; fi
eval "$MD"; eval "$MS"
# Bound explicitly, exactly as STAGING is above: measure_destination reads the
# same globals the script sets at its top, and under `set -u` an unbound RESUME
# aborts the call and leaves D_VERDICT empty — which reads as a wrong verdict
# rather than as a harness that never finished running.
# shellcheck disable=SC2034  # consumed by the eval'd function above
RESUME=0
MDIR=$(mktemp -d); trap 'rm -rf "$MDIR" "$CM"' EXIT
mkdir -p "$MDIR/src/jol" "$MDIR/src/testuser" "$MDIR/dst/lost+found"
check "a genuinely empty destination is OK_EMPTY" "OK_EMPTY" \
    "$(measure_destination "$MDIR/dst" "$MDIR/src" >/dev/null; echo "$D_VERDICT")"
cp -a "$MDIR/src/jol" "$MDIR/dst/"
check "a partial copy with no marker is ORPHAN_PARTIAL, not a merge candidate" "ORPHAN_PARTIAL" \
    "$(measure_destination "$MDIR/dst" "$MDIR/src" >/dev/null; echo "$D_VERDICT")"
printf 'schema=1\nsrc_uuid=abc\n' > "$MDIR/dst/.jol-home-migration-state"
check "the same tree WITH a valid marker is resumable only when RESUME names it" "RESUME_NOT_AUTHORIZED" \
    "$(measure_destination "$MDIR/dst" "$MDIR/src" >/dev/null; echo "$D_VERDICT")"
RESUME=1
check "…and it resumes once the operator says so" "OK_RESUME" \
    "$(measure_destination "$MDIR/dst" "$MDIR/src" >/dev/null; echo "$D_VERDICT")"
mkdir -p "$MDIR/dst/foreign-app"
check "one foreign directory is FOREIGN_DATA even mid-resume" "FOREIGN_DATA" \
    "$(measure_destination "$MDIR/dst" "$MDIR/src" >/dev/null; echo "$D_VERDICT")"
# shellcheck disable=SC2034  # the eval'd measure_destination reads it on every call
RESUME=0
# The foreign directory has to go before the next case, or the branch that fires
# is still FOREIGN_DATA and the corrupt-marker case is never reached. An ordering
# mistake in a fixture reads as a broken gate, which is worse.
rm -rf "$MDIR/dst/foreign-app"
check "a marker file that is not ours is CORRUPT, not treated as absent" "MARKER_CORRUPT" \
    "$(printf 'garbage\n' > "$MDIR/dst/.jol-home-migration-state"; measure_destination "$MDIR/dst" "$MDIR/src" >/dev/null; echo "$D_VERDICT")"
rm -f "$MDIR/dst/.jol-home-migration-state"; rm -rf "$MDIR/dst/jol"
check "back to empty, it is OK_EMPTY again" "OK_EMPTY" \
    "$(measure_destination "$MDIR/dst" "$MDIR/src" >/dev/null; echo "$D_VERDICT")"


echo "=== fixture group 25: hard-link EQUIVALENCE GROUPS, not just counts ==="
HLG="$(awk '/^build_hardlink_groups\(\) \{/,/^\}/' "$TARGET")"
if [[ -z "$HLG" ]] || ! grep -q '%i' <<<"$HLG"; then
    echo "extraction failed: build_hardlink_groups not found in $TARGET"; exit 2
fi
eval "$HLG"
# shellcheck disable=SC2034  # read by the eval'd builders
STATE_MARKER_NAME=".jol-home-migration-state"
HL=$(mktemp -d); trap 'rm -rf "$HL" "${SL:-}" "${CM:-}" "${MDIR:-}"' EXIT
mkdir -p "$HL/s/a" "$HL/s/b" "$HL/ok"
SAME=identical-payload
printf '%s\n' "$SAME" > "$HL/s/a/f1"; printf '%s\n' "$SAME" > "$HL/s/b/f2"
ln "$HL/s/a/f1" "$HL/s/a/f1b"; ln "$HL/s/b/f2" "$HL/s/b/f2b"
# The case the previous five checks could not see, reproduced exactly: four files,
# identical content, link count 2 on every one of them on BOTH sides, and a
# DIFFERENT partition. Keying groups by (hash, nlink) collapsed all four into one
# row on both sides and passed. Keying by inode and comparing path sets does not.
# cp -a preserves the two original groups; deleting only the two SECOND names and
# re-linking each onto the OTHER group's survivor crosses the partition while
# leaving every nlink at 2 and every content byte identical.
mkdir -p "$HL/x/a" "$HL/x/b"
cp -a "$HL/s/." "$HL/x/"
rm "$HL/x/a/f1b" "$HL/x/b/f2b"
ln "$HL/x/a/f1" "$HL/x/b/f2b"
ln "$HL/x/b/f2" "$HL/x/a/f1b"
check "PROBE ALIVE: the source partitions into 2 groups" "2" \
    "$(build_hardlink_groups "$HL/s" | grep -c '^HLINK')"
check "the crossed re-pairing also has 2 groups and every count is still 2" "2" \
    "$(build_hardlink_groups "$HL/x" | grep -c '^HLINK')"
check "…so a count-only comparison cannot tell them apart" "equal" \
    "$([[ "$(build_hardlink_groups "$HL/s" | grep -c .)" == "$(build_hardlink_groups "$HL/x" | grep -c .)" ]] && echo equal || echo differs)"
check "the PATH SETS differ and the check says so" "4" \
    "$(diff <(build_hardlink_groups "$HL/s") <(build_hardlink_groups "$HL/x") | grep -c '^[<>]')"
# A faithful copy must be silent, or the gate is just noise.
rsync -aHAXSX --numeric-ids "$HL/s/" "$HL/ok/"
check "a real rsync -H copy produces ZERO group differences (no false positive)" "0" \
    "$(diff <(build_hardlink_groups "$HL/s") <(build_hardlink_groups "$HL/ok") | grep -c '^[<>]' || true)"
check "…and the honest copy really did preserve the pairing, not just the counts" "2" \
    "$(build_hardlink_groups "$HL/ok" | grep -c '^HLINK')"
# A collapsed group is what rsync without -H produces: same paths, same content,
# nlink 1 everywhere, so the destination has NO groups where the source has two.
mkdir -p "$HL/coll/a" "$HL/coll/b"
cp "$HL/s/a/f1"  "$HL/coll/a/f1";  cp "$HL/s/a/f1b" "$HL/coll/a/f1b"
cp "$HL/s/b/f2"  "$HL/coll/b/f2";  cp "$HL/s/b/f2b" "$HL/coll/b/f2b"
check "a fully collapsed tree reports 0 groups where the source reports 2" "0" \
    "$(build_hardlink_groups "$HL/coll" | grep -c '^HLINK' || true)"
check "…and the group comparison catches the absence" "2" \
    "$(diff <(build_hardlink_groups "$HL/s") <(build_hardlink_groups "$HL/coll") | grep -c '^<')"
check "a missing tree is an error, not an empty group list" "1" \
    "$(build_hardlink_groups "$HL/nonexistent" >/dev/null 2>&1; echo $?)"

echo "=== fixture group 26: path characters are guarded before any work ==="
PIS="$(awk '/^path_is_safe_to_reason_about\(\) \{/,/^\}/' "$TARGET")"
if [[ -z "$PIS" ]]; then echo "extraction failed: path_is_safe_to_reason_about"; exit 2; fi
eval "$PIS"
# Spaces are FINE and are not rejected, because every consumer here reads whole
# lines or NUL records. A newline is not fine: it splits one mount into two rows
# in findmnt and df output, which is how a nested mount would slip past the guard
# that exists to refuse it. Refusing is honest; claiming to parse it is not.
check "an ordinary path is accepted" "0" "$(path_is_safe_to_reason_about STAGING /mnt/jolhome-staging >/dev/null 2>&1; echo $?)"
check "a path containing SPACES is accepted" "0" "$(path_is_safe_to_reason_about STAGING '/mnt/my home' >/dev/null 2>&1; echo $?)"
check "a path containing a NEWLINE is rejected" "1" "$(path_is_safe_to_reason_about STAGING "$(printf 'a\nb')" >/dev/null 2>&1; echo $?)"
check "an empty path is rejected, not silently allowed" "1" "$(path_is_safe_to_reason_about STAGING '' >/dev/null 2>&1; echo $?)"
check "the rejection names which label was bad" "1" "$(path_is_safe_to_reason_about COPY_SRC "$(printf 'x\ny')" 2>&1 | grep -c 'COPY_SRC')"

echo "=== fixture group 27: df is read in a format that cannot wrap ==="
DFB="$(awk '/^df_bytes\(\) \{/,/^\}/' "$TARGET")"
DFK="$(awk '/^df_kib\(\) \{/,/^\}/' "$TARGET")"
if [[ -z "$DFB" ]] || [[ -z "$DFK" ]]; then echo "extraction failed: df_bytes/df_kib"; exit 2; fi
eval "$DFB"; eval "$DFK"
# A df that wrapped the device name onto its own line — what plain `df` does for a
# long source, and what `| tail -1` then read as the data row. The NR==2 && NF>=4
# guard must skip the continuation and yield nothing rather than garbage.
# What is actually being asserted is that the code ASKS for the format that
# cannot wrap. `df -P` is specified to keep one filesystem on one line; plain
# `df -B1 --output=...` is not, and `| tail -1` then reads the continuation as
# the data row. A stub that ignores -P and emits a wrapped row would be testing
# the stub, not the caller, so the argv is captured and checked instead.
# The argv goes to a FILE. df_bytes runs df inside $( ... ), so a variable
# assignment there lands in a subshell and the parent reads an empty string —
# which would have made every assertion below compare "" against -P and report a
# code failure that was really the harness losing its own evidence.
DFLOG="$HL/dfargv"
: > "$DFLOG"
# SC2317: reached indirectly — the production df_bytes/df_kib eval'd above call
# `df` by name, which shellcheck cannot follow. The assertion right after proves
# the call happened, so an actually-unreachable stub could not stay green.
# shellcheck disable=SC2317
df() { printf '%s\n' "$*" >> "$DFLOG"; printf 'Filesystem     1-blocks Used Available Use%% Mounted\n/dev/sda1 1000 300 700 30%% /mnt\n'; }
df_bytes /mnt >/dev/null
check "df_bytes requests POSIX one-line format" "yes" \
    "$(grep -q -- '-P' "$DFLOG" && echo yes || echo "no (got: $(tr '\n' ';' < "$DFLOG"))")"
check "df_bytes requests byte units" "yes" \
    "$(grep -q -- '-B1' "$DFLOG" && echo yes || echo "no (got: $(tr '\n' ';' < "$DFLOG"))")"
: > "$DFLOG"
df_kib /mnt used >/dev/null
check "df_kib also requests POSIX format" "yes" \
    "$(grep -q -- '-P' "$DFLOG" && echo yes || echo "no (got: $(tr '\n' ';' < "$DFLOG"))")"

# A row that does not have the four numeric-plus columns a POSIX row must have is
# refused outright, not partially parsed. This is the guard that turns a truncated
# or unexpected df response into "could not read" rather than a plausible zero.
# shellcheck disable=SC2317  # same indirect reach as above
df() { printf 'Filesystem     1-blocks\n/dev/sda1\n'; }
check "a short df row yields empty, not a zero that reads as healthy" "" "$(df_bytes /mnt)"
# shellcheck disable=SC2317  # same indirect reach as above
df() { printf 'Filesystem     1-blocks Used Available Use%% Mounted\n/dev/sda1 1000 300 700 30%% /mnt\n'; }
check "a well-formed POSIX row parses into size used avail" "1000 300 700" "$(df_bytes /mnt)"
# shellcheck disable=SC2317  # same indirect reach as above
df() { printf 'Filesystem 1024-blocks Used Available Capacity Mounted\n/dev/sda1 1000 300 700 30%% /mnt\n'; }
check "df_kib used reads the Used column" "300" "$(df_kib /mnt used)"
check "df_kib avail reads the Available column" "700" "$(df_kib /mnt avail)"
unset -f df

echo "=== fixture group 28: --check-attestation is the gate's real interface ==="
CA=$(mktemp -d); trap 'rm -rf "$CA" "${HL:-}" "${SL:-}" "${CM:-}" "${MDIR:-}"' EXIT
mk_art() { # <file> <luks-uuid> <reachable> <verify>
    printf 'schema=1\nutc=%s\nmapper=jolhome_crypt\nluks_uuid=%s\nkeyslot=1\nslots_total=2\nverify=%s\ncustody_location=vaultwarden:sops-custody\nreachable_without_home=%s\nsecret_recorded=no\n' \
        "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "$2" "$4" "$3" > "$1"
}
REF="4fc2ae29-3dd3-43c7-b43b-325ba9ed2690"
printf 'jolhome_crypt UUID=%s none luks\n' "$REF" > "$CA/crypttab"
run_ca() { CRYPTTAB="$CA/crypttab" bash "$TARGET" --check-attestation "$1" 2>/dev/null; }
ca_rc()  { CRYPTTAB="$CA/crypttab" bash "$TARGET" --check-attestation "$1" >/dev/null 2>&1; echo $?; }
mk_art "$CA/pass" "$REF" yes PASS
check "a complete artifact answers PASS" "PASS" "$(run_ca "$CA/pass")"
check "…with exit 0" "0" "$(ca_rc "$CA/pass")"
mk_art "$CA/noreach" "$REF" no PASS
check "reachable_without_home=no is refused by the SAME interface" "OFFLINE_UNATTESTED" "$(run_ca "$CA/noreach")"
check "…and exits 1, not 2 — it was read, it just does not satisfy the gate" "1" "$(ca_rc "$CA/noreach")"
mk_art "$CA/wrongvol" "deadbeef-0000-0000-0000-000000000000" yes PASS
check "an artifact bound to a different volume is refused" "UUID_MISMATCH" "$(run_ca "$CA/wrongvol")"
check "/dev/null answers EMPTY (this is the resolver's liveness probe)" "EMPTY" "$(run_ca /dev/null)"
check "…with exit 1" "1" "$(ca_rc /dev/null)"
check "a nonexistent path exits 2, which is NOT the same as 'no attestation'" "2" "$(ca_rc "$CA/absent")"
check "…and says UNREADABLE rather than guessing" "UNREADABLE" \
    "$(CRYPTTAB="$CA/crypttab" bash "$TARGET" --check-attestation "$CA/absent" 2>&1 >/dev/null)"
check "no path argument at all exits 2" "2" \
    "$(CRYPTTAB="$CA/crypttab" bash "$TARGET" --check-attestation >/dev/null 2>&1; echo $?)"
check "the mode performs no write: the artifact's mtime is unchanged" "same" \
    "$(before=$(stat -c %Y "$CA/pass"); run_ca "$CA/pass" >/dev/null; [[ "$before" == "$(stat -c %Y "$CA/pass")" ]] && echo same || echo changed)"

echo "=== fixture group 29: no installed tool may reach back into the repository ==="
# The defect this whole change exists to remove. Asserted structurally so that
# re-introducing a default path into a user-editable checkout reddens the suite.
for f in migrate-home-to-jolhome.sh record-jolhome-custody.sh backup-workstation-home.sh \
         provision-jolhome-disk.sh fix-jol-backup-mount.sh benchmark-jolhome-writes.sh; do
    p="$HERE/../$f"
    [[ -r "$p" ]] || { bad "$f unreadable"; continue; }
    hits="$(grep -nE '/opt/jol/repos' "$p" | grep -vE '^[0-9]+:\s*#' | grep -vcE '^[0-9]+:[0-9]*:?(say|printf|echo|alert|info)\b' || true)"
    # Executable defaults only. Prose that TELLS the operator to run `git -C
    # /opt/jol/repos/...` is guidance, not a dependency, so it is excluded — and
    # the exclusion is printed so a reviewer can see what was waved through.
    dep="$(grep -cE '^[A-Z_]+=\$\{[A-Z_]+:-/opt/jol/repos' "$p" || true)"
    check "29 $f has no executable default pointing into a mutable checkout" "0" "$dep"
    [[ "$hits" == "0" ]] || ok "29 $f mentions /opt/jol/repos $hits time(s) in prose only"
done
# Zero TEXTUAL occurrences would be the wrong demand: the name still appears in a
# comment explaining what was removed, and suppressing that history to satisfy a
# counter is how a fixture starts losing real documentation. What must be gone is
# the VARIABLE — any assignment or expansion that lets it influence behaviour.
check "29z GATE_SCRIPT survives only in prose, never as a variable" "0" \
    "$(grep -cE '\$\{?GATE_SCRIPT|GATE_SCRIPT=' "$HERE/../record-jolhome-custody.sh")"
# Rewritten on 2026-11-07. This fixture used to read "the recorder's only helper
# knob is MIGRATE_HELPER, and it is defaulted empty", and it stayed GREEN after
# MIGRATE_HELPER was deleted: it counted zero occurrences of a pattern describing a
# knob that no longer existed. A green fixture documenting a removed control is
# worse than a missing one, because the next reader trusts it.
check "29y no helper PATH knob remains (location is a constant plus a uid-gated dir seam)" "0" \
    "$(grep -cE '^MIGRATE_HELPER=' "$HERE/../record-jolhome-custody.sh" || true)"
check "29y2 the helper file NAME is a constant, not an overridable default" "1" \
    "$(grep -c "CUSTODY_HELPER_NAME='jol-migrate-home.sh'" "$HERE/../record-jolhome-custody.sh" || true)"
check "29y3 a privileged CUSTODY_HELPER_ROOT override is refused in code, not by convention" "1" \
    "$(grep -c 'privileged-root-override' "$HERE/../record-jolhome-custody.sh" || true)"

echo "=== fixture group 30: the printed remedy must not confuse the two paths ==="
# Operator guidance is a control, not decoration: this is what someone types at a
# rescue console at 03:00. It previously told the operator to mount the read-only
# source at $COPY_SRC, which - because COPY_SRC defaults to HOME_MOUNT - rendered
# as "unmount /home, then mount it back at /home", and the sibling alert rendered
# as "unmount /home and mount it read-only at /home". Both contradicted the staged
# design in section 4, and following either leaves the copy source and the fstab
# entry naming the same path. Asserted against the source text because no fixture
# can stand up a real read-only mount.
# SC2016 findings below are wanted: these greps search for a LITERAL `$VAR` in
# the source text, so they must NOT expand. SC2015 is avoided by using real
# if-then-else instead of A && B || C, which would run the else branch when the
# `ok` increment itself failed.
# shellcheck disable=SC2016
if grep -q 'read-only at $HOME_SRC_RO' "$TARGET"; then
    ok "30a the quiescence alert names HOME_SRC_RO"
else
    bad "30a the quiescence alert does not name HOME_SRC_RO"
fi
# shellcheck disable=SC2016
if grep -q 'by-uuid/.*} $HOME_SRC_RO' "$TARGET"; then
    ok "30b the LIVE_RW_SOURCE remedy mounts at HOME_SRC_RO"
else
    bad "30b the LIVE_RW_SOURCE remedy does not mount at HOME_SRC_RO"
fi
# The exact regression, stated so a refactor cannot re-introduce it and still
# satisfy a looser grep: no read-only mount instruction may name COPY_SRC.
check "30c no read-only mount instruction points at COPY_SRC" "0" \
    "$(awk 'index($0,"mount -o ro") && index($0,"$COPY_SRC"){c++} END{print c+0}' "$TARGET")"
# A directive placed after the backslash continuation is not a comment in the
# middle of a sentence to bash: it terminates the command, so `check` received two
# arguments instead of three and `set -u` aborted the whole suite on an unbound
# $3 — a fixture typo that looked like a code failure. Comments go above the call.
# shellcheck disable=SC2016  # searching for the literal token, not an expansion
check "30d the remedy tells the operator to pass COPY_SRC explicitly as HOME_SRC_RO" "1" \
    "$(grep -c 'then re-run with COPY_SRC=$HOME_SRC_RO' "$TARGET")"
check "30e HOME_MOUNT is still described as the fstab entry, not the read source" "1" \
    "$(grep -c 'FSTAB ENTRY being' "$TARGET")"


echo "=== fixture group 31: the pinned helper digest still names this tree's gate source ==="
# A pin never compared against the real artefact rots quietly in one direction and
# loudly in the other. Edit the gate source and forget the pin: custody recording
# refuses with a digest mismatch — fail-closed, merely confusing. Edit the pin and
# forget the source: NOTHING fails, and the recorder keeps trusting a file it no
# longer describes. This fixture closes the quiet direction. 31b/31c exist so the
# comparison cannot pass on two empty strings, which is how a grep -o that matches
# nothing would otherwise look like a successful invariant.
REC_FILE="$HERE/../record-jolhome-custody.sh"
GATE_FILE="$HERE/../migrate-home-to-jolhome.sh"
PIN_VAL="$(grep -oE "^CUSTODY_HELPER_SHA256='[0-9a-f]{64}'" "$REC_FILE" | head -1 | cut -d"'" -f2)"
ACTUAL="$(sha256sum "$GATE_FILE" | cut -d' ' -f1)"
check "31a the recorder pins exactly one full-length digest" "1" \
    "$(grep -cE "^CUSTODY_HELPER_SHA256='[0-9a-f]{64}'" "$REC_FILE" || true)"
check "31b PROBE ALIVE: the pin really was read (64 chars, not an empty string)" "64" "${#PIN_VAL}"
check "31c PROBE ALIVE: the actual digest is 64 chars too" "64" "${#ACTUAL}"
check "31d the pinned digest equals this tree's migrate-home-to-jolhome.sh" "$ACTUAL" "$PIN_VAL"
check "31e the installer still installs the name the recorder resolves" "1" \
    "$(grep -c 'migrate-home-to-jolhome.sh|jol-migrate-home.sh|755' "$HERE/../install-workstation-scripts.sh" || true)"
# The pin certifies a file that must still ANSWER the interface. Drop the dispatch
# and a valid pin would sit over a mute helper, refusing with a confusing verdict.
check "31f the pinned source still dispatches --check-attestation" "1" \
    "$(grep -c 'MODE="check-attestation"' "$GATE_FILE" || true)"

echo "=== fixture group 32: the trust check must precede the passphrase, structurally ==="
# WHY THIS IS A LINE-NUMBER TEST AND NOT A BEHAVIOURAL ONE, stated so nobody reads
# it as a weaker test than it is: the interactive path cannot be driven from an
# unprivileged fixture at all. The recorder asserts LUKS_DEV is a real block device
# before it reaches the terminal, then asks cryptsetup to open it with a passphrase
# that exists only in a vault. So the ordering is proved where it can be proved —
# against the source — and the coverage limit is recorded rather than papered over.
#
# The defect this pins is the one an operator actually hit: removing the checkout
# fallback turned the gate helper into a hard prerequisite, but the prerequisite was
# still checked at the END of the run. Result: keyslot prompt, passphrase typed into
# cryptsetup, location choice, reachability answer, artifact written — then "no
# trusted helper", artifact deleted. A wasted secret entry, and the natural wrong
# conclusion that the passphrase itself is bad.
R32="$HERE/../record-jolhome-custody.sh"
mapfile -t _res_lines < <(grep -n 'if ! resolve_reviewed_helper; then' "$R32" | cut -d: -f1)
_crypt_line="$(grep -n 'if cryptsetup luksOpen --test-passphrase' "$R32" | cut -d: -f1 | head -1)"
_tty_line="$(grep -n 'if \[\[ ! -r /dev/tty' "$R32" | cut -d: -f1 | head -1)"
# shellcheck disable=SC2016  # searching for the literal token in the source text
_write_line="$(grep -n '^TMP_AT="$ATTESTATION.tmp' "$R32" | cut -d: -f1 | head -1)"
# 32a-32c are alive-checks on the LOCATORS, not on the code: a grep that matches
# nothing makes every following "<" comparison trivially true, and the suite would
# report correct ordering for a file it never read.
check "32a PROBE ALIVE: the passphrase prompt line was located" "1" "$([[ "$_crypt_line" -gt 0 ]] && echo 1 || echo 0)"
check "32b PROBE ALIVE: the terminal-check line was located" "1" "$([[ "$_tty_line" -gt 0 ]] && echo 1 || echo 0)"
check "32c PROBE ALIVE: the artifact-write line was located" "1" "$([[ "$_write_line" -gt 0 ]] && echo 1 || echo 0)"
check "32d the recorder resolves the helper exactly twice: fail-fast and point-of-use" "2" "${#_res_lines[@]}"
if [[ "${#_res_lines[@]}" -eq 2 ]]; then
    check "32e the FIRST trust check precedes the terminal requirement" "yes" \
        "$([[ "${_res_lines[0]}" -lt "$_tty_line" ]] && echo yes || echo no)"
    check "32f …and precedes the passphrase prompt, so it can never be typed for nothing" "yes" \
        "$([[ "${_res_lines[0]}" -lt "$_crypt_line" ]] && echo yes || echo no)"
    check "32g …and precedes the artifact write" "yes" \
        "$([[ "${_res_lines[0]}" -lt "$_write_line" ]] && echo yes || echo no)"
    # The fail-fast must not have become the ONLY check. The window between the two
    # call sites contains a human typing a secret, which is minutes of filesystem
    # change; settling trust once at the front would be a TOCTOU gap created by the
    # fix itself.
    check "32h the SECOND check still sits AFTER the artifact was written (point-of-use re-check kept)" "yes" \
        "$([[ "${_res_lines[1]}" -gt "$_write_line" ]] && echo yes || echo no)"
    check "32i …and the two sites are genuinely different code, not one block counted twice" "yes" \
        "$([[ "${_res_lines[0]}" != "${_res_lines[1]}" ]] && echo yes || echo no)"
else
    bad "32e-32i skipped: expected 2 resolve sites, found ${#_res_lines[@]}"
fi
# The pre-check must say that nothing was asked yet, or the operator cannot tell the
# two failures apart from the transcript.
check "32j the fail-fast message states nothing was requested or written yet" "1" \
    "$(grep -c 'Nothing has been asked of you yet' "$R32" || true)"
# Not an exact count: the installer is named in the plan text and the self-check
# remedy as well, and pinning a number here would just make this fixture break when
# someone added a helpful sentence.
check "32k …and names installation as the remedy, not a rerun of itself" "yes" \
    "$(grep -q 'install-workstation-scripts.sh' "$R32" && echo yes || echo no)"
# Plan mode must report the same chain read-only, so DRY_RUN=1 is a real dry run of
# the prerequisite and not a preview that omits it.
# Presence, not a count: the plan block also explains the check in prose, and an
# exact number here would break the moment someone adds a helpful sentence — the
# same over-pinning that made the ">= 12" debt floors rot in check-doc-claims.
check "32l plan mode reports the trust chain instead of deferring it" "yes" \
    "$(awk '/^if \[\[ "\$DRY_RUN" == "1" \]\]; then/,/^fi$/' "$R32" | grep -q 'if resolve_reviewed_helper; then' && echo yes || echo no)"


echo ""
echo "migration fixtures: $PASS passed, $FAILED failed"
[[ "$FAILED" -eq 0 ]] || exit 1
exit 0
