# PBS Secure Backup — Per-Tenant Segregation + WORM Offsite

Production runbook for a **SOC 2 / GDPR / ISO 27001**-aligned Proxmox backup architecture
spanning three segregated tenants (`jol`, `vv`, `ca`) with an immutable offsite copy.

> **Scope**: this directory is a self-contained scaffold. It does **not** touch the live
> `jol-infrastructure` `terraform/` (frozen AWS legacy) or root `README.md` (production
> compliance records). `git init` it as its own repository.

---

## 1. Architecture

```
                        pve-prod-hv02 (10.60.60.21)  — PVE 9, VLAN 60 mgmt
   ┌──────────────────────────────────────────────────────────────────────┐
   │  Guests: 301 302 303     304 305 306      307 308 309   (templates    │
   │          └ church (jol) ┘ └ ViaVitae(vv)┘ └ CustosArcae(ca)┘  9000/9003│
   │               │                │                 │        EXCLUDED)   │
   │        vzdump job @01:00  vzdump @01:30    vzdump @02:00  (Terraform)  │
   │        prune: keep-d7/w4/m6 (ONE pruner per ns — never a 2nd job)     │
   └───────────────┼────────────────┼─────────────────┼───────────────────┘
                   │ pbs-jol        │ pbs-vv          │ pbs-ca     (TLS fp pinned)
                   ▼                ▼                 ▼
   ┌──────────────────────────────────────────────────────────────────────┐
   │  pbs01  (Proxmox Backup Server 4.2.14, 10.10.10.30:8007, VLAN 10)      │
   │  datastore: pbs-store  @ /backup-pool/pbs-store                        │
   │  ┌────────────┐   ┌────────────┐   ┌────────────┐  <-- namespaces      │
   │  │  ns-jol    │   │   ns-vv    │   │   ns-ca    │      (Phase 1, API)  │
   │  └────────────┘   └────────────┘   └────────────┘                       │
   │  principal: backup-jol@pbs!jol-push  (privsep ON, ACL -> own ns ONLY)   │
   │  CLIENT-SIDE ENCRYPTION — the archive key is the whole ballgame (§5)    │
   └───────────────────────────────┬──────────────────────────────────────┘
                                    │ Sync Job (PUSH, daily 03:00)  [Phase 2]
                                    ▼
   ┌──────────────────────────────────────────────────────────────────────┐
   │  MinIO offsite (S3, 10.10.10.30:9000)                                  │
   │  bucket: pbs-offsite — VERSIONING + OBJECT LOCK (COMPLIANCE mode, WORM)│
   │  svc acct: pbs-sync (rw to THIS bucket only)                           │
   │  = the copy that survives a full PBS-host compromise / ransomware      │
   └──────────────────────────────────────────────────────────────────────┘
```

**Why three separate namespaces + users + tokens (not one)** — ISO 27001 **A.8.13**
information segregation and AGENTS.md §0.2: the church tree (GDPR Art. 9 special-category)
and the marketplace tree must never merge into a single audit surface. A marketplace
credential must be unable to even *enumerate* church backups.

---

## 2. Repository layout

```
pbs-secure-backup/
├── README.md                      # this runbook
├── requirements.txt               # requests, boto3, urllib3
├── .gitignore                     # state/tfvars/keys are NEVER committed
├── scripts/
│   ├── setup_pbs_identities.py    # Phase 1 — namespaces/users/tokens/ACLs (PBS REST)
│   ├── setup_minio_s3.sh          # Phase 2 — bucket + Object Lock + svc acct (mc)
│   └── verify_compliance.py       # Phase 5 — independent PASS/FAIL audit report
└── terraform/
    ├── providers.tf               # bpg/proxmox provider
    ├── variables.tf               # secrets + storage names (sensitive-marked)
    ├── main.tf                    # 3 vzdump jobs (GFS retention)
    ├── backend.tf                 # local now; MinIO S3 + use_lockfile migration path
    ├── outputs.tf                 # non-secret summary
    └── terraform.tfvars.example   # copy to terraform.tfvars (git-ignored)
```

---

## 3. Prerequisites

> **Every command block states the machine it runs on.** Pasting a block into the wrong
> terminal is a known fleet incident class — read the label before you press Enter.

