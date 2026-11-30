# Change record — workstation directory scaffold, retention and `.staging` split (CR-20261119-01)

**Date:** 2026-11-19 (executed 15:18–15:48Z)
**Scope:** WORKSTATION ONLY — `/opt/projects/{journeyoflife,viavitae}` tenant trees on the custodian
workstation (`admin01`). **No production host, VM, credential, schedule-on-host or `/opt/jol` /
`/opt/jolarca` tree was touched.** No Proxmox snapshot required (§0.3 applies to production changes).
**Approval:** operator approved all four follow-ups in-session (viavitae parity, `.staging` migration,
retention automation, change recording).
**Status:** EXECUTED, verified below. This file is UNTRACKED at signing — the repo index holds a
concurrent session's staged content (`MM` entries), so nothing was staged or committed here; **the
landing commit must `git add` this record** (the F-15 / cited-evidence-untracked class, see
`docs/servers/pbs01.md` 2026-11-12 row item 10).

## 1. What changed

### 1a. Directory scaffold (journeyoflife executed earlier this session; viavitae parity now)

Added to BOTH `/opt/projects/journeyoflife` and `/opt/projects/viavitae`, mirroring the existing
`/opt/projects/jolarca` convention:

| Path | Mode | Purpose |
|---|---|---|
| `logs/` | `0700 jol:projects` | workstation operational logs (cron, retention, migration runs) |
| `backups/` + `daily/ weekly/ monthly/ migrate/ terraform/` | `0700` | local pre-change backups (§0.3 `.bak` policy), GFS rotation slots |
| `evidence/` | `0700 jol:projects` | landing zone for raw audit/gate pulls before curation into `jol-compliance-evidence` |
| `scratch/` | `0700 jol:projects` | ephemeral session workspace (replaces repo-internal scratch dumping) |
| `cache/` | `2770 jol:projects` | offline wheels / package caches, non-sensitive, rebuildable |
| `data/redis/` | `2770 jol:projects` | **defect fix** — both trees' `infrastructure/docker-compose.dev.yml` bind-mount this path but it did not exist; Docker would auto-create it `root:root` on first `up` |

Setgid was explicitly cleared on the `0700` dirs (`chgrp` re-sets it on directories — measured).
Tenant segregation preserved (§0.2): per-tenant dirs only; nothing shared under `/opt/projects/shared`.

### 1b. `.staging` split migration (NOT a wholesale move — reference audit changed the plan)

Pre-move audit: `git grep` found **26 tracked files** citing `.staging/<artifact>` repo-relatively
(`docs/audit/*`, `docs/servers/{pbs01,pve-prod-hv01}.md`, evidence `.txt` files, F-15 records). All
cited artifacts were PRESENT in this workstation's `.staging/`. Zero refs point at the absolute
workstation path; the audit scripts' `/opt/jol/repos/.../.staging` outputs target the production-host
tree and are unaffected. A wholesale move would have dangled every citation.

Executed split instead:
- **Kept in `.staging/` (735 files, 12 MB):** every cited artifact — `aud-*.txt`, `phase2-inspection.json`,
  `phase3-*`, `phase4-dirty-trees/`, `phase5-architecture/`, `phase6-security*`, `phase7-compliance/`,
  `g10-test.sh`, `drill-vm101-negtest.sh`, `fstab.expected-cutover`, `step6-*`, `gate3-*`, `r210–r233`
  probes, `test-cfgbk-f3.sh`, `verify-doc-baseline-20261031.py`, `migration-20261111/` (cited by
  `change-record-retire-snapshot-roots-20261112.md`), `wt-diskid/` (runbook `install-d3c98ea.sh`
  delivery dir), `wt-enc/` (kept conservatively, sibling of wt-diskid).
- **Moved (2,607 entries = 2,606 files + `__pycache__/`, 49 MB)** to
  `/opt/projects/journeyoflife/scratch/jol-infrastructure-staging-20261119/` — uncited session drafts,
  probes, commit-message scratch, `__pycache__`. Full per-file manifest:
  `MIGRATION-MANIFEST.tsv` in that directory — measured 2,608 lines = header + 2,607 move entries
  (2,606 files + 1 `__pycache__/` dir entry holding 2 `.pyc`); on-disk file count 2,609 incl. the
  manifest itself.
- `.staging/` remains gitignored (`.gitignore:96`); git tracked-file count there was and stays **0**.

### 1c. Retention automation

