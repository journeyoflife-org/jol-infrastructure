#!/usr/bin/env bash
# =============================================================================
# hv02-erase-proof.sh — satisfiable proof rule for a whole-device zero fill.
#
# WHY (issue #173 / CR-20261201-01 §6a, SA-6): the armed Phase C gate was
#     `if ! grep -qx 'rc=0' "$FILL_LOG"; then ABORT; fi`
# and that is UNSATISFIABLE. A `dd` that fills a block device to its last byte
# cannot exit 0 — it ends `rc=1` on "No space left on device" (ENOSPC) *after*
# every byte has been written. So a literal rc=0 conflates the two opposite
# outcomes the erase audit must never mix:
#
#   * expected completion  -> rc=1, ENOSPC,  bytes-copied == device size
#   * a real mid-pass stop -> rc=1, I/O error, bytes-copied < device size
#
# Trusting rc alone aborts forever; trusting the done marker alone builds a
# volume on partially erased media. This tool decides from MEASURED OUTCOME,
# not the producer's exit code, and separates four cases the CR's owner needs
# distinguished before any format runs:
#
#   COMPLETE / COMPLETE_END_OF_DEVICE  the fill covered the whole device
#   TRUNCATED                          bytes written < device size  -> NEVER build
#   WRONG_DEVICE                       the log is about a different disk than the
#                                      one we intend to format (name or serial)
#   UNEXPECTED_ERROR                   rc!=0 for any reason other than end-of-device
#                                      ENOSPC (I/O error, medium error, no device)
#   UNVERIFIABLE                       the log has no rc line, no bytes line, or is
#                                      unreadable  -> treated as NOT proven
#
# Byte coverage DOMINATES the exit status: a fill that stopped short of the end
# is TRUNCATED whatever rc it reports, because a partial pass with a benign-
# looking rc is exactly the unsafe case the original gate was added to catch.
#
# The tool performs NO probing and NO mutation — it reads one log file and the
# device facts handed to it, so it is fully testable offline (see the fixture).
# On the host the caller (Phase C v4) resolves the device facts first:
#   --size   from  $(cat /sys/block/<dev>/size) * 512
#   --dev    the basename it is about to format
#   --serial the serial that dev resolves to RIGHT NOW (stable identity)
#
# Usage:
#   hv02-erase-proof.sh --log FILL_LOG --dev sda --size 1000204886016 \
#                       [--serial S30CJ9CF783401] [--actual-serial <live serial>]
#
# Exit: 0 COMPLETE(_END_OF_DEVICE) | 2 TRUNCATED | 3 WRONG_DEVICE
#       4 UNVERIFIABLE | 5 UNEXPECTED_ERROR | 64 usage
# Prints one machine-readable line: `VERDICT=<verdict> <detail>`.
# =============================================================================
set -uo pipefail

FILL_LOG=""
EXP_DEV=""
EXP_SIZE=""
EXP_SERIAL=""
ACTUAL_SERIAL=""

usage() {
    printf 'usage: %s --log LOG --dev NAME --size BYTES [--serial S] [--actual-serial S]\n' \
        "$(basename "$0")" >&2
    exit 64
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --log)            FILL_LOG="${2:-}"; shift 2 ;;
        --dev)            EXP_DEV="${2:-}"; shift 2 ;;
        --size)           EXP_SIZE="${2:-}"; shift 2 ;;
        --serial)         EXP_SERIAL="${2:-}"; shift 2 ;;
        --actual-serial)  ACTUAL_SERIAL="${2:-}"; shift 2 ;;
        -h|--help)        usage ;;
        *)                usage ;;
    esac
done

[[ -n "$FILL_LOG" && -n "$EXP_DEV" && -n "$EXP_SIZE" ]] || usage
[[ "$EXP_SIZE" =~ ^[0-9]+$ ]] || { printf 'VERDICT=UNVERIFIABLE reason=size-not-numeric(%s)\n' "$EXP_SIZE"; exit 4; }

