#!/usr/bin/env bash
# =============================================================================
# install-fleet-health-timer.sh — install the workstation alert PULL
#
# Idempotent, DRY_RUN by default, non-destructive (§ script design contract).
# Installs:
#   ~/.local/bin/jol-fleet-health-pull.sh              (the checker)
#   ~/.config/systemd/user/jol-fleet-health.service    (Type=oneshot)
#   ~/.config/systemd/user/jol-fleet-health.timer      (OnCalendar *:0/15, persistent)
#   systemctl --user enable --now jol-fleet-health.timer
#   systemctl --user restart jol-fleet-health.timer   (--now cannot re-arm an ACTIVE timer)
#   ASSERT the timer is ARMED (a next elapse exists) — see assert_armed below
#
# This is LAYER 3 of the alerting design and needs NO credential: it rides the SSH
# keys already in ~/.ssh/config. It does not replace a push channel — while the
# laptop is asleep nothing fires (see runbook §7.2 for the Telegram/SMTP decision).
#
# Usage:  DRY_RUN=0 ./install-fleet-health-timer.sh
# Rollback (the installer leaves <unit>.bak.<UTC stamp> beside each replaced unit;
# systemd ignores them because they do not end in .service/.timer — verified on this
# host, and re-checked after every apply by the `list-timers` output staying a single row):
#   systemctl --user disable --now jol-fleet-health.timer
#   cp -p ~/.config/systemd/user/jol-fleet-health.timer.bak.<STAMP> ~/.config/systemd/user/jol-fleet-health.timer
#   cp -p ~/.config/systemd/user/jol-fleet-health.service.bak.<STAMP> ~/.config/systemd/user/jol-fleet-health.service
#   systemctl --user daemon-reload
# (or remove both units entirely:)
#   rm ~/.config/systemd/user/jol-fleet-health.{service,timer}
#   systemctl --user daemon-reload
#   rm ~/.local/bin/jol-fleet-health-pull.sh
#
# THE DEFECT THIS FILE USED TO SHIP (blind 2026-11-08T14:15Z -> 2026-11-12):
# the generated timer carried OnBootSec=3min + OnUnitActiveSec=15min + Persistent=true.
# Both triggers are MONOTONIC, and Persistent= is silently a no-op against a monotonic
# trigger — it applies to OnCalendar= only. After the user manager restarted on the
# 2026-11-11 boot, boot+3min had already passed and OnUnitActiveSec had no activation
# baseline in that manager instance, so NO next elapse was ever computed: measured
# `ActiveState=active SubState=elapsed`, `NextElapseUSecMonotonic=infinity`, a blank NEXT
# column, LastTriggerUSec frozen at 2026-11-08 14:15:31. Four days of unmonitored fleet,
# spanning a 21 h 47 m outage of pbs01 (the only off-host backup target in the fleet) and
# an RPO that reached 58 h. `enabled` + `is-active` both read GREEN the whole time.
# The repo already knew this rule — jol-workstation-capacity.timer states it in its own
# comment — but never applied it to the safety-critical unit. Hence: calendar trigger,
# assert_armed() below, and tests/test-fleet-health-timer-unit.sh.
#
# DEFECT #2, found BY assert_armed() on the first live apply (2026-11-12): writing a good
# timer file is not the same as arming a good timer. `enable --now` starts a unit only if
# it is inactive, and the failed timer sits in `active (elapsed)`; daemon-reload does not
# recompute the elapse of an already-active timer either. So the corrected file left the
# loaded unit with `Trigger: n/a`. Any installer that edits a LIVE unit needs an explicit
# restart — see the `systemctl --user restart` below, which is asserted in the fixture.
# DEFECT #3, found 2026-12-06 when layer 3 had to be rebuilt from nothing (the pull
# binary, both units and the log dir were all absent from the workstation, and the
# `pve` stanza had been lost from ~/.ssh/config): the service unit's own hardening
# made ssh unable to run at all. Any of PrivateTmp=true, ProtectSystem=full or
# ProtectHome=read-only puts the unit in a user namespace that maps only the
# invoking uid, so root-owned files read as `nobody` and OpenSSH rejects
# /etc/ssh/ssh_config.d/*.conf — rc=255 for every host, forever, looking exactly
# like a fleet-wide outage. The full measurement is in the [Service] block below.
# This is why group 4 of the fixture now asserts the ABSENCE of those keys rather
# than a particular value for ProtectHome: the previous pin (`read-only`) was
# itself the defect, and a fixture that pins a broken value defends it.
# =============================================================================
set -euo pipefail

