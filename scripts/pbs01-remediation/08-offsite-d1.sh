#!/usr/bin/env bash
# =============================================================================
# 08-offsite-d1.sh  — Control D (D-1) gated runbook  (see docs/runbooks/pbs01-offsite-immutable-D.md)
# FINDING  : #303 — the single-appliance blast radius; D-1 = a second OFF-SITE PBS that PULLS.
# HOST     : pbs01 (source side) — RUNS ON: pbs01
# INVOKE   : preview (default):            bash 08-offsite-d1.sh
#            apply the AGENT-SAFE subset:  DRY_RUN=0 I_HAVE_SIGNED_TICKET=yes bash 08-offsite-d1.sh
# SCOPE    : This script performs ONLY the source-side, secret-free prep (create a
#            read-only pull principal + DatastoreAudit grants, both referenced by NAME).
#            Every SECRET / PHYSICAL / pbs02-side step is PRINTED for a human to run —
#            the script never mints a token (its stdout is the secret), installs pbs02,
#            handles the archive key, or touches another host.
# =============================================================================
set -uo pipefail
# shellcheck disable=SC2015
# (run(): the [ DRY ] && echo || "$@" idiom is an intentional dry-run executor)
DRY_RUN="${DRY_RUN:-1}"
TICKET="${I_HAVE_SIGNED_TICKET:-}"
NS_LIST="${NS_LIST:-jol-hv02 jolarca-hv02 jolarca-hv03}"
PULLER="sync-puller@pbs"
TOKEN="pbs02-pull"
STORE="pbs-store"

echo "[pbs01] Control D-1 source-side prep   DRY_RUN=$DRY_RUN"
echo "[pbs01] source principal=$PULLER pull-token-name=$TOKEN (token VALUE is a secret; the operator mints it in Step 2)"
if [ "$DRY_RUN" != 1 ] && [ "$TICKET" != "yes" ]; then
  echo "REFUSING: apply needs I_HAVE_SIGNED_TICKET=yes (CHG/#303 signed). Nothing changed."
  exit 1
fi
run(){ printf '  # %s\n' "$*"; if [ "$DRY_RUN" = 1 ]; then printf '    (dry-run)\n'; else "$@"; fi; }

echo "== STEP 1 (AGENT-SAFE, source side): read-only pull principal + audit grants =="
run proxmox-backup-manager user create "$PULLER"
run proxmox-backup-manager acl update "/datastore/$STORE" DatastoreAudit --auth-id "$PULLER"
for ns in $NS_LIST; do
  run proxmox-backup-manager acl update "/datastore/$STORE/$ns" DatastoreAudit --auth-id "$PULLER"
done
# NOTE: DatastoreAudit at the datastore ROOT adds a read principal to the existing
# #301 commingled union; it grants NO write/delete (that is the point of a puller).

echo
echo "== STEP 2 (OPERATOR-RUN — SECRET): mint the pull token to a 0600 sink =="
cat <<'P2'
  # RUNS ON pbs01 console:
  umask 077
  proxmox-backup-manager user generate-token sync-puller@pbs pbs02-pull --expire 0 > /root/pbs02-pull.raw
  chmod 600 /root/pbs02-pull.raw
  proxmox-backup-manager user list-tokens sync-puller@pbs    # prove existence (name+fingerprint, never the value)
P2
echo "== STEP 3 (OPERATOR/PHYSICAL — SITE B): install PBS 'pbs02' off-site =="
echo "  - Second PBS 4.2.x on a DIFFERENT box AND different premises (NOT 10.10.10.30; the scaffold default OFFSITE_ENDPOINT 10.10.10.30:9000 is the SAME host — a fake off-site)."
echo "  - Its own ZFS pool; independent root/admin creds; network pbs02->pbs01:8007 allowed, pbs01->pbs02 management DENIED (one-way = the anti-rm property)."
echo "== STEP 4 (OPERATOR — CUSTODY, escrow BEFORE first datastore create): NEW archive key + named 2nd custodian =="
echo "  - Write & seal the NEW pbs-offsite key to paper; register a NAMED SECOND CUSTODIAN; VERIFY the escrow channel SERVES — THEN:"
echo "  # proxmox-backup-manager datastore create pbs-offsite /offsite-pool/pbs-offsite --encryption-key <typed-at-prompt, never argv>"
echo "== STEP 5 (OPERATOR, pbs02 side): one-way PULL, per-namespace, remove-vanished=false =="
echo "  # proxmox-backup-manager remote create pbs01-source --host 10.10.10.30 --auth-id 'sync-puller@pbs!pbs02-pull' --password <from-0600-file> --fingerprint <pbs01 TLS fp>"
for ns in $NS_LIST; do
  echo "  # proxmox-backup-manager sync-job create sync-$ns --store pbs-offsite --remote pbs01-source --ns $ns --schedule daily --remove-vanished false"
done
echo "  # (custos-hv02 job once populated; add it in the SAME change as its first backup)"
echo "== STEP 6 (OPERATOR/agent-observed): PROOF — recoverable != proven-protected =="
echo "  1) restore one group per tenant FROM pbs02 to a scratch VMID; verify content."
echo "  2) negative-encryption gate: move pbs02 key aside -> restore MUST be refused."
echo "  3) delete-during-retention DENIED: snapshot forget / zfs destroy on a held/protected off-site snapshot -> refused (proves the #303 rm vector is closed)."
echo "  4) promote outputs to docs/compliance/evidence/pbs02-offsite-*; record on #303/#178/#301."
echo "== Rollback (source side only): =="
echo "  proxmox-backup-manager user delete-token sync-puller@pbs pbs02-pull; acl update ... --delete 1; user delete sync-puller@pbs  (pbs02 is independent; severing the pull leaves pbs01 unchanged)"