# --- 0. stable identity precedence -------------------------------------------
# If the caller handed us the live serial of the device it is about to format,
# and it disagrees with the recorded target serial, the disk under the name has
# changed (hot-swap, kernel re-enumeration) and no byte arithmetic below matters
# — the erase was for a different device. Also catch a name mismatch against the
# live serial probe (empty ACTUAL_SERIAL means "not probed", not "wrong").
if [[ -n "$EXP_SERIAL" && -n "$ACTUAL_SERIAL" && "$EXP_SERIAL" != "$ACTUAL_SERIAL" ]]; then
    printf 'VERDICT=WRONG_DEVICE reason=live-serial(%s)!=target-serial(%s)\n' \
        "$ACTUAL_SERIAL" "$EXP_SERIAL"
    exit 3
fi

# --- 1. the log must be readable and carry the two facts we rely on ----------
if [[ ! -r "$FILL_LOG" ]]; then
    printf 'VERDICT=UNVERIFIABLE reason=log-unreadable(%s)\n' "$FILL_LOG"
    exit 4
fi

# rc= line the producer appends after dd returns (`echo rc=$? >> log`).
RC="$(grep -E '^rc=[0-9]+$' "$FILL_LOG" | tail -1 | sed 's/^rc=//')"
if [[ -z "$RC" ]]; then
    printf 'VERDICT=UNVERIFIABLE reason=no-rc-line\n'
    exit 4
fi

# The authoritative coverage number is dd's "N bytes (...) copied" summary,
# which counts the final partial record too (unlike "records out").
BYTES="$(grep -oE '^[0-9]+ bytes' "$FILL_LOG" | tail -1 | awk '{print $1}')"
if [[ -z "$BYTES" ]]; then
    printf 'VERDICT=UNVERIFIABLE reason=no-bytes-copied-line\n'
    exit 4
fi

# --- 2. wrong-device guard from the log's own device reference ---------------
# dd names the device in its error/summary output ("/dev/sda"). If that differs
# from the device we intend to format, this log does not prove THAT disk.
LOG_DEVS="$(grep -oE '/dev/[A-Za-z0-9]+' "$FILL_LOG" | sort -u)"
if [[ -n "$LOG_DEVS" ]]; then
    for d in $LOG_DEVS; do
        if [[ "$(basename "$d")" != "$EXP_DEV" ]]; then
            printf 'VERDICT=WRONG_DEVICE reason=log-references(%s) but target is %s\n' \
                "$d" "$EXP_DEV"
            exit 3
        fi
    done
fi

# --- 3. byte coverage dominates the exit status ------------------------------
# dd cannot write more than the device holds, so coverage == (bytes >= size).
# Anything short of the full device is TRUNCATED regardless of rc.
if awk -v b="$BYTES" -v s="$EXP_SIZE" 'BEGIN{exit !(b < s)}'; then
    SHORT="$(awk -v b="$BYTES" -v s="$EXP_SIZE" 'BEGIN{printf "%d", s-b}')"
    printf 'VERDICT=TRUNCATED reason=bytes-copied(%s)<size(%s) short=%s\n' \
        "$BYTES" "$EXP_SIZE" "$SHORT"
    exit 2
fi

# --- 4. covered the whole device: classify the exit status -------------------
if [[ "$RC" == "0" ]]; then
    printf 'VERDICT=COMPLETE reason=bytes-copied(%s)>=size(%s) rc=0\n' "$BYTES" "$EXP_SIZE"
    exit 0
fi

# rc!=0. Accept ONLY the expected whole-device end condition: ENOSPC reported
# against the target device. Anything else (I/O error, medium error, no such
# device, or a non-1 rc) is an unexpected error and must block the build.
ENOSPC_HERE=0
if grep -Eq "No space left on device" "$FILL_LOG" \
   && grep -Eq "error writing '/dev/${EXP_DEV}'|/dev/${EXP_DEV}.*No space left on device" "$FILL_LOG"; then
    ENOSPC_HERE=1
fi

if [[ "$RC" == "1" && "$ENOSPC_HERE" == "1" ]]; then
    printf 'VERDICT=COMPLETE_END_OF_DEVICE reason=bytes-copied(%s)>=size(%s) rc=1-on-ENOSPC(expected)\n' \
        "$BYTES" "$EXP_SIZE"
    exit 0
fi

ERR="$(grep -iE 'error|cannot|no such|input/output|medium' "$FILL_LOG" | tail -1 | tr -d '\n')"
printf 'VERDICT=UNEXPECTED_ERROR reason=covered-but-rc=%s err=%s\n' "$RC" "${ERR:-none}"
exit 5
