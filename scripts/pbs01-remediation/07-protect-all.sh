#!/usr/bin/env bash
# =============================================================================
# 07-protect-all.sh   — Control B of docs/runbooks/pbs01-recurrence-hardening.md
# FINDING  : incident #303 — point-in-time immutability hold on all live snapshots
# HOST     : pbs01 — RUNS ON: pbs01 console (root)
# PURPOSE  : mark every EXISTING snapshot in the live namespaces `protected` so
#            prune / destroy / API deletion refuse them. Complements Control C
#            (blanket prune disabled). NOT WORM: a filesystem mv/rm (the actual
#            #303 vector) bypasses this flag — only Control D (off-site immutable)
#            survives that. Future nightly snapshots are NOT covered; re-run to
#            extend the hold.
# INVOKE   : preview (default, no writes):  bash 07-protect-all.sh
#            apply:                          DRY_RUN=0 bash 07-protect-all.sh
#            override ns:                    NS_LIST="jol-hv02" DRY_RUN=0 bash …
# REQUIRE  : `proxmox-backup-client login --repository "$REPO"` first (interactive).
# =============================================================================
set -uo pipefail
shopt -s nullglob
REPO="${REPO:-root@pam@localhost:pbs-store}"
NS_LIST="${NS_LIST:-jol-hv02 jolarca-hv02 jolarca-hv03}"
BASE="${BASE:-/backup-pool/pbs-store/ns}"
DRY_RUN="${DRY_RUN:-1}"
echo "[pbs01] protect-all REPO=$REPO DRY_RUN=$DRY_RUN ns=[$NS_LIST]"

# 1) enumerate snapshots via globs (authoritative, read-only, shellcheck-clean)
snaps=()   # each: "<ns>|<type>/<id>/<time>"
for ns in $NS_LIST; do
  for type in vm host; do
    for iddir in "$BASE/$ns/$type"/*/; do
      id="${iddir%/}"; id="${id##*/}"
      for snapdir in "$iddir"2*/; do
        ts="${snapdir%/}"; ts="${ts##*/}"
        snaps+=("$ns|$type/$id/$ts")
      done
    done
  done
done
echo "[pbs01] enumerated ${#snaps[@]} snapshots"
if [ "${#snaps[@]}" -eq 0 ]; then
  echo "FATAL: 0 snapshots enumerated — wrong BASE/NS_LIST or namespaces empty"
  exit 2
fi

# 2) apply (dry prints; DRY_RUN=0 writes)
ok=0; fail=0
for e in "${snaps[@]}"; do
  ns="${e%%|*}"; snap="${e#*|}"
  if [ "$DRY_RUN" = 1 ]; then
    echo "[dry] protect $ns :: $snap"
  elif proxmox-backup-client snapshot protected update "$snap" true --repository "$REPO" --ns "$ns" 2>/tmp/pb-protect.err; then
    ok=$((ok+1)); echo "[ok] $ns :: $snap"
  else
    fail=$((fail+1)); echo "[FAIL] $ns :: $snap :: $(head -1 /tmp/pb-protect.err 2>/dev/null)"
  fi
done
if [ "$DRY_RUN" = 1 ]; then
  echo "[pbs01] DRY only — nothing written. Re-run with DRY_RUN=0."
  exit 0
fi
echo "[pbs01] update OK=$ok FAIL=$fail of ${#snaps[@]}"

# 3) VERIFY — authoritative per-snapshot getter (do NOT grep 'snapshot list' format)
vp=0
for e in "${snaps[@]}"; do
  ns="${e%%|*}"; snap="${e#*|}"
  out="$(proxmox-backup-client snapshot protected show "$snap" --repository "$REPO" --ns "$ns" 2>/dev/null)"
  case "$out" in *true*|*True*|*" 1"*) vp=$((vp+1));; esac
done
echo "[pbs01] verified-protected=$vp of ${#snaps[@]} (must equal total; if 0 the login expired)"
e0="${snaps[0]:-}"
if [ -n "$e0" ]; then
  ns0="${e0%%|*}"; snap0="${e0#*|}"
  echo "[sample] protected show $snap0 => $(proxmox-backup-client snapshot protected show "$snap0" --repository "$REPO" --ns "$ns0" 2>&1 | head -1)"
fi
# Rationale: the ROLLBACK line below is a literal example — $REPO/$ns must not expand.
# shellcheck disable=SC2016
echo 'ROLLBACK: per snapshot -> proxmox-backup-client snapshot protected update "<snap>" false --repository "$REPO" --ns "<ns>"'