**RUNS ON: workstation (Ubuntu 26.04)**
```bash
# Isolated venv (never pip-install into the system interpreter)
python3 -m venv .venv && source .venv/bin/activate
pip install -r requirements.txt
pip install --require-virtualenv -r requirements.txt   # belt-and-braces

# Tool floors
command -v terraform && terraform version            # >= 1.6
command -v mc && mc --version                        # MinIO client
```
Access required: workstation can reach `10.10.10.30:8007` (PBS), `:9000` (MinIO),
`10.60.60.21:8006` (PVE). The PBS TLS fingerprint (`terraform/variables.tf`) must match the
appliance — capture it with the block in §4 step 0 and reconcile before trusting it.

---

## 4. Execution order

### Phase 1 — PBS identities (namespaces / users / tokens / ACLs)

**RUNS ON: workstation** (targets PBS `10.10.10.30:8007`)
```bash
# 0. Pin the TLS fingerprint (public data — safe to record)
openssl s_client -connect 10.10.10.30:8007 </dev/null 2>/dev/null \
  | openssl x509 -fingerprint -sha256 -noout

# 1. Provide the root credential via ENV, never a CLI argument (shell-history leak)
read -rs PBS_ROOT_PASSWORD && export PBS_ROOT_PASSWORD

# 2. Provision the three tenants
python3 scripts/setup_pbs_identities.py --store pbs-store
```

The script creates, per tenant: namespace → passwordless user → **privsep=1** token →
two ACL grants on the **token auth-id** (`DatastoreAudit` on `/datastore/pbs-store`,
`DatastoreBackup` on `/datastore/pbs-store/<ns>`).

> **Fleet-proven gotcha encoded in the script:** ACLs granted only to the *parent user* are
> **ignored** when the client authenticates as `user@realm!token` — the grant must name the
> **token** auth-id, or vzdump fails with `missing Datastore.Backup`. Also keep **exactly one
> role line per (path, principal)** — a second line shadows the first and silently narrows it.

**Custody:** the token secret prints **once** and can never be re-read. Pipe it straight to
your secret store; if it appeared on a shared screen, **rotate** it.

### Phase 2 — MinIO WORM offsite

**RUNS ON: workstation** (targets MinIO `10.10.10.30:9000`)
```bash
export MINIO_ADMIN_ACCESS_KEY=... MINIO_ADMIN_SECRET_KEY=...
export MINIO_SVC_ACCESS_KEY=...    MINIO_SVC_SECRET_KEY=...
bash scripts/setup_minio_s3.sh
```

> **Hard constraint:** Object Lock can only be set **at bucket creation**, on an **empty**
> bucket. The script uses `mc mb --with-lock` (which also turns on Versioning) and **refuses
> to run** if the bucket already exists *without* locking — that state is a compliance failure
> you must remediate deliberately, not overwrite.

**Wire it into PBS (Web UI — `https://10.10.10.30:8007`, browser session, not CLI):**

1. **Configuration → Remotes → S3**: *New*.
   - Host `10.10.10.30:9000`, Path-Style **on**, Bucket `pbs-offsite`, Region `us-east-1`
   - Access Key / Secret Key = the Phase 2 service account.
   - Accept the TLS/endpoint and save. Test with *Content → refresh*.
2. **Administration → Sync Jobs → S3**: *New*.
   - **Mode: Push** (PBS → remote), **Remote**: the S3 remote above, **Bucket/Subpath**:
     `pbs-offsite/<tenant>` (one sync job per namespace to preserve segregation on the offsite
     side too).
   - **Schedule: `daily at 03:00`** (after the 01:00–02:00 vzdump window so the day's snapshots
     exist before they sync).
   - Enable "remove vanished" **off** — immutability is the point; let retention, not sync,
     decide deletion.
   - Save, then **Sync Now** once to prove the path.

### Phase 3 & 4 — Terraform vzdump jobs

**RUNS ON: workstation** (targets PVE `10.60.60.21:8006`)
```bash
cd terraform
cp terraform.tfvars.example terraform.tfvars    # EDIT, then chmod 600 — it is git-ignored

# Prefer env injection so no plaintext token hits disk:
export TF_VAR_pve_api_token='...'
export TF_VAR_tenant_tokens='{"jol":"...","vv":"...","ca":"..."}'

terraform init
terraform validate
terraform plan          # REVIEW before apply (SOC 2 CC8.1 change control)
terraform apply
```

