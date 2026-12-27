# CHG-gate-fixture-cwd-guard — `test-pve-rotate-order.sh` was cwd-dependent and could hang

**Date:** 2026-12-26  ·  **Status:** proposed  ·  **Repository:** journeyoflife-org/jol-infrastructure

> **Scope reduced while authoring, and the reason is the point.** This began as "add a CI job that runs the
> gate fixtures", on the finding that no job executed them. **That finding was wrong.** `infra-validate.yml`
> already runs them: the `changelog-guard` job (📋 *CC8.1 Record + Gate Fixtures*) calls `make test-gates` at
> lines 66–67, and on this PR its step 4 *"Watchdog / helper gate fixtures (must be able to fail)"* returns
> **success**. The mistaken conclusion came from grepping the workflow for `maintenance/tests` and `.sh` —
> `make test-gates` contains neither string, so an existing enforcement looked like an absence. Same failure
> family as the `NO .--prune-backups` pattern (a `.` where the text has a space) and the `origin/main~3`
> negative control that turned out byte-identical: **a zero produced by the probe, not by the world.**
> The duplicate `gate-fixtures` job was therefore removed before this PR was opened; what remains is the
> genuine defect below.

## 1. Executor role

platform owner (agent authored and verified).

## 2. Approver role

platform owner; ADR-012 records no eligible independent reviewer in this organisation.

## 3. Target environment and device list

| Item | Value |
|---|---|
| File | `scripts/maintenance/tests/test-pve-rotate-order.sh` (1 file, +26/−5) |
| Devices | none. Test-only change; no host, workflow, or CI behaviour is altered |

## 4. Maintenance window and duration

None. Effect is immediate for anyone running the fixture.

## 5. Pre-flight checks

- `make test-gates` on pristine `origin/main`: **`ran=16 fixture(s); failures: none`** — confirmed the suite
  is already executed by CI (`changelog-guard`), which is what invalidated the original scope.
- Only this fixture lacks a `${BASH_SOURCE[0]}`-relative target: `grep -L BASH_SOURCE scripts/maintenance/tests/*.sh`
  returned exactly `test-pve-rotate-order.sh`.

## 6. Apply steps

Merge (squash). Nothing to deploy.

## 7. Verification and success criteria

- `make test-gates` still reports `ran=16; failures: none`.
- From a **different** working directory: resolves the repo copy and passes (previously: hang or 8 false failures).
- Piping a historical copy still works and still **fails** on the pre-fix version.

## 8. Stop conditions

If the fixture reports `ran=0` anywhere, or FATALs on a valid path, revert — the resolution changed and
something else depends on the old CWD behaviour.

## 9. Recovery path

Revert the commit. Test-only file; no runtime artefact references it.

## 10. Rollback owner and deadline

Platform owner, immediately on §8.

---

## 11. The defect

```bash
TARGET="${1:-scripts/maintenance/pve-rotate-cipassword.sh}"   # relative to the CALLER'S CWD
...
if [[ ! -f "$TARGET" ]]; then
    T="$(mktemp ...)"; cat > "$T"                             # reads STDIN when the file is missing
    SRC="$T"
fi
```

Two failure modes, both reproduced:

| Invocation | Before | After |
|---|---|---|
| from another directory, interactive | **hangs** — `cat` waits on the terminal forever | `FATAL: … not found and stdin is a terminal`, **rc=2** |
| from another directory, stdin closed | parses an **empty file** → **8 spurious failures** | `FATAL: stdin carried no script content`, **rc=2** |
| from the repo root | works | works (`8 passed, 0 failed`) |
| piped `git show <ref>:…` (documented RED-demo mode) | works | works; pre-fix `af3992f` copy still fails **8 assertions** |

It hid in CI because Actions checks out at the repository root, so the default path resolved. The people
this fixture protects are humans running it from elsewhere — and one of those modes is a **hang**, which in a
test suite is worse than a failure because it looks like work in progress.

## 12. The fix

Resolve the default from the script's own location, like every other fixture in the directory
(`${BASH_SOURCE[0]}` → `$HERE/../pve-rotate-cipassword.sh`). Stdin support is **kept**, because piping a
historical copy is the documented way to watch the fixture go RED, but it is now refused when stdin is a
terminal and when the piped content is empty — the two states that produced a hang and a false verdict.

## 13. Evidence

- `make test-gates`: **`ran=16 fixture(s); failures: none`**, rc=0.
- `find scripts/ -name '*.sh' -exec shellcheck -x {} +` (CI's own `shell-lint`): **rc=0, 0 findings**.
- Negative control that can actually fail: pre-fix copy from **`af3992f`** (148 lines vs 227) → **`rc=1`,
  `1 passed, 8 failed`**, including *"FAIL old blanket claim removed: 'nothing was changed' is still present —
  it was false of the host"*. The first attempt used `origin/main~3`, which `git diff --stat` showed to be
  **identical** — a vacuous control, discarded rather than reported as a result.
- tty branch proved on a **real pty** (`pty.fork`). An earlier harness reported "HUNG" only because it
  treated the child's `EIO` as a timeout instead of reaping it — a bug in the test, corrected here.

## 14. Follow-up this record exposes, not performed here

Because CI **does** run the fixtures, the two orphaned files are not a coverage hole but a **feature** gap:
`test-pbs01-gate10.sh` and `test-home-migration-e2e.sh` live only on unmerged branches with no PR ever
opened (`wip/audit-snapshot-20261212`, `fix/home-migration-orchestration`, reachable via `protect/*` tags).
`test-pbs01-gate10.sh` cannot even be evaluated — `main` has gates 0–9 and no gate 10 — and both
home-migration variants fail against `main` (664-line script vs 2255 on the branch). Landing them means
landing the features, as their own change classes.