DRY_RUN="${DRY_RUN:-1}"
STAMP="$(date -u +%Y%m%dT%H%M%SZ)"
BIN_DIR="$HOME/.local/bin"
UNIT_DIR="$HOME/.config/systemd/user"
SCRIPT_SRC="$(dirname "$(readlink -f "$0")")/fleet-health-pull.sh"
[[ -f "$SCRIPT_SRC" ]] || { echo "ABORT: $SCRIPT_SRC not found (run from the repo)"; exit 2; }

run() {
    if [[ "$DRY_RUN" == "1" ]]; then
        printf 'DRY  : %s\n' "$*"
    else
        printf 'APPLY: %s\n' "$*"
        "$@"
    fi
}

# The control that was missing for four days. `is-enabled` and `is-active` BOTH read
# green on a timer whose next elapse was never computed, so neither is evidence that the
# watchdog will run again. For a calendar timer the realtime next elapse is the field that
# answers the question; assert it, and fail the install rather than report success.
#
# It must however be read with a retry, because a blank next elapse is NOT always the
# defect. `Persistent=true` fires a catch-up run the moment the timer starts, and while a
# Type=oneshot trigger is in flight systemd reports SubState=elapsing with an EMPTY
# NextElapseUSecRealtime — it is recomputed when the service exits. Measured 2026-11-12
# applying this very fix: the timer was correct (13:30:00 armed one read later) yet the
# first read after `restart` came back blank and aborted a good install. So: wait out an
# in-flight run, and only then treat a missing elapse as the 2026-11-08 defect. The real
# defect signature is distinct — SubState=elapsed with NextElapseUSecMonotonic=infinity.
assert_armed() {
    local sub nxt waited=0 deadline=150
    while :; do
        nxt="$(systemctl --user show jol-fleet-health.timer -p NextElapseUSecRealtime --value 2>/dev/null || true)"
        sub="$(systemctl --user show jol-fleet-health.timer -p SubState --value 2>/dev/null || true)"
        if [[ -n "$nxt" && "$nxt" != "n/a" ]]; then
            printf 'ARMED: next elapse %s\n' "$nxt"
            return 0
        fi
        if [[ ( "$sub" == "elapsing" || "$sub" == "activating" ) && "$waited" -lt "$deadline" ]]; then
            # A catch-up run is in flight; its completion is what computes the next elapse.
            sleep 5
            waited=$((waited + 5))
            continue
        fi
        break
    done
    printf 'ABORT: jol-fleet-health.timer has NO next elapse (NextElapseUSecRealtime=%s, SubState=%s).\n' "${nxt:-empty}" "${sub:-unknown}"
    printf '       An enabled-but-unscheduled timer is indistinguishable from a healthy\n'
    printf '       one to anyone who only asks is-active. This is the 2026-11-08 defect.\n'
    printf '       Diagnostic state (names included, because show --value prints in\n'
    printf '       systemd internal order — that ambiguity is how a blank got misread):\n'
    systemctl --user show jol-fleet-health.timer \
        -p LoadState -p ActiveState -p SubState -p OnCalendar -p OnBootSec -p OnUnitActiveSec \
        -p TimersCalendar -p NextElapseUSecRealtime -p NextElapseUSecMonotonic -p LastTriggerUSec
    printf '       Roll back with the procedure in the header, then re-run.\n'
    return 1
}

