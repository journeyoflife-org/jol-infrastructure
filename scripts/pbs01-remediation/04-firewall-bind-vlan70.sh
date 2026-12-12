#!/usr/bin/env bash
# dry-run idiom '[ test ] && echo || run' is intentional; config vars are audit documentation
# shellcheck disable=SC2015,SC2034
# =============================================================================
# 04-firewall-bind-vlan70.sh    *** PRINT / REVIEW ONLY — NEVER AUTO-APPLIES ***
# FINDING  : N-1 — sshd/8007/9100 exposed on 10.70.70.10 (VLAN 70 iSCSI nic1)
# HOST     : pbs01 (for reading current listeners)  — the OUTPUT is a proposed diff
# INVOKE   : ssh pbs01 'bash -s' < scripts/pbs01-remediation/04-firewall-bind-vlan70.sh \
#              | tee docs/audit/pbs01-2026-12/evidence/n1-firewall-proposal-$(date -u +%Y%m%dT%H%M%SZ)-pbs01.txt
# SAFETY   : this script WRITES NOTHING and LOADS NOTHING. It emits an nftables block
#            and a MikroTik alternative for HUMAN review. Applying a firewall change is a
#            separate, signed change window; wrong input/output chain order can lock SSH.
# =============================================================================
set -euo pipefail
MGMT="10.10.10.30/24"; MGMT_IP="10.10.10.30"; PBSV4="10.60.60.0/24"; LLM="10.30.30.10"
V70="10.70.70.0/24"; V70_IP="10.70.70.10"; V85_IP="10.85.85.10"   # VLAN85 not yet cabled (C-1)

echo "### READ-ONLY current iSCSI-VLAN exposure on pbs01:"
ss -tlnp | awk '$4 ~ /:22 |:8007 |:9100 /' || true

cat <<NFT
# ---- PROPOSED nftables (REVIEW ONLY) — bind mgmt services to VLAN10 (+85 when cabled),
# ---- allow ONLY iSCSI (3260) inbound on the VLAN70 address. Append AFTER the existing
# ---- PBS input chain so 8007-for-approved-CIDRs rules still win. DO NOT paste blind.
table inet jol_pbs01_n1 {
  chain input {
    type filter hook input priority 0; policy drop;
    iif lo accept
    ct state established,related accept
    # mgmt + PBS API + exporter: only from the mgmt/backup/LLM CIDRs, NOT from VLAN70
    ip saddr { ${MGMT}, ${PBSV4}, ${LLM}/32 } tcp dport { 22, 8007 } accept
    ip saddr { ${MGMT}, ${PBSV4} }           tcp dport 9100 accept
    # VLAN70 (iSCSI): initiators -> only 3260. Explicitly EXCLUDE 22/8007/9100/111.
    ip saddr ${V70} tcp dport 3260 accept
    # (when VLAN85 is cabled) ip saddr 10.85.85.0/24 tcp dport { 8007 } accept
    # reject everything else from VLAN70 to mgmt ports so it is logged, not just dropped
    ip saddr ${V70} tcp dport { 22, 8007, 9100, 111 } log prefix "PBS-N1-DENY: " counter drop
  }
}
# Alternative (minimal, non-overlapping): bind daemons to the mgmt IP directly —
#   sshd:   ListenAddress ${MGMT_IP}
#   exporter: --web.listen-address=${MGMT_IP}:9100   (drop the *:9100 in the unit/env)
#   pbs 8007 has no per-IP bind knob -> must use the firewall above.
NFT

cat <<MIK
# ---- RECOMMENDED LOCATION: MikroTik RB5009, not on-host ----
# Prefer enforcing at the router for the VLAN70 inter-VC if it is routed:
#   /ip firewall address-list add list=pbs-mgmt list=10.10.10.0/24
#   /ip firewall filter add chain=forward action=drop src-address=10.70.70.0/24 \\
#       dst-address=10.10.10.30 protocol=tcp dst-port=22,8007,9100,111
# WHY: pbs01 already relies on nftables to restrict 8007; adding a second, on-host
#      table risks chain-order conflicts and a self-lockout over a single NIC box.
#      The VLAN70 exposure only matters if initiators are ROUTED to 10.10.10.30 —
#      if 10.70.70.0/24 is a flat L2 segment with no route to mgmt, the router-side
#      rule is the correct single chokepoint. Operator to confirm routing first.
MIK

echo "### ARTIFACT ONLY — nothing applied. See CHG notes for the two options + tradeoff."
