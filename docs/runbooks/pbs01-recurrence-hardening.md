# pbs01 — Recurrence Hardening Plan (incident #303)

> Grounded on live reads 2026-12-23 (`ssh pbs01`): `pbs-store-prune` job has **no `ns` scope** and the
> Nov/Dec task logs prove it recursed **all** namespaces ("root namespace, down to full depth");
> `root@pam` has **no TFA**; **0** snapshots are `protected`; live groups jol-hv02=9, jolarca-hv02=6,
> jolarca-hv03=72, custos-hv02=0.
>
> **Read this first — the honest limit.** The incident was a filesystem `mv`→`rm -rf` by `root`. Controls
> A/B/C below stop the *scheduled prune* and *API* deletion paths and raise the bar on errant/unauthorised
> use, but **none of them stop a root shell with a console**. Only Control **D (off-site immutable copy)**
> survives a total local wipe. Do all four; treat A–C as necessary, not sufficient.

## Sequencing rule
No GO until the operator signs (SOC 2 CC8.1). Dry-run default. **pve/hv02/hv03/pbs01 have NO IPMI/OOB**, so
any change to authentication (Control A) MUST escrow a recovery path BEFORE enabling — a bad TFA reset
becomes a physical-access lockout.

---

## Control A — MFA on `root@pam` (reduce unauthorised/errant admin)
- **Vector closed:** remote/API/web password login as root without a second factor. **Does not** stop a person at the physical console.
- **Pre-req (MANDATORY, ordered):** escrow the TOTP recovery secret + a break-glass root credential to sealed paper with a named custodian BEFORE enabling (no OOB to reset). Confirm the escrow is **serving**.
- **Ensure no bypass:** a broad admin API token silently defeats TFA. `proxmox-backup-manager user token list root@pam` must be empty; do not mint power tokens (memory: Datacenter/PBS-wide tokens bypass second factor).
- **Steps (human, RUNS ON pbs01 console / browser on :8007):** add TFA (TOTP or WebAuthn) via the UI (secret never through chat/argv), verify a *second* login prompts for it, keep the first session open until confirmed. CLI equivalent exists but UI avoids the secret-in-transcript class.
- **Acceptance:** `user tfa list root@pam` non-empty; a fresh login demands the factor; recovery paper sealed + registered.
- **Rollback:** remove the TFA entry (`user tfa remove`); recovery kept.

## Control B — `protect` the retention representatives (stop prune + API deletion)
- **Vector closed:** the scheduled `pbs-store-prune` and any API/`proxmox-backup-manager` deletion skip `protected` snapshots. **NOT** a `rm -rf`.
- **Scope:** do NOT protect all 72 jolarca-hv03 groups (defeats retention). Protect the **keep-weekly/keep-monthly representatives** + any group that is a restore-drill evidence artifact. Target live namespaces: `jol-hv02` (vm/301-303), `jolarca-hv02`, `jolarca-hv03`. `custos-hv02`/316: apply on first push.
- **Mechanism (human, needs interactive `proxmox-backup-client login` on pbs01 — no cached login over non-interactive SSH):** `proxmox-backup-client snapshot protected update <backup-id> --protected true --repository …` per group/snapshot (audit runbook `06-PROTECT-PREREQ.md`), or the API `PUT …/snapshot … protected=true`.
- **Acceptance:** `find ns/<live> -maxdepth 4 -name '.protected' | wc -l` > 0 and matches the intended representative set; a `prune-job run` dry/observed next cycle leaves protected groups intact (snapshot count does not drop below the protected set).
- **Rollback:** `snapshot protected update … --protected false`.

## Control C — gate the root-level prune job (the unscoped footgun)
- **Measured risk:** `pbs-store-prune` (`store pbs-store`, **no `ns`**, `keep-last 1`, 03:00 nightly) recurses ALL namespaces. One edit (or an over-aggressive keep) mass-prunes every tenant, including retention-held groups.
- **Why the blanket job is wrong here:** the PVE **vzdump nightly jobs already carry namespace-correct `prune-backups`** (PVE injects `--ns <ns>` per client invocation — memory). So per-tenant pruning is already done at the node layer; the appliance-wide prune is **redundant and the more dangerous of the two** (it violates the "exactly one pruner per namespace" invariant by acting across all).
- **Preferred fix (Option 1, lowest risk):** **disable** `pbs-store-prune` and let the per-node vzdump jobs own pruning.
  ```
  # RUNS ON pbs01 (human GO)
  proxmox-backup-manager prune-job update pbs-store-prune --disable 1
  ```
- **If appliance-side prune is required (Option 2):** delete the blanket job and create **one `ns`-scoped prune job per namespace** (each with `store pbs-store --ns <ns> --protected-floor`), so no job can touch another tenant.
- **GC:** leave the scheduled `gc-schedule sat 04:30` — GC only reclaims **unreferenced** chunks; it is **not** the deletion vector (the `rm` + subsequent GC finalized it). No change needed to GC beyond not running it against a wiped ns.
- **Acceptance:** `prune-job list` shows either the blanket job disabled, or only namespace-scoped jobs (the `ns` column populated per row).

## Control D — off-site immutable copy (the only anti-`rm` control) — REQUIRED
- **Rationale:** A–C are local. The incident proves a single appliance + one root shell = catastrophic, already-realised loss. Survivability requires a copy a local wipe cannot reach.
- **Design:** second PBS instance **or** S3/object-lock (WORM) target; nightly `sync-job` replicating the live namespaces (jol-hv02, jolarca-hv02/03, custos-hv02); object-lock retention ≥ the compliance period; off-site/network-isolated. Ties to audit **H-3** and **#178** off-site obligation; feeds the datastore/appliance-split decision **#301**.
- **Acceptance:** a `sync-job`/remote exists; a restore is proven from the off-site copy after simulating loss of one group.
- **Owner:** DPO/architecture (needs the DPIA/split determination in #301/#303).

## Cross-cutting
- Restrict + alert on local console root logins (the vector was a local pts session): enable auth alerting so an unscheduled root console session on pbs01 pages the operator.
- Do NOT run the P1.3 `acl.cfg:3` revoke until #303 forensics release it (evidence).
- Land each control with its own snapshot/backup + CHANGELOG row; #303 tracks closure.

## Do-now vs plan
- **Do now (cheap, reversible, high value):** Control C Option 1 (disable blanket prune) + Control B protect on the live keep-representatives.
- **Schedule (needs human/physical steps + escrow):** Control A (MFA, escrow-first), Control D (off-site immutable — the real fix).