echo "=== install-fleet-health-timer.sh (DRY_RUN=$DRY_RUN) ==="
echo "source script: $SCRIPT_SRC"

run mkdir -p "$BIN_DIR" "$UNIT_DIR"
run install -m 750 "$SCRIPT_SRC" "$BIN_DIR/jol-fleet-health-pull.sh"

if [[ "$DRY_RUN" == "1" ]]; then
    printf 'DRY  : would write %s/jol-fleet-health.service\n' "$UNIT_DIR"
    printf 'DRY  : would write %s/jol-fleet-health.timer\n' "$UNIT_DIR"
    printf 'DRY  : systemctl --user daemon-reload && enable --now jol-fleet-health.timer\n'
    printf 'DRY  : systemctl --user restart jol-fleet-health.timer (required: --now is a no-op on an active timer)\n'
    printf 'DRY  : assert_armed — NextElapseUSecRealtime must be a real timestamp\n'
else
    # §0.3: keep a timestamped copy of whatever is about to be replaced, so the "before"
    # state stays provable and rollback does not depend on anyone remembering the old
    # unit text. Explicit `if`, not `[[ -f ]] && cp`: under `set -e` a failing test on the
    # LAST loop iteration makes the whole `for` return 1 and aborts a good install.
    for u in jol-fleet-health.service jol-fleet-health.timer; do
        if [[ -f "$UNIT_DIR/$u" ]]; then
            cp -p "$UNIT_DIR/$u" "$UNIT_DIR/$u.bak.$STAMP"
            printf 'BACKUP: %s -> %s.bak.%s\n' "$u" "$u" "$STAMP"
        fi
    done

    cat >"$UNIT_DIR/jol-fleet-health.service" <<'UNIT'
[Unit]
Description=JOL fleet health pull (hv01 + hv02 + pbs01 watchdogs -> desktop alert)
Documentation=file://opt/jol/repos/jol-infrastructure/docs/runbooks/hv01-storage-backup-reconfiguration.md
# A network failure must NOT look like a healthy fleet: the script treats an
# unreachable host as an alert, so it asks for connectivity first. HONEST LIMIT:
# network-online.target does not exist in the USER manager (measured 2026-11-12:
# `systemctl --user status network-online.target` -> "not loaded"), so these two
# lines order nothing here — they are kept for the day this moves to a system
# timer. The real protection against a boot-time race is the script's own
# rc=255 -> ALERT path: a host it cannot reach is reported blind, never green.
After=network-online.target
Wants=network-online.target