- Script: `/opt/projects/journeyoflife/infrastructure/workstation-retention.sh` (`0750`), parameterised
  by tree root. Policy: `scratch/` > 14 d, `logs/` > 90 d (GDPR Art. 5(1)(e)); `backups/` and
  `evidence/` NEVER touched; any dir carrying `MIGRATION-MANIFEST.tsv` is exempt as a rollback store.
  `bash -n` clean; `--dry-run` executed on both trees (0 candidates). ⚠ `shellcheck` not installed on
  this workstation — UNVERIFIED, manual check required.
- Ledgers: `backups/backup-log.tsv` (`0600`) created in both trees, header
  `timestamp kind source sha256 size_bytes dest notes` (jolarca's ledger is tfstate-specific; this is
  the generic form — append one row per backup event).
- Cron: user `jol` had **no prior crontab** (empty state recorded). Installed two daily jobs
  (03:40 journeyoflife, 03:45 viavitae), output to each tree's `logs/retention.log`. Versioned copy:
  `infrastructure/crontab-jol.txt` (`0640`). `systemctl is-active cron` → `active`.
  ⚠ First SCHEDULED run not yet observed (next 03:40 local) — re-verify `logs/retention.log` tomorrow.

## 2. Verification (command outputs, 2026-11-19T15:48:53Z)

- `stat -c "%a %U:%G"` on all 12 new dirs per tree: `700 jol:projects` (private) / `2770 jol:projects`
  (cache, data/redis) — both trees identical.
- 20/20 cited-artifact resolution spot checks `OK` post-move (incl. `phase4-dirty-trees.json`,
  `phase7-compliance.json`, `migration-20261111/DEVIATIONS.md`, `wt-diskid`).
- `du -sh`: `.staging` 59 MB → 12 MB; scratch store 49 MB; `find -type f` measures 743 files kept
  in `.staging/` — reconciles exactly with the script keep-counter 735 + 8 `.pyc` files in the 3
  nested `__pycache__` dirs the walk skips (`migration-20261111/`, `wt-diskid/scripts/maintenance/`,
  `wt-enc/scripts/maintenance/`; the top-level one was moved); 2,609 files in the scratch store
  incl. the manifest.
- `crontab -l` matches `crontab-jol.txt`; cron daemon active.
- Git index: staged-entry count unchanged (11, all pre-existing concurrent-session content); this
  session staged nothing, committed nothing, modified no tracked file.

## 3. Rollback

- Scaffold: all dirs were created empty; `rmdir` reverses (ledgers/script/crontab copy are the only
  files — delete them, then `crontab /tmp/jol-crontab.bak` state = no crontab: `crontab -r`).
- Split migration: reverse per `MIGRATION-MANIFEST.tsv` (move each `dest_relpath` back to
  `.staging/<source_relpath>`); kept artifacts never moved, so citations were never at risk.
- Retention: `crontab -r` (no prior crontab existed) or remove the two CR-20261119-01 lines.

## 4. Open items

1. Landing commit must `git add` this record (untracked-citation class).
2. Via Vitae governance artifacts (classification, DPIA, controller determination, ecosystem-map
   entry) remain outstanding — the scaffold does not ratify scope; placement decision still bars
   Via Vitae VMs from ministry hypervisors.
3. `backups/` is same-partition (`/opt/projects`, nvme1n1p5) — satisfies §0.3 pre-change backups but
   is NOT off-host; PBS remains the authoritative recovery path for production.
4. First scheduled retention run to be witnessed 2026-11-20 (`logs/retention.log` in both trees).
5. `shellcheck` review of `workstation-retention.sh` when the tool is available.

## 5. Addendum — 2026-11-19T16:10Z, CR-20261119-02 (jolarca extension)

The operator approved the same treatment for the marketplace tree. Executed under a separate
change record in the jolarca-dev org's own repo (§0.2 segregation — marketplace changes are not
recorded here): `jolarca-infrastructure/audits/internal/2026-11-workstation-scaffold/CHANGE_RECORD.md`
(untracked at signing). Effects touching THIS record's assets:

- `infrastructure/crontab-jol.txt` updated: now THREE jobs (03:40 journeyoflife, 03:45 viavitae,
  03:50 jolarca). The jolarca job runs a byte-identical tenant-local script copy
  (`/opt/projects/jolarca/infrastructure/workstation-retention.sh`, `cmp` verified) — no
  cross-tree script dependency.
- Pre-change crontab backed up per §0.3:
  `backups/migrate/crontab-jol.bak.20261119T160931Z`, first real row appended to this tree's
  `backups/backup-log.tsv`.
