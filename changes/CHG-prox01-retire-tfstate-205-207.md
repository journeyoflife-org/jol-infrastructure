# CHG-prox01-retire-tfstate-205-207

- **Title**: Retire prox01 VMID 205 (`tfstate-prod-01`) and VMID 207 (`tf-runner-prod-01`) under ADR-010 / ADR-011
- **Severity**: MEDIUM (config-plane retirement; reversible via ZFS snapshots; no live workload depends on either)
- **Finding ref**: ADR-010 (local state on church control host), ADR-011 (four control planes, laptop church-only); supersedes change record **JOL-TFRUNNER-20260925-01**; relates issue **#208** (no backup covered 205/207) and **#253** (backend.tf→local)
- **Host**: prox01 (10.60.60.10, Dell R640, standalone PVE 9.2.2)

- **Recovery point (snapshots taken 2026-12-17 — NOT yet durable):**
  - `rpool/data/vm-205-disk-0@pre-retire-20261217`
  - `rpool/data/vm-207-disk-0@pre-retire-20261217`
  - Both 0B used (guests hung/stopped, no writes).
  - ⚠ **CRITICAL: a ZFS snapshot is a child of its zvol. `qm destroy --purge` destroys the zvol and every child snapshot with it — so these snapshots are NOT a recovery point until made independent.** Before any destroy, either `zfs send` each snapshot to an off-host/standalone dataset, or `zfs clone` it to a persistent dataset that `qm destroy` will not touch. Until that is done, the destroy pre-check below is UNMET.

- **State-export gate — CLOSED (no in-guest pg_dump possible or needed):**
  - 205 reported `status: running` at QEMU level but the guest never reached a working OS: `qm agent 205 ping` → "QEMU guest agent is not running"; `ping 10.60.60.32` → 100% loss; `tcp/22` → timeout; `tcp/5432` → no route to host.
  - Boot was previously blocked by `storage 'local' does not support content-type 'images'` (cloud-init ISO generation), evidence the guest likely never booted cleanly since the storage drifted.
  - Conclusion: **no reachable or applied Terraform state to export**; the ZFS snapshot is the recovery point, not a `pg_dump`.

- **HARD LIMITS:**
  - The agent does **not** run `qm destroy`. Commands below are for owner execution only.
  - **No PBS backup namespace/group deletion is authorized anywhere in this change** (retention + signed restore-drill evidence survive hardware retirement — issue #183 precedent).
  - Snapshots are retained until the owner confirms the retire is final.

- **Impact if not done:** prox01 keeps two stopped, unbacked guests whose `allowed_sources`/inventory entries contradict ADR-010's local-backend decision; the retired pg state plane lingers as drift.

- **Pre-checks (all must be green before destroy):**
  - [ ] ADR-010 and ADR-011 marked **Accepted** (owner signature).
  - [ ] Off-host church state backup (t9b) provisioned and one `RESTORE-VERIFY PASS` observed — so the *new* state location is protected before the *old* plane is removed.
  - [ ] `inventory/prod/hosts.yml` tfstate-prod-01 / tf-runner entries and `ansible/roles/terraform_state_db` de-scoped in the same change (config-plane reconciliation precedes destruction).
  - [ ] Confirm no vzdump/backup job targets VMID 205 or 207 on prox01.
  - [ ] Snapshots above present: `zfs list -t snapshot | grep pre-retire-20261217`.
  - [ ] **Snapshots made INDEPENDENT of the zvol lifecycle** — `zfs send` each to an off-host/standalone dataset (or `zfs clone` to a persistent dataset `qm destroy` won't remove), and the copy verified there. Without this, destroy deletes the only recovery point.

- **Snapshot-independence procedure (MUST run before `qm destroy` — off-host, recommended):**
  The recovery point only becomes real once the snapshot lives outside the zvol that `qm destroy` removes. Run from the **workstation**, orchestrating a direct `prox01 → pbs01` send. First confirm the target pool name (do not assume it):
  ```
  # RUNS ON: workstation → pbs01 (10.10.10.30). Confirm the zpool exists and pick a DEST parent.
  ssh root@10.10.10.30 'zfs list -o name,health | head'
  ```
  Then set variables to REAL values and send (no angle-bracket literals):
  ```
  # RUNS ON: workstation
  SRC=root@10.60.60.10            # prox01 (source)
  TGT=root@10.10.10.30            # pbs01 (off-host target)
  DEST=backup-pool/retired-church-tfstate   # use the pool name confirmed above
  SNAP=pre-retire-20261217
  ssh $TGT "zfs create -p $DEST"
  for v in 205 207; do
    ssh $SRC "zfs send -nv rpool/data/vm-${v}-disk-0@${SNAP}" >/dev/null   # dry-run: size + integrity
    ssh $SRC "zfs send rpool/data/vm-${v}-disk-0@${SNAP}" | ssh $TGT "zfs receive $DEST/vm-${v}-disk-0"
    ssh $TGT "zfs list -t snapshot $DEST/vm-${v}-disk-0@${SNAP}"           # VERIFY the copy exists on target
  done
  ```
  Destroy is authorized only after both `zfs list -t snapshot` lines print on **pbs01**. Same-host fallback (weaker — same failure domain): `zfs clone rpool/data/vm-205-disk-0@${SNAP} rpool/retired/vm-205 && zfs promote rpool/retired/vm-205` (promote detaches it from the origin so `qm destroy` cannot remove it), but this does NOT survive a disk loss and is only a stopgap.

- **Commands to run (RUNS ON: workstation → prox01; owner executes):**
  ```
  ssh root@10.60.60.10 'qm status 205; qm status 207'                 # confirm state before stop
  ssh root@10.60.60.10 'qm shutdown 205 --timeout 60 || qm stop 205'  # graceful, then hard stop
  ssh root@10.60.60.10 'qm shutdown 207 --timeout 60 || qm stop 207'
  # destroy ONLY after every pre-check above is green:
  ssh root@10.60.60.10 'qm destroy 205 --purge'
  ssh root@10.60.60.10 'qm destroy 207 --purge'
  ```

- **Verification (post-destroy):**
  - `ssh root@10.60.60.10 'qm list'` → no 205/207.
  - `ssh root@10.60.60.10 'zfs list -t snapshot | grep pre-retire-20261217'` → snapshots STILL present (retained recovery point; `--purge` removes the VM config/disks but the explicit snapshot should be confirmed retained or cloned off first — verify, do not assume).
  - Inventory + role diff shows tfstate-prod-01 / tf-runner removed; `check-changelog-table.py` PASS.

- **Rollback:**
  - Before destroy: no-op (leave guests stopped).
  - After destroy, only if the snapshot was made independent first: `zfs receive`/`zfs clone` the retained off-dataset copy to a new zvol and reattach; re-create the VM config from the `/etc/pve/qemu-server` backup. If the snapshot was NOT made independent before `qm destroy --purge`, the recovery point is gone — this is the failure this record exists to prevent.
  - Decision rollback: revert ADR-010/ADR-011 to the pg backend and re-point `allowed_sources` (git revert of the change PR).

- **Window:** after ADR-010/011 Accepted **and** the off-host state backup is proven serving — not before.

- **Approver:** [[@JourneyOfLife]]  Date: ______
