# Runbook — Re-provision the fleet secrets/custody store (post #195 loss)

Scope: standing up a NEW authoritative secrets/custody store after the on-prem
Vaultwarden was found gone with no backup (#195), so #189 (new pbs01 archive key)
and the SOPS age identities have a serving escrow channel. PROCEDURE ONLY — this
file contains NO secret values, and none may ever enter argv, shell history, chat,
or this repository.

## Governing rule (#200): serving-proof before minting
A control that is merely documented is UNATTESTED. Do NOT mint any new identity or
archive key until the store exists, is proven serving, AND a backup->restore drill
has passed. The 2026 loss happened precisely because "escrowed in Vaultwarden" was
asserted and never re-verified.

## Decision fork (owner must choose)
A. Rebuild a hardened multi-custodian Vaultwarden (full enterprise posture), or
B. Paper escrow for the pre-launch phase, consistent with the hv03 vmdata decision
   (#185 / key-custody.md): one sealed paper copy + a register row + an
   import-from-paper recovery attestation as the serving-proof. Dual-media custody
   deferred to a trigger (first real personal/payment data, second tenant VM, first
   hardware fault, or any SLA commitment).

## Mandatory controls (both forks)
1. Named SECOND custodian recorded BEFORE the first secret is minted (the
   single-custodian design is what made the lost pbs01 key irrecoverable).
2. Image PINNED by digest (fixes defect V3 `:latest`), not `latest`.
3. SIGNUPS_ALLOWED=false (V1); ADMIN_TOKEN generated at a TTY and stored in the
   store itself, never in argv/chat/repo (V2).
4. TLS front door on loopback 127.0.0.1:8443 via scripts/maintenance/
   vaultwarden-tls-frontdoor.sh (V5); 8443 is taken, PBS tunnels use 8444.
5. Backup SCHEDULED and RESTORE-DRILLED: scripts/maintenance/vaultwarden-backup.sh
   with an OFFSITE_DIR, run once, then a real restore verified (V4 — the failure
   that caused the loss). A backup never restored is not a backup.

## Build + verification gates
- [ ] store provisioned (fork A) or paper sealed + register row written (fork B)
- [ ] second custodian named and recorded
- [ ] serving-proof: /alive -> HTTP 200 (fork A) OR import-from-paper attestation
      succeeds (fork B)
- [ ] backup taken AND restore drill passed; evidence logged date+operator+RTO
- [ ] only THEN mint the new pbs01 .enc (#189) and register hv02 (#178)

## Cross-refs
#195 vault loss, #196 plaintext age identities (surviving copies), #200 serving-proof
rule, #189 pbs01 key, #178 hv02 PBS, #185 hv03 paper-escrow precedent.
docs/compliance/sops-age-key-custody-plan.md still asserts "Vaultwarden
(authoritative)" — currently FALSE; reconcile to the chosen fork.

---

## Fork B execution — pbs01 archive key (#189) with paper escrow

Order is NON-NEGOTIABLE: the sealed paper must exist BEFORE any key is minted.
No secret value ever enters a terminal, chat, argv, or this repository.

### Hard rule learned the expensive way (#195, CLI-leak class)
`proxmox-backup-manager user generate-token` prints the secret to stdout, and a
whole-block paste leaks it. Therefore the pbs01 encryption key and backup token
are provisioned **browser-to-browser only**: created in the PBS GUI
(https://10.10.10.30:8007), copied from the one-time dialog to the clipboard, and
pasted straight into the consuming PVE form field. When any command's output CAN
contain the secret, report only that it succeeded — never the output.

### Steps (human, at the console/GUI)
1. **Choose the passphrase off-terminal**: book/dictionary random page, 4+ unrelated
   words joined with hyphens (clears 20 chars naturally); no project tokens. Pen and
   paper only — never typed anywhere first.
2. **Write it on paper, seal it, place it in the safe** — BEFORE minting.
3. **Name the second custodian** and record it (the single-custodian design is what
   made the lost key irrecoverable). If none exists yet, record it as an explicit,
   dated, expiring risk (same posture as hv03 #185).
4. **Create the storage entry with the key via the GUI** (Datacenter > Storage >
   Add > PBS, host 10.10.10.30, namespace jol-hv02, pinned TLS fingerprint, and the
   encryption key entered in the GUI field — never argv). This writes
   /etc/pve/priv/storage/pbs01.enc on hv02.
5. **Import-from-paper serving-proof attestation** (this is the control, not the
   mint): run a small test vzdump to jol-hv02, then restore it reading the key
   **from the paper**, and confirm it decrypts. Record date + operator + result.
   A key that has never been restored-from is not proven.

### Register row to append to docs/compliance/sops-age-key-custody-plan.md
(metadata only — fill Verified/Custodian/Status after the attestation; the value
itself is NEVER recorded here):

| Secret | Held where (class only) | Verified to open the volume? | Custodian | Status |
|---|---|---|---|---|
| pbs01 archive encryption key, namespace `jol-hv02` | sealed paper in safe + register row | <PENDING attestation> | <owner> + <named second custodian> | PENDING until step 5 passes |

### Then #178 completes
With the key serving and attested, the nightly vzdump job (prune
keep-daily=7,keep-weekly=4,keep-monthly=6, namespace-scoped) is the remaining
step; the exact `pvesm`/job sequence is in docs/runbooks/hv02-offsite-pbs-onboarding.md.
