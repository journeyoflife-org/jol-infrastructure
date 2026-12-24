#!/usr/bin/env bash
# =============================================================================
# 09-protect-cron.sh — Control B recurring protection (weekly systemd timer)
# HOST  : pbs01 — RUNS ON: pbs01 (root)
# INVOKE: preview (default):  bash 09-protect-cron.sh
#         install:            DRY_RUN=0 I_HAVE_SIGNED_TICKET=yes bash 09-protect-cron.sh
# PURPOSE: re-run the protect pass weekly so NEW nightly snapshots stay pinned
#          against prune/destroy/API deletion.
# DESIGN: the timer runs a wrapper that authenticates NON-interactively via a
#         scoped PBS token in /etc/pbs-protect.token (0600, root) as PBS_AUTH.
#         The TOKEN MINT is an OPERATOR step (its stdout is the secret) — this
#         installer does NOT create it. The wrapper no-ops (logs) until the token
#         file exists, so enabling the timer is safe before the secret lands.
# LIMIT: `protected` is an API-layer flag; it does NOT stop a filesystem mv/rm
#        (the #303 vector) — Control D (off-site immutable) is the real fix.
# =============================================================================
set -uo pipefail
# shellcheck disable=SC2015
DRY_RUN="${DRY_RUN:-1}"
TICKET="${I_HAVE_SIGNED_TICKET:-}"
PROT_SRC="${PROT_SRC:-/root/07-protect-all.sh}"
PROT_DYN="/usr/local/sbin/07-protect-all.sh"
WRAP="/usr/local/sbin/pbs-protect-refresh.sh"
TOKEN_FILE="/etc/pbs-protect.token"        # operator-created, 0600: PBS_AUTH token
FP_FILE="/etc/pbs-protect.fingerprint"     # operator-created, 0644: pbs01 TLS fp
SVC="/etc/systemd/system/pbs-protect.service"
TMR="/etc/systemd/system/pbs-protect.timer"
REPO="${PBS_REPOSITORY:-root@pam@localhost:pbs-store}"
NS_LIST="${NS_LIST:-jol-hv02 jolarca-hv02 jolarca-hv03}"

echo "[pbs01] 09-protect-cron  DRY_RUN=$DRY_RUN"
if [ "$DRY_RUN" != 1 ] && [ "$TICKET" != "yes" ]; then
  echo "REFUSING: install needs I_HAVE_SIGNED_TICKET=yes (#303). Nothing changed."; exit 1
fi
[ -f "$PROT_SRC" ] || { echo "FATAL: $PROT_SRC not found on pbs01 (fetch from repo main)"; exit 2; }
run(){ printf '  # %s\n' "$*"; if [ "$DRY_RUN" = 1 ]; then printf '    (dry-run)\n'; else "$@"; fi; }
emit(){ # $1=path $2=mode ; reads stdin as content
  local p="$1" m="$2"
  if [ "$DRY_RUN" = 1 ]; then printf '  (dry) write %s (mode %s):\n' "$p" "$m"; sed 's/^/      /';
  else cat > "$p"; chmod "$m" "$p"; printf '  wrote %s (mode %s)\n' "$p" "$m"; fi
}

# 1) install the protect script to sbin (idempotent copy)
run cp -p "$PROT_SRC" "$PROT_DYN"

# 2) wrapper (authenticates via token file; no-ops if absent)
emit "$WRAP" 0755 <<WRAP
#!/usr/bin/env bash
# pbs-protect-refresh.sh — weekly re-pin of live snapshots (Control B). RUNS ON pbs01.
set -uo pipefail
TF="$TOKEN_FILE"
FPF="$FP_FILE"
if [ ! -s "\$TF" ]; then
  echo "[pbs-protect] token \$TF absent/empty — skipping (operator must mint + install the scoped token). Nothing changed."
  exit 0
fi
export PBS_AUTH="\$(cat "\$TF")"
[ -s "\$FPF" ] && export PBS_FINGERPRINT="\$(cat "\$FPF")"
export PBS_REPOSITORY="$REPO"
export NS_LIST="$NS_LIST"
export DRY_RUN=0
echo "[pbs-protect] running protect pass \$(date -u +%FT%TZ)"
bash "$PROT_DYN"
WRAP

# 3) systemd service + weekly timer
emit "$SVC" 0644 <<SVC
[Unit]
Description=JOL pbs01 recurring snapshot protection (Control B, #303)
After=network-online.target
[Service]
Type=oneshot
ExecStart=/usr/local/sbin/pbs-protect-refresh.sh
SVC

emit "$TMR" 0644 <<TMR
[Unit]
Description=Weekly JOL pbs01 snapshot re-protection timer (#303 Control B)
[Timer]
OnCalendar=weekly
Persistent=true
RandomizedDelaySec=3600
Unit=pbs-protect.service
[Install]
WantedBy=timers.target
TMR

run systemctl daemon-reload
run systemctl enable --now pbs-protect.timer

echo
echo "== OPERATOR (secret) step — the timer no-ops until this exists =="
cat <<'OPS'
  # RUNS ON pbs01 (mint a SCOPED token; value is a secret, 0600 file, never chat/argv):
  #   prefer a dedicated low-priv user with ONLY Datastore.Modify on the live namespaces (avoids root@pam token / TFA bypass):
  #   proxmox-backup-manager user create pbs-protector@pbs
  #   for ns in jol-hv02 jolarca-hv02 jolarca-hv03; do
  #     proxmox-backup-manager acl update /datastore/pbs-store DatastoreAudit --auth-id "pbs-protector@pbs"
  #     proxmox-backup-manager acl update "/datastore/pbs-store/$ns" DatastorePowerUser --auth-id "pbs-protector@pbs"
  #   done
  #   umask 077; proxmox-backup-manager user generate-token pbs-protector@pbs protect --expire 0 > /etc/pbs-protect.token   # file holds token; format it as PBS_AUTH
  #   echo 'pbs01 TLS fingerprint' > /etc/pbs-protect.fingerprint   # or pin; then verify:
  #   bash /usr/local/sbin/pbs-protect-refresh.sh   # expect 'protected=NN of M', not a skip
OPS
echo "UNINSTALL: systemctl disable --now pbs-protect.timer; rm $SVC $TMR $WRAP; systemctl daemon-reload"