- jolarca gained `evidence/`, `scratch/` (0700), `cache/`, `data/redis/` (2770) — same compose
  bind-mount defect fixed there too. Its `repos/jolarca-docs/.tmp` was KEPT (live
  `.markdownlint-cli2.jsonc` ignore path, not disposable scratch).
- Open item 4 now covers three trees' `logs/retention.log` (witness 2026-11-20).

## 6. Addendum — 2026-11-19T16:25Z, judgement/fix/verify pass (operator-requested)

Every impact claim re-measured; two defects found and fixed; owed items closed where possible.

**Verified claims (command outputs):**
- Security: all 12 private dirs across 3 trees `700 jol:projects`, no setgid; all 10 rotation
  subdirs `700`; secrets files untouched (mtimes 2026-11-14/17, root-owned, predate this work);
  jolarca tfstate `.age` backups + both ledgers byte-intact (Oct mtimes, sizes unchanged);
  `jolarca-infrastructure` remote = `github.com/jolarca-dev/jolarca-infrastructure.git`.
- Cross-repo: `docker compose -f infrastructure/docker-compose.dev.yml config --quiet` passes in
  ALL THREE trees (bind-mount paths now exist).
- Rollback assets: `crontab-jol.bak.20261119T160931Z` = 2-job pre-jolarca state;
  `crontab-jol.bak.20261119T162131Z` = 3-job pre-viavitae-local state; both restore-verified by
  inspection; evidence dirs empty (rmdir-able).

**Defect 1 (found by measurement, fixed):** 2,822 world-readable files inside
`journeyoflife/scratch/` — the migrated `.staging` files kept their original 0644/0664 modes.
The 0700 parent blocked traversal, but defence-in-depth failed. Fixed: world r/w/x stripped
recursively in all private dirs of all 3 trees; re-measure = **0** world-readable, **0**
world-writable.

**Defect 2 (found by aged-fixture self-test, fixed test-first):** the retention script's
rollback-store exemption only inspected TOP-LEVEL aged entries — an aged wrapper directory
containing a nested `MIGRATION-MANIFEST.tsv` store was `rm -rf`'d whole (RED proof: the first
self-test lost its fixture store). Fixed: depth-aware `purge_tree` — manifest-bearing dirs EXEMPT
at any depth, aged ancestors DESCENDed instead of removed. GREEN proofs: dry-run + live run on
aged fixture (`DESCEND` → `EXEMPT` → `PURGED ordinary-file`, store intact), plus the REAL
migration store aged to 30 d and measured `EXEMPT` (mtime restored afterwards). shellcheck
0.11.0 rc=0 on the fixed script.

**Consistency fix:** viavitae's 03:45 job ran the journeyoflife script — a cross-tree dependency
contradicting the self-containment principle applied to jolarca. Now all three trees run their own
byte-identical copy (`cmp` verified, shellcheck rc=0 each). Crontab backed up first
(`crontab-jol.bak.20261119T162131Z`, ledger row appended); `crontab-jol.txt` synced.

**Owed items closed:**
- shellcheck: installed 0.11.0 via `shellcheck-py` into `cache/shellcheck-venv` (the cache dir's
  first legitimate use); all 3 script copies lint rc=0. Open item 5 CLOSED.
- Scheduled-run witness: the EXACT cron command lines executed manually for all 3 trees, rc=0,
  `logs/retention.log` written in each (16:22:57Z pre-fix, 16:24:44Z post-fix). The cron daemon is
  active and the command lines are proven end-to-end; the 2026-11-20 scheduled witness remains
  owed as a schedule-layer check only (open item 4 narrowed, not closed).

**Rollback of this pass:** permission strips are one-way hardening (no rollback needed); script
fix reverses by restoring any pre-fix copy from the crontab-bak era (none archived — the fix is
strictly safer, proven by fixtures); viavitae-local switch reverses via
`crontab-jol.bak.20261119T162131Z`.

**Defect 3 (found by post-fix census, fixed at the root):** the manual witness runs created
`retention.log` files 0644 (cron's default umask) — 4 fresh world-readable offenders incl. the
second crontab `.bak`. Fixed two ways: `umask 077` added to the retention script (propagated to
all 3 copies, shellcheck rc=0 each), and a final fleet-wide strip of ALL group+world bits inside
private dirs (files → 600, dirs → 700; `projects` group has only `jol` as a member, but
owner-only semantics are now enforced by mode, not by membership). Final census: **0**
group-readable, **0** world-readable across all 12 private dirs; post-hardening witness run
rc=0 (16:27:48Z). jolarca tfstate files were already 600 and matched no strip predicate —
still byte-untouched.