**Pre-flight (must be true before apply) — RUNS ON: pve-prod-hv02**
```bash
# The pbs-jol/pbs-vv/pbs-ca storage objects must already exist (browser-registered,
# because each carries a tenant token). Use the CLUSTER oracle, NOT the node path:
pvesh get /storage/pbs-jol && pvesh get /storage/pbs-vv && pvesh get /storage/pbs-ca
qm list                 # re-read VMIDs — a new guest must be added to the job in the SAME change
```

### Phase 5 — Verification (do-not-trust gate)

**RUNS ON: workstation**
```bash
export PBS_ROOT_PASSWORD=...                              # tokens can't read /access/*
export AWS_ACCESS_KEY_ID=... AWS_SECRET_ACCESS_KEY=...    # MinIO svc acct
python3 scripts/verify_compliance.py
```
Prints a SOC 2 / ISO 27001 audit report with a hard exit code — use it as a CI gate.

---

## 5. ⚠️ CRITICAL — Encryption key custody (the control that has already failed once)

> **🛑 THE ARCHIVE ENCRYPTION KEY IS CLIENT-SIDE. IF IT IS LOST, THE BACKUPS ARE
> PERMANENTLY UNDECRYPTABLE CIPHERTEXT — AND NO AMOUNT OF "OFFSITE COPIES" SAVES YOU.**
>
> **Print each PBS client key and store the paper copy in a PHYSICAL SAFE with a NAMED
> SECOND CUSTODIAN.** Losing this key is itself a violation of **GDPR Article 32**
> ("ability to restore the availability and access to personal data"), regardless of how
> many WORM replicas exist.

This is not theoretical. The fleet previously lost a sole-custodian archive key that existed
only on a single-node host; every retained snapshot in those namespaces became permanently
unreadable ciphertext. The lessons encoded above follow directly from that incident:

- **Escrow BEFORE the first backup**, not after. A key that has never been proven serving is
  a configuration, not a control.
- **Named second custodian** must exist before any tenant namespace is created.
- **Two restore gates** per tenant, both mandatory before declaring a VM "protected":
  1. *Negative gate*: move the `.enc` file aside and **prove the restore is REFUSED**
     (encryption is mandatory, not optional).
  2. *Positive attestation*: prove the escrowed paper key actually **decrypts** a restore —
     because the negative gate also proves nobody could recover if the sole holder vanished.
- A hash-agreement check validates **consistency, never existence** — reject empty input and
  the SHA-256 of the empty string (`e3b0c442…`) as forbidden values at every secret prompt.
- Retention obligations **survive hardware retirement**: deleting a host's config never
  authorises deleting its backup namespace.

---

## 6. Compliance control map

| Control | Framework | Where enforced here |
|---|---|---|
| Least-privilege, per-tenant tokens | ISO 27001 A.5.15/A.8.2, SOC 2 CC6.1 | Phase 1 (`privsep=1`, scoped ACL) |
| Information segregation (no commingling) | ISO 27001 A.8.13, GDPR Art. 5(1)(f) | Phase 1 namespaces + Phase 3 per-tenant jobs |
| Access revocability | SOC 2 CC6.2 | Phase 1 tokens (delete = revoke) |
| Recoverability / restore availability | GDPR Art. 32(1)(c) | Phase 2 WORM offsite + §5 drills |
| Tamper-evident immutable record | SOC 2 CC6.7/CC7.4, ISO 22095 | Phase 2 COMPLIANCE-mode Object Lock |
| Change control / IaC provenance | SOC 2 CC8.1, ISO A.8.19 | Terraform pins + §0.3 snapshot/CHANGELOG |
| **Verification, not assertion** | AGENTS.md §0.4 | Phase 5 `verify_compliance.py` (exit code) |

Per AGENTS.md §0.4, **nothing is declared operational until `verify_compliance.py` returns
0 and a restore drill (both §5 gates) is recorded with command output.** Unverifiable items
are marked `⚠ UNVERIFIED — manual check required`, never assumed green.

---

## 7. Rollback (§0.3)

- Phase 1: `python3 scripts/setup_pbs_identities.py` is idempotent; to unwind, delete the
  token/user via the PBS UI and remove the namespace directory. Snapshot PBS config first.
- Phase 2: Object Lock cannot be removed once set — a wrong bucket is **recreated, not edited**.
- Phase 3/4: `terraform destroy` removes only the vzdump jobs (storage was created out of band
  and is untouched).
- Pre-change: `qm snapshot` isn't applicable to PBS config; back up `/etc/proxmox-backup/*`
  with a `.bak.<timestamp>` and open a change ticket before any live mutation.
