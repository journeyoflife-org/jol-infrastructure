# hv02 backup and restore drill — prepared command set (STEP 2B)

**Target**: prove off-host backup + verified restore for `pve-prod-hv02` before any workload is
accepted on it. Subject = the STEP 3 pilot (VMID **300**, `docs/runbooks/hv02-pilot-vm-and-template.md`),
destination = `pbs01` (PBS 4.2.14, `10.10.10.30`) datastore `pbs-store`, namespace **`jol-hv02`**,
principal `hv02-backup@pbs!hv02-token`. Scratch restore target = VMID **399** (amendment requested on #174
at 13:39Z — not yet ratified by the human). CA findings are tracked as issue **#176**.

**Status**: **HELD — the recovery gate CANNOT be closed today.** Three independent upstream
blockers, all measured 2026-12-01 (not assumed):

| # | Blocker | Measured at |
|---|---------|-------------|
| 2B-B1 | **There is nothing to back up.** 0 qemu conf files, 0 templates, `/cluster/resources --type vm` = `[]`. The authorised template build (issue #175) has not been executed by the human, so STEP 3's pilot does not exist. | 13:29:29Z, 13:30:00Z probes |
| 2B-B2 | **There is no off-host target registered.** `storage.cfg` contains exactly two stanzas (`local`, `local-lvm`); no `pbs` stanza; `/etc/pve/priv/storage` ABSENT; `/cluster/backup` = `[]`. STEP 2A Phase 4 was never executed, and its Phase 0 precondition (workstation → pbs01 admin path) is still broken. | 13:29:29Z probe |
| 2B-B3 | **There is not even a local VZDump volume.** `hdd-backup` does not exist: `pvesm list hdd-backup` → `storage 'hdd-backup' does not exist`, `/dev/sda` has no filesystem and no mount, no `fstab` line, and `jol-hv02-diskprep.service` **failed** (`Main process exited, code=exited, status=1/FAILURE`, 2026-12-01T03:38:29 node-local). Issue #173's build half therefore never completed. | 13:29:29Z, 13:30:00Z probes + journal |

What this pass **does** deliver: the drill proven to the limit of what is measurable without a
subject (every verb, option and field below was read off the installed node), the agreed schedule /
retention / RPO-RTO / ownership table, and the **ca-vault recovery proof, which found seven measured
defects** (§Phase E, raised as issue **#176**). No production object was created or modified in this step.

**Compliance**: SOC 2 CC6.5, CC7.1, CC8.1, A1.2 (recovery), A1.3; ISO 27001 A.5.19, A.8.13,
A.8.14, A.8.16, A.8.22, A.8.24; GDPR Art. 5(1)(c), 5(1)(e), 5(1)(f), Art. 17, Art. 32(1)(c).

## Roles

| Role | Holder | Basis |
|------|--------|-------|
| Platform owner | JOL platform owner (operator, `journeyoflife-org/devops`) | `.github/CODEOWNERS` `*` |
| Project owner | none yet — host-level recovery control, no tenant accepted on hv02 | AGENTS.md §1 rule 1 |
| Authorized executor | human operator with root on `pve-prod-hv02` **and** `root@pam` on `pbs01` | AGENTS.md: production writes are human-executed |
| Independent reviewer | `@IterVitae` + `@journeyoflife-org/security` | `.github/CODEOWNERS` |
| **Accountable owner of the backup/restore control** | **operator (`@JourneyOfLife`)** — agreed 2026-12-01 for this step | Phase D table |

## Interface facts — measured on the installed release, not quoted from docs

A drill fails in an incident if its verbs were guessed. Each row below was executed read-only on
`pve-prod-hv02` (PVE 9.3.1) at 13:29–13:32Z on 2026-12-01.

| Question | Answer as measured |
|----------|--------------------|
| Backup verb | `/usr/bin/vzdump`; `pvesh create /nodes/pve-prod-hv02/vzdump` exists (POST only — `pvesh get` on it → `No 'get' handler defined`) |
| Restore verb | `/usr/sbin/qmrestore`. **`qm restore` does not exist.** There is no `/nodes/{n}/qemu/{vmid}/restore` route — restore is `create_vm` with an `archive` parameter |
| `qmrestore` options that matter | `--storage <ID>`, `--force <bool>` (overwrites an existing VM — must stay `0`), `--unique <bool>` ("assign a unique random ethernet address and do not adopt the guest uid of the backup"), `--allow-identity-mismatch` (default 0), `--start` (default **0**), `--live-restore` ("Start the VM immediately from the backup and restore in background" — **forbidden in this drill**), `--pool`, `--bwlimit` |
| PBS volid grammar | `PBSPlugin.pm:625` `parse_volname` matches `^backup/([^\s_]+)/([^\s_]+)/(YYYY-MM-DDTHH:MM:SSZ)$` → format `pbs-vm`, so the restore argument is **`pbs01:backup/vm/300/2026-…Z`**. ⚠ **A namespace does NOT add a segment to the volid** — corrected 16:29:50Z by reading the installed parser rather than inferring: `print_volid` (`:244-248`) builds `"${storeid}:backup/${btype}/${bid}/${time_str}"` with no namespace term, `parse_volname` accepts **exactly three** segments (so `backup/jol-hv02/vm/300/<ts>` would mis-parse `jol-hv02` as the backup *type*), and the namespace travels out-of-band — as `--ns` to the client (`:344-345`), as `?ns=` on the REST path (`:662-664`) and as an `ns` API param (`:782`), plus a separate return value in `ns()` (`:253-256`). Corroborated by the fleet's only executed namespaced restore: hv01 restored `pbs01:backup/vm/100/2026-10-22T20:44:59Z` while the archive physically sat at `/backup-pool/pbs-store/ns/jol-hv01/vm/100/…` (`docs/servers/pbs01.md:605`, evidence `pbs01-admin-ssh-20261022.txt`:383,421). Still pass the volid **verbatim as `pvesm list` returned it** — that rule is what makes the grammar question moot, and note `pvesm list` **rejects** `--namespace` (`Unknown option: namespace`, measured 16:29:50Z); listing is namespace-scoped by the stanza, not by a flag |
| Where the namespace comes from | `PBSPlugin.pm:85` `namespace => { optional => 1 }` — it is a **storage** property, not a job property; `:344` pushes `--ns $scfg->{namespace}` into `proxmox-backup-client` for every subcommand **except `status`** (so `pvesm status` figures are datastore-wide, never namespace-scoped) |
| How credentials reach the client | `PBSPlugin.pm:348-350`: `PBS_PASSWORD` from `pbs_get_password()` (the `.pw`/`.enc`/KMS helper under `/etc/pve/priv/storage/`), `PBS_FINGERPRINT` from `$scfg->{fingerprint}` — pinning is enforced by the client, so a missing `fingerprint` property means TOFU |
| Is the backup provably encrypted? | `PBSPlugin.pm:812-814`: the listing's `encrypted` field is the master-key **fingerprint** when present, else `1`. A non-empty `encrypted` on the snapshot is positive evidence, not an assumption |
| vzdump defaults on this node | `/etc/pve/datacenter.cfg` has **no `vzdump` block** → no default storage, mode or notification. `--storage` must be explicit or the job silently picks the first `backup`-capable storage (`local`, the 96 GiB root filesystem). Prepared control (STEP 2A **Phase 4b**): `pvesm set local --content iso,vztmpl,import`, the hv01 precedent — see evidence §24 PA-9 |
| Can a NIC-less guest be verified? | **NO — not for a guest built on this node.** The agent channel itself is NIC-independent (`virtio-serial`, `org.qemu.guest_agent.0`, `QemuServer.pm:3476-3477`), which is what this row used to answer, but a channel needs somebody at the other end: the ratified `release-20261017` Ubuntu 24.04 cloud image ships **no `qemu-guest-agent` package** (measured §25 T3-6), so `qm guest exec` / `agent/*` time out on 300 and on any restore of it. Verification therefore runs **host-side and offline** (§Phase B below) |
| How to read a file out of the restored guest | **Not over the agent.** `qm fileget` does not exist on PVE 9.3.1 and `pvesh get …/qemu/{vmid}/agent/file-read` needs the agent that the image lacks. The proven primitive on this node is `losetup --find --show -r -P /dev/pve/vm-<id>-disk-N` + `debugfs -R "cat <path>"` piped to `sha256sum` — measured round-trip PASS at 15:56:49Z (synthetic file sha256 `06dfab4d88a5c504ec617f6d2f8cf70e40ebf1aa570c3f5886d3d52c8b94ed9f` written with `debugfs -w` and read back identical, nothing mounted, no agent, no network) |
| Does `--mode snapshot` quiesce the guest here? | **No, silently.** `should_fs_freeze()` returns `$agent->{freeze-fs} // 1` gated only on `enabled=1`, and its own pod says it "**Does not check whether the agent is actually running**"; `qga_check_running()` is called with `$nowarn=1` on this path, so an absent agent produces one log line (`skipping guest filesystem freeze - agent configured but not running?`) and a **crash-consistent** backup. Classify every Phase A run by reading the task log — never assume application consistency |
| Is an untagged guest NIC isolated? | **No.** `bridge vlan show` after the 12:17Z reboot: `nic0 1 PVID Egress Untagged / 30 / 40`, `vmbr1 1 PVID Egress Untagged`. An untagged NIC lands in VLAN 1, not in a sandbox. `vmbr1` remains `bridge-vlan-aware yes` with `bridge-vids 30 40`, so **tagged** traffic on 30/40 works — and on tag 40 a restored clone would be live on the production guest segment. This is why Phase B deletes the NIC instead of re-tagging it |

## Prerequisite gates

| Gate | Definition | Status re-measured 2026-12-01T16:06Z (probe set 15:53–16:10Z + dry run of `.staging/hv02-step2b-drill-v1.sh`) |
|------|-----------|-------------------------------------------------------------|
| H-1 | A pilot VM exists on `local-lvm` with a known test file inside it | **FAIL** — 0 qemu configs, `/cluster/resources --type vm` = `[]`, templates 0, nextid 100; blocked by #175 execution. The test file cannot be seeded in-guest either (no agent), see Phase A.1 |
| H-2 | `pbs01` registered on hv02 with `namespace jol-hv02`, `fingerprint` pinned, token in place | **FAIL** — `storage.cfg` holds exactly two stanzas (`dir: local`, `lvmthin: local-lvm`, md5 `dffbb6c9f310c23e78e4d80ce2ad7179`), 0 `pbs` lines, `/etc/pve/priv/storage/` **absent**; STEP 2A Phases 2–4 unexecuted |
| H-3 | `ns/jol-hv02` exists on the datastore | **FAIL / PENDING** — PBS 4.2 has **no namespace CLI and no auto-creation**: the first `vzdump` against a missing namespace dies with `command error: namespace not found` (proved for `jol-hv01`, `docs/compliance/evidence/pbs01-admin-ssh-20261022.txt` §17). Must be pre-created on pbs01 by the operator |
| H-4 | The datastore encryption key is **escrowed before the first backup** | **FAIL** — client-side encryption is mandatory, not configured: hv01's negative test proved `qmrestore` is *refused* (`rc=255`, `no encryption key file found`) when `/etc/pve/priv/storage/pbs01.enc` is absent. Re-measured from hv02 at 15:53:31Z: `/etc/pve/priv/storage` does **not exist** on this node, so there is no key to escrow yet **and** any restore would be refused. STEP 2A Phase 5 stays blocked because both documented vault locations measured non-serving |
| H-5 | Scratch VMID 399 ratified fleet-wide | **CANDIDATE ONLY (not ratified)** — free **on this node** at 15:53:31Z and at 16:06:10Z (`qm status 399` rc=2, `399.conf` absent, 0 matching LVs), but 399 is outside the ratified block 300–313 and #174's amendment comment (13:38:46Z) has **no human ratification row**. Fleet uniqueness is *worse* supported than in the morning: hv01 answers no ARP on the same L2 segment (16:10:31Z, `ip neigh` INCOMPLETE) so its census cannot be read, and prox01 refuses the workstation key (`Permission denied (publickey)`, 16:07:08Z). Phase B must not start until a human approves the row **and** the operator passes `RATIFIED_399=1` |
| H-6 | Restore cannot reach the network | **PASS by construction, and now only by construction** — `--start 0` (verified default) plus deleting **every** `net*` before the first boot, asserted with `qm config 399 \| grep -cE '^net[0-9]+'` = 0 and a hard abort if it is not. The old justification ("agent transport is virtio-serial so verification still works") is void: with no agent there is nobody inside the guest to confirm it has no address, so the assertion is host-side and the only in-band proof of isolation is the absence of a NIC in the config |
| H-7 | Capacity for the scratch restore | **PASS** — re-measured 16:06:10Z: thin pool `pve/data` `data_percent` **0.00**, `vg_free` 16.00 g, root free 87 187 220 KiB (~83 GiB), 0 guests. A 20 GiB virtual pilot restores with orders of magnitude to spare; the scratch restore is a *second* copy, so the pool must hold source + scratch simultaneously |
| H-8 | ca-vault (internal CA) recovery procedure proven with synthetic data, and recovery material reachable through independent custody | **FAIL** — procedure measured broken seven ways (CA-D1…CA-D7, §Phase E, raised as issue **#176**); and **the CA does not exist anywhere reachable**: `/opt/jol/ca` absent on hv02 (13:20:15Z, re-confirmed by the 16:06:19Z dry run), Vaultwarden not serving (127.0.0.1:8090 closed), so custody is undemonstrable. **Scope correction:** this gate covers the CA/PKI surface only — the application secrets engine (HashiCorp Vault) is a **third, separate** verdict, see §Three verdicts |

---

## Phase A — back up the pilot (executor: human, on hv02)

Preconditions: H-1…H-5 all PASS. Nothing in this phase is destructive.

```bash
# A.0 identity gate — abort everything unless the prompt is the right node
hostname -s            # MUST print pve-prod-hv02
date -u +%FT%TZ        # record T0
pvesh get /nodes/pve-prod-hv02/storage --output-format text | grep -E 'pbs01|storage'
qm config 300 | grep -E '^(name|scsi|net)'   # the subject must be the pilot, nothing else

# A.1 put a known synthetic test file in the guest BEFORE the snapshot.
#     Synthetic only — no PII, no key material (AGENTS.md §0.1).
#     ⚠ SUPERSEDED 2026-12-01T16:06Z: `qm guest exec` cannot run here (the ratified image has no
#     qemu-guest-agent). Use the agent-free seed instead — the guest is STOPPED, the file is written
#     into its ext4 root with debugfs, and it is verified by hash before any backup is taken:
printf 'JOL-STEP2B-%s\n' "$(date -u +%FT%TZ)" > /root/jol-step2b-synthetic.src   # on the node
chmod 600 /root/jol-step2b-synthetic.src
sha256sum /root/jol-step2b-synthetic.src      # record → this is the artefact Phase B must reproduce
#     The seed leg ships inside the versioned executor (`--seed-agentless`; prepared as
#     `.staging/hv02-step2b-drill-v1.sh`, sha256 `eb2b54bdc0f51ab46c3ccee1e59e26285ff415b39d85f70d9b921ab7baf07954`,
#     dry-run only so far — promote it to `scripts/maintenance/` when the drill is actually executed,
#     the way hv01's offline harness was promoted to `/usr/local/bin/jol-offline-fsck-drill.sh`):
#     qm shutdown 300 → wait stopped → losetup --find --show -P → debugfs -w -R
#     "write /root/jol-step2b-synthetic.src /root/step2b-testfile" → debugfs -R cat | sha256sum must
#     equal the source hash → losetup -d, re-read for residue (detach is asynchronous) → qm start 300

# A.2 ad-hoc backup to the off-host namespace (no job needed for the drill)
vzdump 300 --storage pbs01 --mode snapshot --compress zstd --maxworkers 1
#     --mode snapshot = qemu guest-agent fsfreeze; do NOT use --mode suspend or stop on a live pilot
#     --live-restore is not a vzdump option here; --prune-backups is deliberately ABSENT
#     (see Phase D, two-pruner warning)

# A.3 read back the task, not the exit code
pvesh get /cluster/tasks --output-format json \
  | python3 -c 'import json,sys; [print(t["upid"],t["type"],t["status"],t.get("endtime","")) for t in json.load(sys.stdin) if t["type"]=="vzdump"][:5]'

# A.4 classify CONSISTENCY from the task log — this is a gate, not a footnote
pvesh get /nodes/pve-prod-hv02/tasks/<upid>/log --output-format json \
  | python3 -c 'import json,sys; print("\n".join(l["t"] for l in json.load(sys.stdin)))' \
  | grep -inE 'freeze|skipping guest filesystem'
#   "skipping guest filesystem freeze - agent configured but not running?" → the snapshot is
#   CRASH-CONSISTENT (power-loss equivalent). Say so in the record; for a database guest that is a
#   real limitation and the fix is to install the agent (a separate change record), not to reword it.
```

**Record before leaving Phase A** — task result, volid, size, and the encryption proof:

```bash
pvesm list pbs01 --content backup --output-format json \
  | python3 -c 'import json,sys; d=json.load(sys.stdin); [print(x["volid"], x.get("size"), x.get("used"), "encrypted="+str(x.get("encrypted"))) for x in d if "/vm/300/" in x["volid"]]'
# expected: volid pbs01:backup/vm/300/2026-…Z, size ≈ the 20 GiB virtual disk (compressed/deduped
#           far below it), and `encrypted` NOT empty. An empty/absent `encrypted` value means the
#           backup is unencrypted → STOP, that is a control failure, not a cosmetic gap.
```

Also record the group path that retention will act on: `ns/jol-hv02/vm/300`.

## Phase B — restore to a fresh VMID, NIC-less, and prove the data

The operator's decision 2026-12-01: **fresh VMID 399 with every restored NIC deleted before first
boot** (rather than an isolated network), because `vmbr1`'s PVID is VLAN 1 and tag 40 is the live
production guest segment — there is no "approved isolated network" on this node today.

```bash
# B.0 guard: 399 must not exist. Do NOT use --force; --force overwrites an existing VM,
#     which is exactly the "do not overwrite the source VM" prohibition.
qm status 399 2>&1 | head -1          # expect an error / does not exist
qm status 300                          # the source must be RUNNING and stay untouched

# B.0b file-level recovery straight out of the BACKUP ARCHIVE — pre-flight, OUTSIDE the RTO window,
#      creates no VM and touches no guest. Discovered on this build in probes 15-18 and pinned to a
#      measured contract in probes 19-24 (16:35:38Z -> 16:38:37Z). It serves two purposes: it is an
#      INDEPENDENT oracle for the synthetic test file (archive-side, not image-side), and running it
#      before the timed restore localises a later failure to the qemu/identity half instead of the
#      storage/key half. Do not start the T0 clock until B.0b passes.
VOL=pbs01:backup/vm/300/<BTIME-from-A.3>   # verbatim from `pvesm list pbs01 --content backup` JSON
pvesh get /nodes/pve-prod-hv02/storage/pbs01/file-restore/list \
  --volume "$VOL" --filepath '/'           # root MUST be the literal "/" - see the filepath note
pvesh get /nodes/pve-prod-hv02/storage/pbs01/file-restore/list \
  --volume "$VOL" --filepath "$(printf '/root' | base64 -w0)"          # walk the tree
pvesh get /nodes/pve-prod-hv02/storage/pbs01/file-restore/download \
  --volume "$VOL" --filepath "$(printf '/root/step2b-testfile' | base64 -w0)" --tar 0 \
  > /root/B0b-step2b-testfile
sha256sum /root/B0b-step2b-testfile     # MUST equal the A.1 hash — archive-side recovery proof
rm -f /root/B0b-step2b-testfile         # recovered plaintext never stays on the node
```

Contract facts behind B.0b, each measured on this node rather than inferred (source line numbers are
from the files read in probes 19–24):

| Fact | Measured | Consequence for the drill |
|------|----------|---------------------------|
| Both `volume` and `filepath` are **required** | probe 19, 16:35:38Z: `pvesh get …/file-restore/list` → `400 Parameter verification failed. filepath: property is missing and it is not optional` | the route exists and is parameter-verified; a bare call is not a valid probe |
| `filepath` is base64 **except for the root** | `FileRestore.pm`: `my $path = extract_param($param,'filepath') \|\| "/"; my $base64 = $path ne "/";` | pass `/` literally; every deeper path **must** be base64 or it is decoded as garbage |
| `volume` must be a parseable volid | probe 20 with `local:backup/vm/300/2026-01-01T00:00:00Z` → `unable to parse directory volume name …` (parse runs **before** the `Only PBS storages` guard) | take it verbatim from `pvesm list` — same rule as B.1 (correction 16) |
| The archive is opened **on the node**, not on pbs01 | `PBSClient.pm:470` runs `run_client_cmd(…, "list", …, "proxmox-file-restore", $namespace)`; `:188` registers that binary; `:519` same for extract | the node needs the key, the fingerprint and `/dev/kvm`; pbs01 only streams chunks |
| The encryption key is handed over as an **inherited fd** | `PBSClient.pm:52` `$secret_dir = '/etc/pve/priv/storage'`, `open_encryption_key` `:123-134`, then `push(@$cmd,'--crypt-mode=encrypt','--keyfd='.fileno($keyfd))` and `local $ENV{PBS_FINGERPRINT}` | no key or token ever appears in argv — consistent with §0.1; and B.0b **inherits the C.1 custody gate** |
| Missing key does **not** refuse — it downgrades | the `else` branch of the same code pushes `--crypt-mode=none` | expect a *different* failure text from C.1's `rc=255`; do not read it as "PBS is broken", read it as "the `.enc` is absent" (`/etc/pve/priv/storage` is ABSENT on hv02 today, 16:37:23Z) |
| Block-mode file restore **boots a hidden helper VM** | `proxmox-file-restore help list` → `--driver` accepts exactly one value, `Qemu`, described "Uses a small QEMU/KVM virtual machine to map images securely. **Requires PVE-patched QEMU**" | preconditions met on hv02: `pve-qemu-kvm 11.1.3-4`, `/usr/bin/kvm` present, `/dev/kvm` `660 root:kvm`, `svm` flag `1` (16:38:01Z) |
| The daemon side is a **loopback REST service** | `/usr/lib/x86_64-linux-gnu/proxmox-backup/file-restore/proxmox-restore-daemon` `755 root:root` 6 788 552 B, sha256 `d8d46bd91c9cd73c3581c552a865cc4fd784eade36f086cd264a8b8564eb72b5`; strings show `127.0.0.1:82` and a **vsock** control channel (`vsock://`, `pbs-client/src/vsock_client.rs`); running it manually is refused by design | during B.0b expect `ss -tlnp \| grep ':82'` to appear and disappear; it must never bind a routable address |
| Recovered bytes land in a **www-data-owned FIFO** | `file_restore_extract_prepare`: `tempdir()`, `mkfifo("$tmpdir/fifo", 0600)`, then `chown(www-data)` on **both** the dir and the fifo | mode 0600 but owner `www-data` ⇒ the pveproxy user can read recovered production data while the download runs; treat the window as sensitive and delete the output immediately |
| `--ignore-missing-signature` exists | helper help text: "Read a backup whose manifest has no signature even though an encryption key is configured. **The backup's integrity cannot be verified in that case.**" | **never** pass it. Doing so converts a control failure into a silent one |

```bash
# B.1 restore without starting (T0 = timestamp now)
date -u +%FT%TZ
qmrestore pbs01:backup/vm/300/<BTIME-from-A.3> 399 --storage local-lvm --unique 1 --start 0
#     --unique 1  → new random MAC, and the backup's guest uid is NOT adopted
#     --start 0   → the guest cannot come online by itself; this is what creates the safe window
#     never --live-restore: it boots the guest with the ORIGINAL net0 while the restore is still
#     running, which would put a duplicate identity on VLAN 40 mid-drill

# B.2 delete EVERY network interface before anything can start, then prove it
for n in $(qm config 399 | grep -oE '^net[0-9]+' ); do qm set 399 --delete "$n"; done
qm config 399 | grep -cE '^net'      # MUST be 0

# B.3 verify volumes really landed on local-lvm (not on the source's storage)
pvesh get /nodes/pve-prod-hv02/storage/local-lvm/content --output-format json \
  | python3 -c 'import json,sys; [print(x["volid"]) for x in json.load(sys.stdin) if "vm-399" in x["volid"]]'
lvs --noheadings -o lv_name,data_percent | grep 'vm-399'

# B.4 boot once, agent-free, and prove the boot from OUTSIDE the guest
qm start 399
sleep 150                      # cloud-init on a 2 vCPU scratch guest; no agent to ask, so a timed wait
qm status 399                  # running = the kernel came up on the restored image
qm shutdown 399                # ACPI power-off, so ext4 is cleanly unmounted before inspection
for i in $(seq 1 24); do [ "$(qm status 399 | awk '{print $2}')" = stop ] && break; sleep 5; done
qm stop 399 2>/dev/null        # only if ACPI did not land; this is a power-pull and the journal will
                               # be dirty — say so in the record rather than reporting a clean stop
qm config 399 | grep -cE '^net[0-9]+'    # MUST still be 0 — re-assert after the boot, not only before

# B.5 recover the known test file OFFLINE and compare the hash
pvesm path local-lvm:vm-399-disk-0            # resolve the volume to /dev/pve/vm-399-disk-0
losetup --find --show -r -P /dev/pve/vm-399-disk-0      # READ-ONLY attach; nothing is mounted
fdisk -l /dev/loopN                                     # partition layout for the record
debugfs -R "stat /var/lib/cloud/instance/boot-finished" /dev/loopNp1   # PRESENT → boot completed
debugfs -R "cat /root/step2b-testfile" /dev/loopNp1 | sha256sum
losetup -d /dev/loopN ; sleep 3 ; losetup -a | grep -c loopN   # MUST be 0 (detach is asynchronous)
# MUST equal the SHA256 recorded in A.1. Byte equality of the hash is the recovery proof;
# a booting guest by itself proves nothing about the data, and on this node nothing can be asked
# of the guest itself. `debugfs` reads the inode directly off the restored image — no mount, so the
# judgement never writes to the thing it is judging.

# B.6 elapsed recovery time
date -u +%FT%TZ      # T1 ; RTO_measured = T1 - T0 (B.1 start to B.5 hash match; B.0b is BEFORE T0 and
                     # is deliberately outside the measured window so the RTO stays honest)
```

**Two independent oracles for the same synthetic file.** B.0b recovers the file from the *backup
archive*; B.5 recovers it from the *restored image*. They must agree with the A.1 hash. If B.0b passes
and B.5 fails, the archive and the credentials are fine and the fault is in the restore/qemu path; if
B.0b fails and B.5 passes, the archive is readable only through the whole-disk path and the file-restore
capability is broken locally (helper-VM payload, key fd, or the `pbs` stanza) — a distinction that is
worth having before an incident rather than during one. Recording only one of the two would leave the
recovery claim one-sided, which is the same defect PROMPT 4 identifies in "a VM boot proves recovery".

Reference measurement from the same fleet: vm/101 restored 53.7 GiB in 10.3 s (4.97 GB/s) and vm/100
107 GiB in 137.8 s (`pbs01-admin-ssh-20261022.txt` §17). ⚠ **Corrected 2026-12-01T16:06Z**: those drills
also recorded "agent responsive after 80 s" — that number is **not transferable to this node**, because
hv01's guests run `qemu-guest-agent` and the ratified hv02 pilot image does not (§Interface facts, T3-6).
The hv02 equivalent of that wait is a host-side poll of `qm status` plus a boot-success judgement made
offline, so no 80 s figure may be quoted here as an expectation.
A 20 GiB pilot should therefore land inside a few minutes end-to-end — far inside the 4 h RTO. **This is
an inference from other hosts, not a measurement**: no vzdump or qmrestore has ever run on hv02 (task
history contains only `aptupdate`/`startall`/`stopall`/`vncshell`/`vzstart`, 16:06:10Z), so RTO for this
node is unmeasured until Phase A–B execute.

**Duplicate-identity honesty note.** `--unique` fixes the MAC and the guest-uid adoption, but a
restored clone still carries the source's `machine-id`, SSH host keys and any installed
certificates. The drill is safe because the guest never has an interface, not because the identity
was mutated. Consequently: never boot 399 with a NIC attached, and never let 399 reach a DHCP,
mDNS or GARP-speaking segment. If a future drill must attach one, regenerate identity first under
its own change record — that is not this procedure.

## Phase C — negative tests (a gate that cannot fail is not a gate)

```bash
# C.1 encryption is mandatory, not configured. Move the key aside and retry the same restore.
#     ⚠ Corrected 2026-12-01T16:06Z against hv01's own lesson (§11 defect 1 of
#     `hv01-backup-baseline-20261031.txt`): MOVE it, do not `cp -p` + `mv` — hv01's form left a
#     second plaintext key file at 600 on an unencrypted root disk, the same defect class as issue
#     #156. Exactly one copy exists at any instant here, and its content is never printed.
mv /etc/pve/priv/storage/pbs01.enc /root/pbs01.enc.aside.$(date +%s) && chmod 600 /root/pbs01.enc.aside.*
qmrestore pbs01:backup/vm/300/<BTIME> 398 --storage local-lvm --unique 1 --start 0   # MUST fail
#  MUST fail (hv01 measured rc=255, "no encryption key file found"). Put the key HOME FIRST,
#  before reading any output — the exposure window is the risk being managed:
mv /root/pbs01.enc.aside.* /etc/pve/priv/storage/pbs01.enc
stat -c '%a %U:%G %s' /etc/pve/priv/storage/pbs01.enc        # compare with the pre-test line
pvesm status | grep pbs01                                     # active again
qmrestore pbs01:backup/vm/300/<BTIME> 398 --storage local-lvm --unique 1 --start 0   # POSITIVE CONTROL
#  MUST now succeed (rc=0). Metadata equality is not proof that a moved secret survived; only a
#  decrypting restore is. Then clean up the scratch and check for orphans:
qm stop 398 2>/dev/null; qm destroy 398 --purge; lvs --noheadings -o lv_name | grep -cE 'vm-398-'  # 0

# C.2 the drill must not be able to overwrite the source
qm status 300 && qmrestore pbs01:backup/vm/300/<BTIME> 300 --storage local-lvm 2>&1 | head -2
#  MUST refuse without --force. Record the refusal text; do NOT pass --force to make it pass.

# C.3 NIC isolation is asserted host-side only. There is no guest-side confirmation available:
#     with no agent, `qm config 399 | grep -cE '^net[0-9]+' == 0` (B.2 and re-checked at B.4) is the
#     whole control. A leftover `net*` therefore aborts the drill before any boot — that check is
#     load-bearing now, not a courtesy.
```

## Phase D — agreed schedule, retention, RPO/RTO and owner

Agreed with the operator 2026-12-01 (targets adopt the **hv01 fleet baseline**, not
`docs/runbooks/disaster-recovery.md`, which describes an EKS/RDS multi-AZ platform this fleet does
not run — see §Corrections). To be registered only after Phases A–C pass; `pvesh get /cluster/backup`
is `[]` today.

| Item | Agreed value | Notes / basis |
|------|--------------|---------------|
| Backup schedule | nightly vzdump `schedule 04:00` (node-local Europe/Vilnius; = 03:00Z in summer, 02:00Z in winter), `vmid 300,…` as guests are accepted, `--mode snapshot --compress zstd` | avoids hv01's 02:00-local window and precedes nothing critical; PBS `status` ignores namespace, so datastore stats stay comparable |
| Retention | `keep-daily=7, keep-weekly=4, keep-monthly=6` — enforced by **exactly one** pruner that is provably scoped to `ns/jol-hv02` | 24/7 + 28/30-day coverage, matches hv01's envelope. **⚠ Corrected 13:47Z: "enforced by the pbs01 datastore prune job" was wrong as written — see the two rows below and correction 5.** A root-scoped datastore prune job does **not** recurse into named namespaces (proved on pbs01: groups under `jol-hv01`/`jol-llm` kept 9–11 snapshots for weeks despite an active keep policy), so the earlier rule would have left `ns/jol-hv02` pruned by nobody |
| Pruner placement | **Option A (recommended, matches hv01's actually-working config):** carry `--prune-backups …` on the hv02 vzdump job and confirm the pbs01 datastore prune job stays **root-scoped** (i.e. it does not name `jol-hv02`). PVE injects `--ns $scfg->{namespace}` into every `proxmox-backup-client` call **except `status`** (`PBSPlugin.pm:344`), so the vzdump-side prune is namespace-correct. **Option B:** create a prune job on pbs01 explicitly scoped to `ns/jol-hv02` **and then remove `prune-backups` from the vzdump job.** Pick one — never both | Two pruners over one group make effective retention the **intersection** of two policies (`pbs01-admin-ssh-20261022.txt` §18d/§19b); zero pruners make it unbounded. Both are silent |
| Retention proof | Count snapshots in `ns/jol-hv02/vm/300` after ≥ 8 consecutive nights — not a glance at a config field | Config says what it was told; only the group listing says what was kept. ⚠ UNVERIFIED until Phase A has run. ⚠ **Corrected 2026-12-01T15:06Z**: this row claimed `proxmox-backup-manager prune-job list` is not among the verbs proven on this PBS build — it **is** proven on pbs01 (`pbs01-admin-ssh-20261022.txt` :431 prints `pbs-store-prune store pbs-store schedule *-*-* 03:00:00`, and `hv01-backup-baseline-20261031.txt` :127 shows the call); the *command not found* in `hv01-storage-inspection-20261021.txt` :416 was run on a **PVE node**, where that binary does not exist |
| Verify job | monthly `*-*-01 04:00:00` on pbs01 for `ns/jol-hv02` | integrity of stored snapshots, distinct from a restore drill |
| Garbage collection | **must be scheduled** — currently unscheduled fleet-wide | orphan chunks are never reclaimed, so datastore growth is not bounded by retention (`pbs01-admin-ssh-20261022.txt` §20) |
| RPO | **24 h** | one nightly snapshot; a mid-day loss is unrecoverable by design and must be stated to any accepted workload |
| RTO | **4 h** | measured restore throughput on this hardware is minutes; the 4 h covers human detection + escalation, not the copy |
| Accountable owner | operator `@JourneyOfLife` (control owner), independent reviewer `@IterVitae` / `@journeyoflife-org/security` | four-eyes per `.github/CODEOWNERS` |
| Off-site | **NOT MET** — 2 copies, 1 site. Measured 2026-12-01: pbs01 `remote list` empty, `pbs-jol01` `10.90.90.10:8007` **FAIL**, and the port table lists that appliance **Site = On-site** | 3-2-1 unmet and **no second site exists even on paper's topology**; must be raised separately before data with Art. 9 exposure lands here (evidence §24 PA-8) |
| Workload acceptance | **no tenant workload may be placed on hv02 until Phases A–D pass** | this step's own instruction |

## Unblocking sequence — dependency graph, not a queue

My first cut at this was a single line (`#175 → STEP 3 → 2A Phases 2–5 → ratify 399 → Phases A–D`). That
ordering is wrong in four ways and is replaced here. It is **wrong shape** (two independent tracks, not a
chain), it **buries the critical path** (custody has the longest lead time and gates two of the four open
blockers), it **omits its own head** (2A Phases 2–3 are impossible before 2A Phase 0), and its retention
rule as written would have left the namespace **pruned by nobody** (correction 5).

| Track | Steps | Depends on | Why it sits here |
|-------|-------|-----------|------------------|
| **T0-a — custody** (start today) | Re-establish where the vault actually lives and name a second custodian, then escrow `pbs01.enc` (2A **Phase 5**) | nothing | **Critical path.** One gap gates two blockers: H-4 (no escrowed key = no first backup may be taken) and H-8 (no custodied CA recovery material). Both documented vault locations measured non-serving on 2026-11-19 **and re-probed still absent 2026-12-01T14:55Z** (no `jol-vaultwarden` container, nothing on `127.0.0.1:8090`/`:8443`, no `/home/jol/secrets`), so this needs a human at a keyboard, not a command |
| **T0-b — admin plane** (start today) | 2A **Phase 0** then **Phase 1** read-backs. ⚠ **Corrected 2026-12-01T15:06Z**: Phase 0 is no longer an unlock — PBS administration was proven reachable **today** through an existing approved path (hv02 loopback tunnel → pbs01 `:8007`, GUI `200`/API `401`, cert equals the pin, evidence §24 PA-2), with **zero** route/key/firewall change. The route shadow and the uninstalled pubkey remain open only for durable console-free **SSH** (`SHA256:Km0l…` is the current key while ADR-008 Condition 4 authorises the retired `SHA256:5wSs…`) | nothing | The true head of the queue stands: PBS 4.2 has **no namespace CLI verb**, so Phase 2 (namespace) and Phase 3 (principal + grants) can *only* be done over an admin path — but that path already exists (appliance shell via the tunnel GUI, or the physical console) |
| **T0-c — VMID census** (start today) | `qm list` from hv01 **and** prox01 once reachable; paste into **#174** as one amendment covering **9000, 300–313 and 399** | hv01 power-on | Fold 399 into the same ratification rather than asking the human twice. Note **#174's own wording**: the gate must close "before **301+** is ever used", with 300/9000 assessed as lower risk — so this does not block STEP 3, but it does block the *second* guest and the drill id. ⚠ "hv01 is down" is not "hv01 is empty" — a returning hv01 could own those ids |
| **T1 — subject** | **#175** (template 9000, human-executed) → **STEP 3** (clone pilot 300, tagged VLAN-40 round trip, write the synthetic test file) | T0-c for 301+, `/dev/kvm` ✅ cleared 12:17Z | Runs **in parallel** with T1′. Nothing about PBS is needed to build a template |
| **T1′ — destination** | 2A **Phase 2 → 3 → 4** (namespace `jol-hv02`, scoped token, `pvesm add pbs pbs01` with `--fingerprint` pinned) | T0-b, and **T0-a must land before the first vzdump** | Independent of T1. Sequencing it after STEP 3 only lengthens the window in which a pilot exists with no backup |
| **T2 — proof** | Phase A (backup + `encrypted` read-back) → Phase B (restore 399 NIC-less, SHA256 match, RTO) → Phase C (negative tests) → Phase D (arm the job) | **all of T1 and T1′**, and H-5 | Strictly serial; each phase consumes the artefact the previous one produced |

Two consequences worth stating plainly: the **pilot will exist and be unbacked-up for the whole T1 window**
— acceptable only because it holds synthetic data, and it is the reason "no workload until Phases A–D pass"
is a stop condition and not advice. And **2A Phase 6** ("write and restore proof") is not a separate step at
all — Phase A/B of this runbook *is* that proof, so closing STEP 2B closes 2A.

## Phase E — CA/PKI recovery proof, synthetic data

⚠ **Scope corrected 2026-12-01T16:15Z — and the correction re-opens a gate this phase previously
claimed to have answered.** An earlier version of this file asserted that "`ca-vault` = the internal CA",
that "HashiCorp Vault is **not** in the stack — ADR-003 rejects it", and that "the literal string
`ca-vault` appears nowhere in this repository or in any of the 44 sibling repos". All three assertions
are **false**:

| Claim in the old text | Measured / decided | Source |
|-----------------------|--------------------|--------|
| `ca-vault` denotes the internal CA | **Rejected by the owner.** `ca-vault` is **HashiCorp Vault (Community Edition, 3-node Raft HA when cluster size permits)** | `custos-arcae-control/docs/adr/0002-multi-project-architecture.md:116`, Status **Proposed**, dated 2026-11-25; operator decision recorded 2026-12-01T14:11Z in issue #176 |
| HashiCorp Vault is not in the stack | True **only for this repo's own stack**: `docs/adr/ADR-003-secrets-management.md:24` lists "HashiCorp Vault — rejected (operational complexity for current scale)" and selects Vaultwarden + ESO. That is a **live governance conflict between two ADRs in two orgs**, not a settled answer, and ADR-0002 governs the `ca-*` workload | ADR-003:12/:24 vs ADR-0002:116/:348 |
| `ca-vault` appears nowhere | Appears in this repo's own records — `docs/servers/pve-prod-hv02.md:455` and `docs/runbooks/hv02-vm-wave-deployment.md` (searched with a pattern that excluded `.staging/`, and only `journeyoflife-org` repos: the owning repo is in a **different workspace root**, `/opt/projects/custosarcae/repos/`) | grep of both roots 16:14:29Z; the ADR text itself read at 16:14:59Z |

Consequence: **everything below drills the internal CA only.** The CA drill does not cover `ca-vault`, and
it must not be reported as if it did. The application-level Vault recovery verdict is a separate section
below (§Three separate verdicts) and is **UNVERIFIED** — nothing in this phase touches it.

Object inventory for the CA leg (read-only): `/opt/jol/ca` **does not exist** on hv02 (13:20:15Z) or on the
workstation — the CA has never been created. The only CA actually present is the PVE cluster root
CA (`CN=Proxmox Virtual Environment, OU=987802c6-39bb-4083-9e58-7c7968bd6e79, O=PVE Cluster Manager
CA`, serial `01`, `notAfter=2036-04-09`, sha256 `4A:BD:A5:EB:…:DD:DB:FE:03`), whose key material
`/etc/pve/priv/pve-root-ca.key` (0600 root:www-data) + `.srl` hv01's HIGH fix deliberately **excludes
from every config backup**. Restoring a VM therefore can never restore a CA — the recovery path is
escrow, and escrow is unproven.

Three drills were run locally on synthetic data in `/tmp` (`.staging/hv02-step2b-ca-drill.sh`
13:26:53Z, `-drill2.sh` 13:27:55Z, `-drill3.sh` 13:28:35Z; `OpenSSL 3.5.5`; no network, no
production path touched).

| ID | Measured result | Severity |
|----|-----------------|----------|
| **CA-D1** | Leaves issued by the script's `--leaf`/`--client` path (`openssl x509 -req -CAcreateserial`) **never enter the CA database**: after issuing two leaves, `index.txt` = **0 lines** and `$dir/serial` still `1000`, while a *second* counter `certs/ca.srl` holds `3935D42F…E480` and the two certs carry `…E47F` / `…E480`. The README calls `index.txt` + `serial` the "CA bookkeeping for revocation" — they record nothing that the issuing path does. | HIGH |
| **CA-D2** | `openssl ca -gencrl` with the committed config **fails**: `cannot lookup how long until the next CRL is issued`, `rc=1`, and **no `ca.crl` file is produced**. `default_crl_days` appears nowhere in the repository. Because `--revoke` runs `-revoke` (rc=0, "Database updated") and *then* `-gencrl` under `set -Eeuo pipefail`, the run aborts **after** the certificate is marked revoked and **before** any CRL exists: revocation is real on disk and invisible to every relying party. Caddy's `client_auth … revocation_list` therefore keeps accepting a cert the operator believes is revoked. | **HIGH** |
| **CA-D3** | Even with `default_crl_days` added, the CRL that openssl emits is **X.509 v1** — no `authorityKeyIdentifier`, no `crlNumber` (measured `Version 1 (0x0)`, AKI present = 0) — because the config declares no `crl_extensions`. A v1 CRL cannot be bound to an issuer key and cannot be ordered, so a relying party cannot detect a stale CRL. | MEDIUM |
| **CA-D4** | **Restoring the documented recovery set mints duplicate certificate serial numbers.** Back up `ca.key`+`ca.crt`+`index.txt`+`serial` (exactly the README's list); keep the live CA running; it issues serial `1001`; now restore and issue: the restored CA also issues serial **`1001`** for a *different key pair* (`restored index.txt`: `V … 1001 … /CN=syn-C`, `live index.txt`: `V … 1001 … /CN=syn-B`). Two identities share one serial, `index.txt` is keyed by serial, so revoking one revokes both and a validator cannot tell which key a revocation covers. Reproduced under both issuing engines. | **HIGH** |
| **CA-D5** | Fixing CA-D3 introduces `crlnumber` as a third counter, and it is **not in the README's recovery list** (measured values 4096 → 4097 per issuance round). A restore that follows the documented list restarts it at `1000` and publishes a CRL with a **lower** number than the one already cached — RFC 5280 §6.3 requires strictly increasing, so the new CRL is ignored and the stale one keeps serving. | MEDIUM |
| **CA-D6** | `CA_DIR` is overridable (`generate-mtls-certs.sh:12`) but the generated `openssl.cnf` hard-codes `dir = /opt/jol/ca` (`:29`), so with any other `CA_DIR` the revoke/CRL path opens a *different* database from the one `--leaf` wrote. Fail-closed (openssl errors), but the override silently does nothing. | LOW |
| **CA-D7** | `audit()` writes to `/var/log/jol-audit/bridge.log` with `2>/dev/null \|\| true`; that path **does not exist on hv02** (13:20:15Z), so every generation event is silently discarded while the README asserts "All generation events are logged to the audit trail by the script". SOC 2 CC7.2 / CC8.1 evidence for issuance is therefore absent, and after a restore there is no ledger of what the CA signed. | MEDIUM |

**Verdict on this sub-gate: FAIL — and it fails exactly the way the task warned about.** The
simulated restore in CA-D4 *looks* successful: the CA key hashes identical to the live one, the
certificate parses and self-verifies (`rc=0`), and a VM hosting it would boot. The recovery is still
broken, because the restored CA cannot say what it has issued, cannot publish a usable CRL, and will
collide on serial numbers with its own live certificates. **A VM boot does not verify CA recovery.**

Independent custody (the second half of the requirement) — **UNVERIFIED**: `127.0.0.1:8090` closed on
the workstation, `admin01` (`10.10.10.50`) unreachable, `/opt/jol` absent, so there is currently no
custodied location that holds either CA recovery material or `pbs01.enc`. Both of Phase D's escrow
dependencies (H-4, H-8) sit on this single gap.

Remediation before any production secret or leaf is loaded (each item must be its own change record):

```bash
# E-fix-1  one engine, one ledger: issue with `openssl ca`, never `openssl x509 -req -CAcreateserial`
openssl ca -batch -config "$CA_DIR/openssl.cnf" -days 365 -notext -md sha256 \
         -in "$CA_DIR/certs/$NAME.csr" -out "$CA_DIR/certs/$NAME.crt"     # → index.txt +1, serial advances
# E-fix-2  make the CA section capable of producing a CRL at all
#   in [JOL_CA]:  default_crl_days = 30
#                 crl_extensions   = crl_ext
#                 crlnumber        = $dir/crlnumber
#   plus:         [crl_ext] authorityKeyIdentifier = keyid:always
#   (measured: v2 CRL, AKI present, crlNumber present)
# E-fix-3  resolve `dir` from CA_DIR instead of the hard-coded /opt/jol/ca, and stop swallowing audit
#          writes (`2>/dev/null || true` → fail the command if the audit dir is missing)
# E-fix-4  recovery material = ca.key + ca.crt + index.txt + serial + crlnumber + newcerts/
#          (and, for the x509 path, certs/ca.srl). Until the list matches the counters actually used,
#          a restore MUST be gated by "no serial may be ≤ max(serial already issued)":
openssl ca -config "$CA_DIR/openssl.cnf" -updatedb   # reconcile ledger against newcerts/ after any restore
# E-fix-5  custody first: put the set in a reachable escrow (Vaultwarden is not serving), then prove
#          retrieval by a second named custodian before loading a production secret.
```

## Alternate restore host — **NOT PROVEN**

Why this is a separate gate and not a footnote: the recovery case that matters is *the loss of hv02
itself*. If the only node able to read the backup is the node that burned down, the backup is a copy of
the data and not a recovery path. The prompt's "R640 alternate" is `prox01` (`docs/servers/prox01.md:28`,
Dell PowerEdge R640, `10.60.60.10`, node 1 of the planned prox01–prox03 cluster), which is *documented* as
PBS-backed (`docs/servers/prox01.md:16` "Backup Enabled: yes (PBS — pbs01, nightly encrypted)").

Measured from hv02, 16:06:13Z / 16:09:25Z / 16:10:31Z — **read-only, zero mutation**:

| Host | Role for DR | Measured | What that means |
|------|-------------|----------|-----------------|
| `pve-prod-hv02` | primary restore target | `corosync.conf` **ABSENT**, `nodes_in_cm=pve-prod-hv02` only (16:10:34Z) | **Standalone node.** There is no cluster over which a restore could be placed elsewhere; a cross-host restore cannot be *driven from here* |
| `pve-prod-hv01` (10.60.60.20) | first alternate, same site | `:22`/`:8006`/`:8007` closed and ICMP 0/2 from hv02 (15:53:31Z, 16:09:25Z); **`ip neigh 10.60.60.20 dev vmbr0 INCOMPLETE`** (16:10:31Z) | Not merely firewalled: on its own /24 it is not answering **ARP**, which a powered-on host behind pve-firewall would still do. Treat hv01 as **down/absent** — which also means hv01's own nightly backups cannot be running, a fleet-level finding for #178 |
| `prox01` (10.60.60.10) | the R640 alternate | from hv02: `:22` **OPEN**, `:8006` **OPEN**, ICMP 2/2 (16:09:25Z). From the workstation: SSH → **`Permission denied (publickey)`**; `https://…:8006/` → `200`, `/api2/json/nodes` → **`401`**, cert `CN=prox01.jol.lan` `notAfter=2028-08-05` | **Reachable but unauthenticated.** Nothing behind the 401 has been read: PVE version, cluster membership, whether a `pbs` stanza exists, whether `/etc/pve/priv/storage/pbs01.enc` exists, and its VMID census are all `⚠ UNVERIFIED` |
| `pbs-jol01` (10.90.90.10) | second *site* | ICMP 0/2, `:22`/`:8006`/`:8007` all closed (16:09:25Z) — second vantage after the 14:55Z workstation probe | Unreachable **and** listed `Site = On-site` in the port table ⇒ see §Same-site DR gap |

**The credential precondition people keep skipping.** hv02's `/etc/pve/priv/storage` is **ABSENT**
(15:53:31Z) — this node holds no PBS client key at all. A restore executed *on prox01* would use
**prox01's** storage stanza and **prox01's** `.enc`, not hv02's; PBS client-side encryption means the
archive is unreadable on any host that has not been given the key. So "restore onto the R640" is not a
button — it is a change record on that host, and it collides with the custody gap (T0-a): nobody has
proven where `pbs01.enc` is held, therefore nobody has proven a second host can decrypt anything.

Command set to close this gate (executor: human, **run on the candidate host**, never from hv02):

```bash
hostname -s                                  # identity gate — confirm which node you are on
pvecm status 2>&1 | head -5                   # cluster or standalone?
pvesh get /storage/pbs01 --output-format json 2>&1 | head   # does a pbs stanza exist HERE
ls -l /etc/pve/priv/storage/ 2>&1             # is a PBS encryption key file present (name/mode only)
pvesm list pbs01 --content backup 2>&1 | head  # can this host SEE the jol-hv02 namespace? (no secrets printed)
qm list | awk '$1>=300 && $1<=999'            # the VMID census #174 still owes
pvesh get /cluster/nextid                     # and what it thinks the next free id is
```

Rollback: none — every command above is read-only. Security impact: none, provided nobody pastes a token
or prints `.enc` contents (name/mode/size only). Compliance impact: SOC 2 CC9.1 / ISO 27001 A.8.14 —
"backups exist" is not "recovery is available at an alternate site". Cross-repo impact: a prox01 change is
`jol-infrastructure` + the `prox01` owner's allocation register, and must not silently claim VMIDs inside
300–313 or 399.

## Three separate verdicts — VM restore, CA/PKI, application Vault

These are three different objects with three different recovery mechanisms. Reporting them as one number
is how a green "backup verified" line ends up hiding an unrecoverable secret store.

| # | Verdict surface | What was actually drilled in this pass | Verdict | Blocking items | Exact next action |
|---|-----------------|----------------------------------------|---------|----------------|-------------------|
| V-1 | **VM backup + restore** (the pilot guest, its disks, a known file) | Nothing executed. The drill is **prepared**: `.staging/hv02-step2b-drill-v1.sh` (486 lines, sha256 `eb2b54bd…07954`), dry-run twice on-node with zero residue (16:05:31Z, 16:06:07–16:06:19Z) | **HELD** | H-1 (no source VM conf), H-2 (no `pbs` stanza), H-3 (namespace not created — PBS 4.2 has no namespace CLI), H-4 (no custodied `pbs01.enc`), H-5 (399 **candidate**, not ratified), H-8 | Operator: approve #174's 399 amendment, run 2A Phases 2–4, then execute Phase A→B→C under supervision |
| V-2 | **CA / PKI recovery** (issuance ledger, revocation, CRL) | Yes — three synthetic offline drills (`/tmp`, `OpenSSL 3.5.5`, 13:26:53Z / 13:27:55Z / 13:28:35Z) | **FAIL** | CA-D1…CA-D7 on #176; `/opt/jol/ca` **ABSENT** on hv02 (16:06:19Z) so there is no CA to back up; only `openssl` tooling exists | Owner of `llm/scripts/security/generate-mtls-certs.sh` lands E-fix-1…E-fix-5, each as its own change record |
| V-3 | **Application-level secret store** (`ca-vault` = **HashiCorp Vault CE**, per custos-arcae ADR-0002:116) | **Nothing.** The CA drills do not touch Vault; the earlier claim that they did is withdrawn (§Phase E correction) | **UNVERIFIED — never drilled anywhere in this fleet** | Vault is not installed on hv02 (binary/unit/`:8200`/`:8201`/`/etc/vault.d`/`/var/lib/vault` all ABSENT, 16:06:19Z); the ADR is `Status: Proposed`; **no unseal-share or `vault raft snapshot` custody is specified in any owning document** (grep of the ADRs returns exactly one line — `:226`, an *audit event class*, not a custody plan) | A Vault drill requires the **planned backend actually deployed** (or a faithful stand-in) plus independently recoverable material: unseal shares escrowed to a second custodian, `vault raft snapshot` restored on a clean node, secrets read back. Plus a design decision: "3-node Raft HA" is impossible on a single standalone node |

V-1 is the only one of the three that a `qmrestore` can answer. V-2 and V-3 stay FAIL / UNVERIFIED even if
V-1 passes tomorrow — the boot of a restored VM proves nothing about a CA ledger or a sealed Vault, which
is precisely the failure mode the task warned about.

## Same-site DR gap — status of the separate finding

Recorded so it is neither lost inside this drill nor double-counted as a STEP 2B blocker: **2 copies, 1
site — the 3-2-1 rule is unmet, and no second site exists even on paper** (pbs01 `remote list` empty,
`pbs-jol01` unreachable from two vantages, that appliance's port-table `Site = On-site`). This is tracked
on **#178**, not here; it does **not** gate Phases A–C, but it does gate accepting any workload with
GDPR Art. 9 exposure onto hv02. Impact if ignored: a single site-level event (power, fire, switch) destroys
both the data and every copy of it, and no RPO/RTO in Phase D has any meaning.

## Teardown

```bash
qm stop 399 2>/dev/null; qm destroy 399 --purge
lvs | grep -c 'vm-399'      # MUST be 0
pvesh get /cluster/resources --type vm --output-format json | python3 -c 'import json,sys; print([x["vmid"] for x in json.load(sys.stdin)])'
```

⚠ **Expanded 2026-12-01T16:06Z** — a dry run creates nothing, so this list was previously shorter than the
real drill's footprint. Every artefact the executed drill can leave behind, each verified by re-read and
not by intent:

| Residue | Clean-up | Verification |
|---------|----------|--------------|
| Scratch VMs 399 / 398 | `qm stop X; qm destroy X --purge` | `lvs --noheadings -o lv_name` then count `vm-X-` matches (`grep -cE`) → **0**; `qm status X` → error |
| Loop devices from the offline legs | `losetup -d <loop>` (the script's EXIT trap calls `detach_offline`) | `losetup -O NAME -n` → no new entries. **Re-read**: `losetup -d` is asynchronous — residue measured 1 at 15:56:49Z and 0 at 15:57:21Z on the same device |
| `.enc` moved aside by C.1 | `mv` it home **before reading output** | `stat -c '%a %U:%G %s'` equals the pre-test line, then the positive-control restore returns rc=0 |
| `/var/tmp/jol-hv02-step2b/` state dir + logs | remove only after the evidence section cites them | `ls` → absent |
| `/root/jol-step2b-synthetic.src` and the in-guest `/root/step2b-testfile` | synthetic, no secret material; delete the host copy after the hash is recorded | `sha256sum` recorded in evidence first |
| `pre-step2b*` snapshots on the source VM | `qm delsnapshot 300 pre-step2b…` once the drill passes | `qm listsnapshot 300` → no `pre-step2b` entries |

The `ns/jol-hv02/vm/300` snapshot group is **kept** — it is the drill evidence, and Phase D's
prune policy, not the drill, decides when it disappears.

## Stop conditions (hard)

- Source VM 300 overwritten, or `--force` used anywhere.
- Any restored guest observed with a configured interface, or any ARP/DHCP entry for a restored VMID.
- `encrypted` empty on the produced snapshot, or Phase C.1 not refusing the keyless restore.
- Test-file SHA256 mismatch, or the hash taken from a guest that was booted with a NIC.
- A backup job registered with `prune-backups` while the pbs01 datastore prune job **also** names `jol-hv02` (intersection).
- **The mirror case, which is the one that bites:** no pruner scoped to `ns/jol-hv02` at all — a root-scoped
  pbs01 job plus a vzdump job without `prune-backups` leaves retention silently unenforced and the datastore
  growing forever. Verify by snapshot count after ≥ 8 nights, never by config alone.
- Node identity not re-proven (`hostname -s`) after any reboot during the drill.

## Corrections applied in this pass

1. `docs/runbooks/jol-pilot-backup-plan.md`'s restore block is unusable as written: `proxmox-backup-client restore --target 299` is not how a PVE guest is restored (the verb is `qmrestore <volid> <vmid>`), `datastore info` and the `pilot-backup@pam` principal / `pilot-lt` datastore do not exist on this PBS, and VMID 299 collides with the prox01 allocation. Not corrected in place here — it is a different owner's file; superseded by this runbook for hv02.
2. `docs/runbooks/disaster-recovery.md` states Production RTO 1 h / RPO 15 min via "Multi-AZ + automated failover" with EKS/RDS PITR. Nothing in this fleet runs that; the agreed values are the hv01 baseline (RPO 24 h / RTO 4 h). The AWS-shaped text must be labelled aspirational.
3. `docs/servers/pve-prod-hv02.md` checklist rows "Backup volume" and "Mount gate proven" assert a `hdd-backup` volume in present tense. It does not exist (2B-B3). Rows annotated with the measured state.
4. My own earlier note in this session expected CA-D4 to be reachable only through the `openssl ca` path; measurement shows the duplicate serial arises on restore regardless of engine, while the *revocation-blindness* half (CA-D1) is specific to the `x509 -req` path. Stated as measured, and the "restore set" is the README's own list rather than one I invented.
5. **My own Phase D retention rule was wrong, and the operator's ordering question is what surfaced it.** I wrote "retention enforced **only** by the pbs01 datastore prune job; the hv02 vzdump job must carry NO `prune-backups`". The structural fact that kills it — verified on pbs01 and recorded in this fleet's own knowledge base — is that **a prune job with no `ns` field applies to the datastore root only and does not recurse into named namespaces**; the proof is that hv01's `jol-hv01` and `jol-llm` groups held 9–11 snapshots for weeks despite an active keep policy. So my rule, executed as written, would have armed **zero** pruners over `ns/jol-hv02`: unbounded growth presented to an auditor as "7/4/6 retention". Note the two runbooks contradicted each other and the *other* one was closer to correct — `hv02-offsite-pbs-onboarding.md` Phase 7 does pass `--prune-backups` (that is hv01's working configuration). Fixed to "exactly one pruner, scoped to the namespace, proven by snapshot count".
6. The unblocking order I gave the operator at the end of STEP 2B was a linear chain; it is replaced above by the dependency graph, with custody (T0-a) and the admin-plane repair (T0-b) moved to the front and run in parallel with the template work.
7. **STEP 2A PROMPT-2 pass (2026-12-01T15:06Z) falsified three statements in this file.** (a) *Off-site* was recorded as "no sync job / no remote exists, pending probe" — probed now: `remote list` is empty on pbs01 and `10.90.90.10:8007` (`pbs-jol01`) is **unreachable**, and the port table lists that appliance's **Site as On-site**, so the honest statement is not "sync pending" but "no second site has been built". (b) *PBS-side state is unverifiable because pbs01 is unreachable* — false as of today: administration is reachable through the hv02 loopback tunnel (evidence §24 PA-2), so the remaining gap is operator time at the appliance shell, not network access. (c) *`prune-job list` is not a proven verb on this build* — it is (see the Retention-proof row). None of these change this runbook's verdict: **HELD**.
8. **The guest-agent premise under this whole drill is false on this node, and it was load-bearing.** Both this file and the amendment I posted to **#174** (13:38:45Z) said verification "runs over the **virtio-serial** guest agent, not the network, so the guest is still provable with no NIC". The ratified `release-20261017` Ubuntu 24.04 cloud image contains **no `qemu-guest-agent`** (T3-6), so `qm guest exec` and `pvesh …/agent/file-read` return nothing at all — every gate that depended on them would have reported a silent non-observation, not a failure. Phases A/B/C are rewritten onto host-side primitives that were each proven on this node first: `losetup -r -P`, `debugfs`, `fdisk -l`, `qm shutdown`/`qm stop`, and task-log classification. `⚠ UNVERIFIED` is recorded where the agent was the only possible oracle.
9. **"HashiCorp Vault is not in the stack" was wrong as a statement about `ca-vault`, and it closed a gate that was never opened.** Corrected in §Phase E with the owning citation (custos-arcae ADR-0002:116, `Status: Proposed`) and the ADR-003:24 conflict; the application-Vault verdict now stands separately as **UNVERIFIED** (§Three separate verdicts V-3). My search that "proved" the string appeared nowhere excluded `.staging/` and looked only in `journeyoflife-org` repos — the owning repo lives under a **different workspace root** (`/opt/projects/custosarcae/repos/`), which is exactly how a false negative gets produced with confidence.
10. **A "correction" of mine about the volid was itself wrong — see correction 16, which supersedes this one.** What survived is the operational rule, which is the part that actually protects the restore: never reconstruct the archive path from a template, take it **verbatim from `pvesm list` JSON** (the executor does this; the earlier draft assembled it, defect (g) in correction 14). The hv01 harness I reuse for the offline leg does rebuild it (`scripts/maintenance/hv01-offline-fsck-drill.sh:279`) — harmless while hv01's groups resolve that way, and reported to its owner rather than edited here.
11. **My C.1 key-custody form was the wrong shape**, and hv01's own drill record already contains the lesson (§11 defect 1 of `hv01-backup-baseline-20261031.txt`): `cp -p` + `mv` leaves a **second plaintext key file at 600 on an unencrypted root disk** — the issue #156 defect class — and comparing a file you have already moved produces a false "content changed" alarm. Rewritten as a single `mv`, key home **before** reading output, metadata compare, and a **positive-control restore that must succeed**.
12. **"`--mode snapshot` = qemu guest-agent fsfreeze" was written as if it were a property of the flag.** It is a property of the *guest*. Read from the node's own `PVE/VZDump/QemuAgent.pm` at 15:58:04Z: `should_fs_freeze()` returns 0 when the agent is *not enabled* and its pod says it "does **not** check whether the agent is actually running" — so on an agentless pilot, snapshot mode is **crash-consistent, silently**. A.4 now classifies consistency from the task-log line and records it as a gate.
13. **Reference timing quoted hv01's "agent answering at 80 s" as an expectation for this node.** Removed; the figure belongs to guests that run an agent. hv02's RTO remains **unmeasured** — no vzdump or qmrestore has ever run here (task history has no such entries, 16:06:10Z).
14. **Defects in my own executor script, found by reading it before running it** (disclosed because a script that is merely *plausible* is the thing that damages a production node): (a) an edit of mine destroyed the `storage.cfg` md5 fingerprint gate and duplicated a `mkdir -p` — caught in the returned diff, repaired, and the `mkdir` made **EXECUTE-only** so a dry run cannot mutate the node (`new_files_created_by_this_change=0`, 16:06:19Z); (b) an error message referenced a `--seed-agentless` flag that **did not exist** — implemented as Phase A0; (c) an "H-5 … no LV" claim was asserted rather than measured — replaced with a real `lvs` check; (d) the boot volume was hardcoded as `vm-399-disk-0` — now derived from `qm config`; (e) loop attachment was read-write in a judgement path — now `--read-only`; (f) `${1:-} == '--execute'` was not valid shell — now an explicit `[ "$EXECUTE" != 1 ]`; (g) the script's own **line count** was carried into three records as "480" while `wc -l` reads **486** — the pinned sha256 and mtime prove the object never changed, so the error was purely mine (a reasoned number, not a read one), corrected at 16:21:33Z.
15. **One of my own probes over-claimed, so I narrowed it.** Probe 12 was designed as an ARP-layer test with `prox01` as the positive control, but `arping` is **not installed** on hv02 (`arping_replies=arping-absent` on all three rows) and its ICMP column is unusable (`rc=2` for hosts proven reachable 66 s earlier in probe 11). The hv01 conclusion therefore rests on exactly one surviving fact — `ip neigh 10.60.60.20 dev vmbr0 **INCOMPLETE**` — and is stated that way, not as "ARP silence was measured with a working control".
16. **I introduced a wrong volid into three records by reasoning about the grammar instead of reading the parser — including into the annotation I had just written into `docs/servers/pve-prod-hv02.md`.** Correction 10 asserted that a configured namespace *adds a segment* to the restore volid (`pbs01:backup/jol-hv02/vm/300/<ts>Z`). Two read-only probes at 16:29:17Z and 16:29:50Z falsify it on the installed build (`/usr/share/perl5/PVE/Storage/PBSPlugin.pm`, sha256 `3b7cd106ee625bb21b26bb73b57824e14cb3f234330b69f0f6d639ea67d9df1d`, 1034 lines): `print_volid` (`:244-248`) returns `"${storeid}:backup/${btype}/${bid}/${time_str}"` — no namespace term; `parse_volname` (`:625-629`) accepts **exactly three** segments, so a namespace-segmented string would be mis-parsed with `jol-hv02` in the *backup-type* slot; and the namespace always travels **out of band** — `--ns` to the client (`:344-345`), `?ns=` on the REST path (`:662-664`), an `ns` parameter (`:782`), a separate return value in `ns()` (`:253-256`). This repo's own executed history agrees: hv01's stanza carries `--namespace jol-hv01` (`docs/servers/pbs01.md:434`) while its PASSED restore used `pbs01:backup/vm/100/…` (`:605`, `volid` in JSON at `pbs01-admin-ssh-20261022.txt:421`) against an archive physically stored under `/backup-pool/pbs-store/ns/jol-hv01/vm/100/…`. The **commands in this runbook were never wrong** (Phases A–C all use `pbs01:backup/vm/300/<BTIME>`), so no operator would have hit this — the defect was in the prose, which is worse in a way, because prose is what the next reader copies. Also measured in the same probe: `pvesm list` **rejects** `--namespace` (`Unknown option: namespace`), so the listing is namespace-scoped by the storage stanza alone.
17. **Two facts that bound every "is there another host to restore onto" answer.** (a) `pvecm status` on hv02 → `Corosync config '/etc/pve/corosync.conf' does not exist - is this node part of a cluster?`, and the cluster-status API lists exactly one node (`online:1`, `local:1`) — measured at **15:53:31Z** (probe 1, §26 P4-8), so the standalone reading in §Alternate restore host is a command output, not an inference from a missing file. (b) `pvesm status` on hv02 lists **only `local` and `local-lvm`** (`local` 98 497 780 KiB at 6.36 %, `local-lvm` 855 855 104 KiB at 0.00 %, measured **16:31:54Z**, probe 15, §26 P4-14): `pbs01` is *not registered on this node at all*, so every oracle written as `pvesm status | grep pbs01` prints nothing on hv02 today and must not be read as "PBS is down" — it means STEP 2A Phases 2–4 have not run here. (c) **No `.jol.lan` name resolves from hv02** (16:09:25Z), which is why PBS must be registered by IP `10.10.10.30` with the pinned fingerprint (`docs/servers/pbs01.md:433`) and why any runbook line that writes `pbs01.jol.lan` into a `pvesm add` will fail at the moment it matters.
18. **A wrong API sub-resource in the sibling runbook, found by listing the resource instead of guessing it.** `docs/runbooks/hv02-offsite-pbs-onboarding.md:270` used `pvesh get /nodes/pve-prod-hv02/storage/pbs01/contents` — the sub-resource is **`content`** (singular): `pvesh usage …/storage/local/contents` → `no such resource`, while `…/storage/local/content` resolves, and `pvesh get …/storage/local` enumerates its own children (`content, download-url, file-restore, identity, import-metadata, …`). An operator following that line would conclude "PBS is reachable but has no backups" when the request never reached a handler.
19. **This build has an agent-free file-level recovery path that the drill was not using, and it changes the verification story.** The same `pvesh get …/storage/local` enumeration showed a `file-restore` sub-resource, and probes 16–18 (16:32:12Z–16:32:55Z) confirmed it is real on PVE 9.3.1: `/usr/bin/proxmox-file-restore` **present**, `PVE::API2::Storage::FileRestore` registered (`Storage/Status.pm:44`, `:312`) with `list` (`:36-39`) and `download` (`:149-152`) GET methods, parameters `node`/`storage`/`volume`/`filepath` where `volume` is documented "Currently only **PBS snapshots** are supported" and `filepath` is a **base64** path, gated by `:120`/`:208` "Only PBS storages supported for file-restore". Because it reads files straight out of the snapshot server-side, it needs **neither the guest agent (falsified in correction 8) nor a booted restored VM** — so it becomes gate **B.6**, sequenced before the whole-disk `qmrestore` to localise faults to the storage path. ⚠ It has **never been called on this node** (no `pbs01` stanza, no archive), the `usage`-vs-`get` responses disagree about the exact verb shape, how to land `download` in a file without putting a token in argv is unproven, and whether the guest needs the `proxmox-file-restore` package for a non-empty listing is a PBS-side unknown — all five are listed under UNVERIFIED. And it does **not** substitute for the VM gate: a file pull proves the archive is readable, not that the guest boots, which is the same one-sided-proof trap PROMPT 4 raises about a boot.
20. **Correction 19 was itself half wrong, in the direction that made the capability look cheaper than it is.** Its sentence "it reads files straight out of the snapshot **server-side**, [so] it needs **neither the guest agent nor a booted restored VM**" is falsified by probes 21–24: the listing is produced by the **node** spawning `/usr/bin/proxmox-file-restore` (`PBSClient.pm:470`, binary registered `:188`), and for a VM (block-mode) archive the only value of `--driver` is `Qemu`, whose own help says it "uses a small QEMU/KVM virtual machine to map images securely. Requires PVE-patched QEMU". So **no restored guest and no agent are needed, but a hidden helper VM is booted** — and the claim "server-side" was an inference from seeing `PVE::PBSClient->file_restore_list` without reading which binary it invokes. Reading the *calling* code and stopping there is the same error class as correction 16 (reading a regex and not the constructor). The preconditions do hold on hv02 (`pve-qemu-kvm 11.1.3-4`, `/usr/bin/kvm`, `/dev/kvm` `660 root:kvm`, `svm` = 1, 16:38:01Z), so the gate is placed as **B.0b** — before the timed restore, outside the RTO window — not as a step between B.5 and B.6 as correction 19 said.
21. **Two security-shaped facts about this path that belong in the record, not in a footnote.** (a) When no `.enc` exists the client does **not** refuse: the same code pushes `--crypt-mode=none` instead of `--crypt-mode=encrypt --keyfd=…`. On a whole-disk restore that path ends in hv01's measured `rc=255 no encryption key file found`, but the file-restore branch can therefore fail with a *different* message, and an operator who expects only the refusal may mis-triage a missing key as a broken datastore. (b) `file_restore_extract_prepare` creates the download FIFO `0600` and then **chowns the directory and the FIFO to `www-data`** so pveproxy can stream it — for the duration of a download, recovered plaintext guest data is readable by the web-server user in a `/tmp` path. Mode/owner measured from source, not from a live run (`/run/proxmox-backup` does not exist yet, 16:38:01Z). Neither is a local misconfiguration; both are upstream behaviour that this fleet must accept knowingly, and the drill deletes its output immediately because of (b).
22. **The prepared executor does not implement B.0b, so the runbook and the script now diverge — stated here rather than left for someone to discover.** `.staging/hv02-step2b-drill-v1.sh` (486 lines, sha256 `eb2b54bd…`, dry-run rc=0) contains no `file-restore` call; it was written before probes 15–18 found the route. A **v2** must add B.0b with the measured argument shapes above, plus the residue checks (`ss -tlnp | grep ':82'`, `pgrep -f proxmox-restore-daemon`, `find /tmp -maxdepth 1 -name 'File*'`), and be dry-run again before any execution. Until then B.0b is a **manual, operator-supervised step only** — running the script does not exercise it, and reporting "Phase B complete" from the script alone would silently omit the archive-side oracle.

## ⚠ UNVERIFIED — manual check required

- **Fleet-wide uniqueness of VMID 399 — still UNVERIFIED, so 399 is a CANDIDATE, not an allocation.** hv02 is
  standalone, so its allocator proves freeness only on itself (`qm status 399` rc=2, 0 LVs, 16:06:10Z). hv01
  is silent at **Layer 2** (`ip neigh 10.60.60.20 dev vmbr0 INCOMPLETE`, 16:10:31Z) — a host that is powered
  on would still answer ARP, so "hv01 is down" is now better supported than "hv01 is empty", and neither
  proves its VMIDs are unused. prox01 answers `:22`/`:8006` from hv02 but rejects this workstation's key
  (`Permission denied (publickey)`) and returns `401` on the API: **its `qm list` is unread**. Closes when
  the `qm list` lines from hv01 and prox01 are pasted into **#174** and the amendment approved.
- **PBS-side state: not read.** The namespace (`jol-hv02`), datastore usage, prune-job `next-run`, GC history
  and whether the datastore prune job names `jol-hv02`. The appliance **is** admin-reachable through the hv02
  loopback tunnel (evidence §24 PA-2); what is missing is an operator session, not a route. **H-3 has no CLI
  path at all** — PBS 4.2 ships no namespace verb — so this cannot be closed by any command in this runbook.
- **Whether `pbs01.enc` exists in any custody** (Vaultwarden re-probed absent 14:55Z; `sops-age-key-custody-plan.md`
  §2 still records all three custodian roles as one person). Until this is answered, no first backup may be taken.
- **Alternate restore host: NOT PROVEN.** prox01's PVE version, cluster membership, `pbs` stanza, `.enc` presence
  and VMID census are all unread (see §Alternate restore host for the command set and who must run it).
- **Application-Vault recovery: never drilled anywhere.** Backend = HashiCorp Vault CE (custos-arcae
  ADR-0002:116, `Status: Proposed`); no unseal-share escrow and no `vault raft snapshot` restore is specified in
  the owning documents; Vault is not installed on hv02 (16:06:19Z, five independent absences).
- **Restore timing / RTO for this node: no numbers may be recorded.** No vzdump or qmrestore has ever run here
  (task history 16:06:10Z). The hv01 figures in Phase B are throughput context from different guests.
- **Whether an agentless pilot is acceptable for any real workload.** The crash-consistency consequence is
  measured from code, not from a run; the decision to install `qemu-guest-agent` (or accept crash-consistent
  backups) belongs to the workload owner and is a separate change record.
- **hv01's own backup health.** hv01 being offline (16:09:25Z / 16:10:31Z) means the nightly job that covers
  VMIDs 100/101/102 cannot have run — that fleet gate is re-opened on **#178**, not resolved here.
- **File-level recovery (gate B.0b) has never been executed anywhere in this fleet.** Probes 19–24 pinned the
  route, the required parameters, the key handover and the driver, but **no `list` or `download` call has ever
  returned real entries on any node** — hv02 has no `pbs` stanza and no archive, and no sibling runbook in the
  repository contains a `file-restore` invocation. Five specific unknowns: (1) whether `pvesh get …/download`
  streams bytes to stdout or only reports the FIFO path (the handler returns `{download => {path, stream => 1}}`,
  which is a *worker* response, so the CLI shape is unproven and the helper binary may be the only workable
  form); (2) where the mapping VM's kernel/initramfs payload comes from — it is in **neither** the package file
  list nor any path globbed on hv02 (`/usr/share/proxmox-file-restore`, `/var/lib/proxmox-file-restore` absent),
  and no embedded-kernel marker appears in the daemon's strings; (3) whether that hidden VM has any NIC —
  no network-backend strings were found and the control channel is vsock, but this is unproven and must be
  observed during the run (`ss -tlnp | grep ':82'`, `tr '\0' ' ' < /proc/<kvm-pid>/cmdline`); (4) whether the
  bundled filesystem reader understands this image's ext4 feature set; (5) whether the `tempdir()` FIFO
  directory is cleaned up afterwards (`File::Temp` defaults, not verified by a run).

## Change History

| UTC | Action | Evidence |
|-----|--------|----------|
| 2026-12-01T13:33Z | Runbook created; STEP 2B recorded **HELD** on 2B-B1/B2/B3; interface facts pinned on-node; CA recovery drilled with synthetic data — CA-D1…D7 measured, verdict FAIL on "a VM boot does not verify recovery" | probes `.staging/hv02-step2b-probe{4,5,6,7}.sh`, drills `.staging/hv02-step2b-ca-drill{,2,3}.sh`; `docs/compliance/evidence/hv02-storage-baseline-20261201.txt` §17 |
| 2026-12-01T13:40Z | Close-out of this pass: host doc `docs/servers/pve-prod-hv02.md` checklist corrected (the `hdd-backup` present-tense assertions replaced by the measured FAIL state, plus restore-verb / `qm fileget` / single-pruner / CA rows) and a Change History row added; `CHANGELOG.md` row added and `check-changelog-table.py` → **PASS, 0 new violations**; the seven CA findings raised as **issue #176**; the VMID **399** amendment posted to **issue #174**. No host write in this pass | issue #176; issue #174 comment 13:40Z; `python3 scripts/maintenance/check-changelog-table.py CHANGELOG.md` rc=0 |
| 2026-12-01T13:47Z | **Ordering review requested by the operator surfaced a control defect of my own.** The linear unblocking list is replaced by the dependency graph above (custody and the PBS admin-plane repair moved to the front, template/PBS tracks parallel). Phase D's retention rule was **wrong** — "enforced only by the pbs01 datastore prune job" combined with "no `prune-backups` on the vzdump job" would have armed **zero** pruners for `ns/jol-hv02`, because a root-scoped PBS prune job does not recurse into namespaces. Rewritten as Option A/B with a snapshot-count proof, and a matching stop condition added. `docs/runbooks/hv02-offsite-pbs-onboarding.md` reconciled in the same pass (its Phase 7 was the correct half of the contradiction) | this file §Corrections 5–6; `docs/runbooks/hv02-offsite-pbs-onboarding.md` Phase 7; evidence §19/§20 of `docs/compliance/evidence/hv02-storage-baseline-20261201.txt` |
| 2026-12-01T15:06:21Z | **STEP 2A PROMPT-2 pass reconciled into this file; verdict unchanged (HELD).** T0-b is **re-scoped**: the PBS admin plane is not blocked — administration was proven reachable today through the hv02 loopback tunnel (GUI `200`, API `401`, cert equals the pin), so Phase 2/3 no longer wait on a route or key repair; the route/key work survives only as the *durable console-free SSH* item, and the identity gap moved to ADR-008 (current key `SHA256:Km0l…` vs the authorised-but-retired `SHA256:5wSs…`). T0-a custody stays the critical path, now re-probed **absent** rather than "measured in November". Three of this file's own statements corrected (§Corrections 7): the off-site basis is measured (`remote list` empty, `pbs-jol01` `:8007` FAIL, and that appliance is listed **Site = On-site** — so there is no second site even on paper), the "pbs01 unreachable ⇒ PBS state unverifiable" reasoning, and `prune-job list` **is** a proven verb. The vzdump-defaults row now points at the prepared root-FS control (2A Phase 4b, `pvesm set local --content iso,vztmpl,import`). No host write, no gate flipped: H-1/H-2/H-3/H-4/H-8 still FAIL, H-5 PENDING, H-6/H-7 PASS | evidence §24 of `docs/compliance/evidence/hv02-storage-baseline-20261201.txt`; https://github.com/journeyoflife-org/jol-infrastructure/issues/178; probes 14:50:12Z / 14:53:30Z / 14:55Z / 14:58:29Z |
| 2026-12-01T16:23:43Z | **PROMPT 4 (STEP 2B) pass; verdict still HELD, but now recorded as three separate verdicts (V-1 VM HELD / V-2 CA-PKI FAIL / V-3 Vault UNVERIFIED).** Six further probes (15:53:31Z → 16:10:34Z) plus two on-node dry runs of the prepared executor. What changed in this file: (i) the **guest-agent premise is falsified for this node** — the ratified image ships no `qemu-guest-agent`, so `qm guest exec` and `agent/file-read` are unusable and Phases A/B/C were rewritten onto `losetup -r -P` + `debugfs` + `qm shutdown`, each primitive proven here first (corrections 8, 12; the `--mode snapshot` = fsfreeze claim replaced by a task-log consistency **gate** at A.4, because an agentless snapshot is silently crash-consistent); (ii) the volid-grammar note corrected against the installed parser — a PBS namespace never appears in a volid (corrections 10, 16); (iii) C.1 custody form corrected to move-not-copy with a positive-control restore (correction 11); (iv) the "agent answering at 80 s" reference timing withdrawn as non-transferable (correction 13); (v) §Phase E's `ca-vault` scope **corrected** — it is HashiCorp Vault CE per custos-arcae ADR-0002:116, not the internal CA, so the application-Vault gate re-opens UNVERIFIED; (vi) two new sections, §Alternate restore host (**NOT PROVEN** — hv02 standalone, hv01 ARP-silent, prox01 reachable but unauthenticated) and §Same-site DR gap. Executor `.staging/hv02-step2b-drill-v1.sh`, 486 lines, sha256 `eb2b54bdc0f51ab46c3ccee1e59e26285ff415b39d85f70d9b921ab7baf07954` hashed before and after the dry run, rc=0, `confs_now=0`, zero files created. **No host write of any kind in this pass**; no gate flipped | evidence §26 of `docs/compliance/evidence/hv02-storage-baseline-20261201.txt`; issue **#180**; comments #174 16:23:17Z, #179 16:23:19Z, #178 16:23:20Z; `check-changelog-table.py` rc=0, `check-record-stamps.py` rc=0 |
| 2026-12-01T16:31Z | **Self-correction pass triggered by writing the host-doc annotation: my own volid claim was wrong, and two read-only probes settled it from the installed source instead of from reasoning.** Correction 10 had told three records that a configured namespace *adds a segment* to the restore volid. `print_volid` (`PBSPlugin.pm:244-248`, sha256 `3b7cd106…`) builds `backup/<btype>/<bid>/<time>` with **no** namespace term, `parse_volname` (`:625-629`) accepts exactly three segments, and the namespace moves out of band (`--ns` `:344-345`, `?ns=` `:662-664`, `ns` param `:782`) — hv01's PASSED restore (`pbs01:backup/vm/100/…` against a datastore path of `ns/jol-hv01/vm/100/…`) confirms it empirically. The runbook's **commands were already correct**, so nothing an operator would have run changes; the prose, the host-doc row and evidence §26 P4-6 are corrected (new corrections 16 and 17). Also pinned from the same probes: `pvecm status` answers `Corosync config … does not exist`, `pvesm status` on hv02 lists **only** `local` + `local-lvm` (so a `grep pbs01` oracle prints nothing here until 2A Phases 2–4 run), and `pvesm list` **rejects** `--namespace`. Zero mutation, both probes identity-gated, `confs_now=0`, `storage.cfg` md5 unchanged | `.staging/hv02-p4-probe{13,14}.sh` (16:29:17Z / 16:29:50Z, retired after citation); evidence §26 P4-13 of `docs/compliance/evidence/hv02-storage-baseline-20261201.txt`; `docs/servers/pbs01.md`:434,605; `docs/compliance/evidence/pbs01-admin-ssh-20261022.txt`:383,421 |
| 2026-12-01T16:39Z | **Fourth probe round (19–24, 16:35:38Z–16:38:37Z) turned the newly found file-restore route into an executable gate, and falsified half of my own correction 19 while doing it.** Added **B.0b** (archive-side file-level recovery, pre-flight, outside the RTO window) with a measured contract table: both `volume` and `filepath` are required (`400 Parameter verification failed`, probe 19); the root must be the literal `/` because the code sets `$base64 = $path ne "/"`; the volid is parsed **before** the PBS-only guard; the key reaches the helper as `--crypt-mode=encrypt --keyfd=<fd>` from `/etc/pve/priv/storage` (no secret in argv, §0.1 satisfied) and **falls back to `--crypt-mode=none` when the `.enc` is absent** rather than refusing; `--driver` accepts only `Qemu`, i.e. block-mode file restore **boots a hidden mapping VM** and needs PVE-patched qemu (`pve-qemu-kvm 11.1.3-4`, `/dev/kvm` `660 root:kvm`, `svm`=1 — preconditions met); the download FIFO is `0600` but **chowned to `www-data`**; `--ignore-missing-signature` exists and must never be used. Correction 19 annotated as partly wrong (new corrections 20–22: the "server-side, no VM boot" claim, the two security facts, and the disclosure that **the prepared executor implements no B.0b** — script v2 required, so this gate is manual-only until then). B.5/B.6 now state the two-oracle rule (archive-side vs image-side hash) and that B.0b sits before T0. Five new UNVERIFIED items recorded. **Zero production mutation**: six read-only, identity-gated probes, `confs_now=0` and `storage.cfg` md5 `dffbb6c9…` unchanged in every one, `loops_used=0`, no helper VM started | `.staging/hv02-p4-probe{19,20,21,22,23,24}.sh` (retired after citation); evidence §26 P4-17–P4-19 of `docs/compliance/evidence/hv02-storage-baseline-20261201.txt`; this file §Corrections 20–22 |
| 2026-12-01T16:48:34Z | **Record-landing and citation-hygiene pass for the fourth probe round — plus a correction to my own citation of this round's artifacts.** Landed: the `docs/servers/pve-prod-hv02.md` Change History row and `□ File-level recovery:` checklist row, the `docs/runbooks/hv02-offsite-pbs-onboarding.md` `contents` → `content` fix and the 80 s / RTO-basis annotations, evidence **§26 P4-13…P4-20**, the **CHANGELOG.md** row (16:45:02Z, `#180`), and the correction comment on issue **#180** (`7318183314`, 16:45:53Z). Both repo gates re-run against the exact bytes: `check-changelog-table.py` → **PASS**, 6 delimiters per data row, 0 NEW ticket violations; `check-record-stamps.py` → **PASS** over six files. **Two defects found while closing out:** (a) my own host-doc citation said `.staging/hv02-p4-probe{13..24}.sh`, but probes **15–18 were never written into `.staging`** — they were authored and streamed from workstation `/tmp`, so the cited range was false and is corrected to `{13,14,19..24}` (evidence §26 P4-20); all twenty `.staging` probe scripts are now deleted, which makes every remaining `.staging/hv02-p4-probeNN.sh` path a **historical reference to a deleted, gitignored artifact** — acceptable only because each §26 section reproduces its command and its returned value, so re-verification means re-running the command on the node, not opening a file. (b) `docs/runbooks/hv02-pilot-vm-and-template.md:49` (gate **G-2**, another step's record) held two **unescaped pipes inside a table cell**, splitting the row to 7 columns against a 5-column header; escaped in place with no content change, and a column-count sweep across the drill runbook (571 lines), onboarding runbook (398), host doc (516), CHANGELOG (135), wave runbook (266) and pilot runbook (371) now reports **mismatches=0**. Retained deliberately: `.staging/hv02-step2b-drill-v1.sh` (the object a human must dry-run and execute) and the CA-drill scripts. **Nothing on any host changed in this pass — no probe was run against a node at all.** The drill itself is still HELD, and **B.0b remains a manual, operator-supervised step until executor v2 exists** | evidence §26 P4-20 of `docs/compliance/evidence/hv02-storage-baseline-20261201.txt`; `CHANGELOG.md` row 2026-12-01T16:45:02Z; issue **#180** comment 7318183314 |
| 2026-12-01T16:54:10Z | **Record-integrity pass; no host contact, no production change.** Repaired a defect in my own row above: the 16:48:34Z row had been appended with a PREFIX anchor taken from the 16:39Z row, which merged the two into one malformed line; the repair restored both rows but left them DESCENDING inside this ascending table. Order is content - an auditor reconstructs the sequence of production changes from these stamps - so they were swapped at 16:50:30Z by a script that asserted both row prefixes first. Verified ascending: 8 rows, 13:33Z / 13:40Z / 13:47Z / 15:06:21Z / 16:23:43Z / 16:31Z / 16:39Z / 16:48:34Z. Corrected citations that a re-run could not reproduce (probe range `{13,14,19..24}` - probes 15-18 never lived in `.staging`; `wc -l` values in place of tool-total line counts) and retired all 20 probe scripts after their output was transcribed, so every `.staging/hv02-p4-probeNN.sh` path in the records is HISTORICAL. The column sweep was fixed to ignore pipes inside fenced code blocks (`:110` was a false positive). Repo-wide sweep over 137 tracked markdown files: the repository's own GFM census (`scripts/audit/doc-table-census-20261112.py`, run 16:56:38Z) reports DEFECT rows = 0 with 3 LEGAL short rows in one closed September record, so nothing there was edited; my scratch checker counted both directions and over-reported - correction carried in evidence P4-21(3). Verdicts unchanged - V-1 VM restore HELD, V-2 CA/PKI FAIL, V-3 application Vault UNVERIFIED; **still no elapsed time and no backup or evidence IDs**, because no `vzdump` and no `qmrestore` has run. | evidence §26 P4-20-P4-21 of `docs/compliance/evidence/hv02-storage-baseline-20261201.txt`; `CHANGELOG.md` row 2026-12-01T16:54:10Z; this file §Corrections 16-22 and gate B.0b |