[Service]
Type=oneshot
# Hardening — MEASURED, not assumed. PrivateTmp / ProtectSystem / ProtectHome /
# ReadWritePaths were REMOVED 2026-12-06 because each one, on its own, silently
# kills the only transport this unit exists to run.
#
# Why: a sandboxed *user* unit gets an unprivileged user namespace whose
# /proc/self/uid_map is "1000 1000 1" — ONLY the invoking uid is mapped, so every
# root-owned file appears as the overflow uid. Measured inside
# `systemd-run --user -p ProtectSystem=full`:
#     /etc/ssh/ssh_config                 uid=65534 owner=nobody mode=644
#     /etc/ssh/ssh_config.d/20-systemd-…  uid=65534 owner=nobody mode=644
#     (outside the sandbox both are uid=0 owner=root)
# OpenSSH refuses an Include'd config file it does not consider root-owned, so
# ssh exits 255 with
#     Bad owner or permissions on /etc/ssh/ssh_config.d/20-systemd-ssh-proxy.conf
# BEFORE it ever opens a socket. All three hosts then answer rc=255 and the pull
# logs a permanently "unreachable — monitoring blind" fleet, which is
# indistinguishable from a real outage. `ssh -F ~/.ssh/config` does NOT work
# around it: /etc/ssh/ssh_config (and its Include of ssh_config.d) is still read.
#
# DO NOT re-add any mount-namespace option here without re-running that
# measurement; tests/test-fleet-health-timer-unit.sh group 4 pins their ABSENCE.
# Everything kept below was individually verified to leave ssh working, and
# CapabilityBoundingSet= was verified to BREAK it, so it is deliberately absent.
NoNewPrivileges=true
RestrictSUIDSGID=true
LockPersonality=true
RestrictNamespaces=true
RestrictAddressFamilies=AF_UNIX AF_INET AF_INET6 AF_NETLINK
SystemCallFilter=@system-service
UMask=0077
# Proof recorded with this exact set: `ssh hv02 hostname -s` -> pve-prod-hv02, and
# /proc/self/status inside the unit reads NoNewPrivs: 1, Seccomp: 2, Seccomp_filters: 14.
ExecStart=%h/.local/bin/jol-fleet-health-pull.sh
# notify-send needs the desktop bus; without it the log line still records truth.
Environment=NOTIFY=1
TimeoutStartSec=180
UNIT

    cat >"$UNIT_DIR/jol-fleet-health.timer" <<'UNIT'
[Unit]
Description=Run the JOL fleet health pull every 15 minutes

[Timer]
# CALENDAR trigger, deliberately not OnBootSec/OnUnitActiveSec — see the header.
# A calendar timer recomputes from wall clock, so it survives a manager restart,
# a suspend/resume, AND a clock step, and only then can Persistent= mean anything:
# after downtime the missed pull runs at once instead of waiting for the boundary.
OnCalendar=*:0/15
Persistent=true
AccuracySec=1min
RandomizedDelaySec=0

[Install]
WantedBy=timers.target
UNIT
    systemctl --user daemon-reload
    systemctl --user enable --now jol-fleet-health.timer
    # `enable --now` is NOT "ensure running with the current config" — it is "start if not
    # already started". The broken timer is left in `active (elapsed)`, so --now is a no-op
    # there, and daemon-reload does not recompute the elapse of an already-active timer
    # either. Measured on first apply 2026-11-12: the file on disk correctly carried
    # OnCalendar=*:0/15 while the loaded unit still reported `Trigger: n/a` and a blank NEXT
    # column. Without this restart the fix would silently fail on every host that has ever
    # run the old unit — which is every host in the fleet. assert_armed() is what proved it.
    systemctl --user restart jol-fleet-health.timer
    assert_armed
fi

echo
echo "=== verify ==="
if [[ "$DRY_RUN" == "1" ]]; then
    echo "DRY  : systemctl --user list-timers jol-fleet-health.timer"
    echo "DRY  : systemctl --user start jol-fleet-health.service --wait"
else
    systemctl --user list-timers jol-fleet-health.timer --no-pager | head -3
    # Prove the end-to-end alert path NOW, and grade the ACTUAL exit code. The pull
    # exits 1 when a host needs attention and 0 when every host is green — nothing
    # else. Any other code is an execution failure (203/EXEC, timeout, sandbox
    # denial), which the old "non-zero means the alert fired correctly" wording
    # would have printed as OK. hv01 is currently unreachable, so today the honest
    # expectation is rc=1 with a CRITICAL for the dead mail transport.
    rc=0
    systemctl --user start jol-fleet-health.service --wait || rc=$?
    case "$rc" in
        0) echo "OK   : service ran clean, exit 0 — every host reported healthy" ;;
        1) echo "OK   : service exited 1 — alert raised as designed (expected while hv01 is down)" ;;
        *) echo "FAIL : service exited $rc — that is NOT the pull's alert code; the unit did not run correctly" ;;
    esac
    tail -6 "$HOME/.local/share/jol-fleet-health/pull.log" 2>/dev/null || true
fi
echo "=== done ==="
