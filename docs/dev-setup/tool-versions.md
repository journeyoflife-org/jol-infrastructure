# Tool Version Matrix

Minimum-version **floors** for the tooling this repository runs, plus the versions actually measured
on the workstation. Corrected 2026-11-01 (finding F-36/F-37): the previous table was a
"Wishlist of pinned versions" — it listed AWS CLI/tfsec/kube-bench as tooling for a platform that has
no AWS, kept **Qodana** although it was retired fleet-wide, named Terraform 1.9.x while the workstation
runs 1.16.1, and asserted that `check-tools.sh` "validates CLI tools against minimum versions" when the
script compared nothing (it printed the floor and ignored it). Every number below was read from the
machine on 2026-11-01 with `./scripts/utils/check-tools.sh`; the CI column says where the tool is
really enforced.

| Tool | Floor (mandatory) | Workstation 2026-11-01 | Enforced by | Note |
|------|-------------------|------------------------|-------------|------|
| Terraform | ≥ 1.9.0 | 1.16.1 (`/usr/bin/terraform`) | `make lint-terraform`, CI `checkov-scan` | the AWS trees are frozen; Proxmox provider work lives in `jol-deploy` |
| OPA | ≥ 0.60 | 1.18.2 (`/usr/local/bin/opa`) | `make opa-test`/`opa-fmt`, CI `opa-test` | |
| checkov | ≥ 3.0 | 3.3.16 (`~/.local/bin/checkov`) | CI `checkov-scan` | 23 passed / 0 failed / 8 skipped on `main` (measured 2026-11-01) |
| **trivy** | **≥ 0.76** | ⚠ **0.52.2 (`/snap/bin/trivy`) — FAILS the floor** | CI `trivy-scan` (trivy-action pinned by sha) | measured: 0.52.2 cannot scan this tree — `fs … terraform/` exits FATAL (walk error) and `fs … .` exits 0 with `Detected config files num=0`, a green from a scan that parsed nothing. `make trivy` now refuses a `num=0` result. Upgrade the snap before treating the local run as evidence |
| Helm | ≥ 3.14 | **absent** | CI `helm-lint` | charts are linted in CI; local `make helm-lint` cannot run — UNVERIFIED locally, not a pass |
| pre-commit | ≥ 3.5 | `.venv/bin/pre-commit` 4.6.0 **and** `/usr/bin/pre-commit` 4.5.1 (both measured 2026-11-23) | git hook (re-installed 2026-11-23, see the venv note below) + CI `pre-commit-autoupdate` | the hook dispatches through the venv interpreter (`INSTALL_PYTHON` in `.git/hooks/pre-commit`); the PATH copy is only a fallback, so verify with `.venv/bin/pre-commit --version`, not `command -v pre-commit` |
| jq | ≥ 1.7 | 1.7 | scripts | |
| yq | ≥ 4.0 | **absent** | — | no gate in this repo invokes it; listed because scripts/ may grow to need it |
| shellcheck | ≥ 0.9 | 0.9.0 | `make lint-shell`, CI `shell-lint` | |
| yamllint | ≥ 1.35 | 1.38.0 (`.venv/bin/yamllint`; **absent from PATH**) | `make lint-yaml`, CI `yaml-lint` | two-pass: repo-wide strict + cloud-init userdata (`comments` relaxed, reach-proved). `make lint-yaml` invokes `yamllint` bare, so it only runs with the venv active — measured 2026-11-23: `PATH="$PWD/.venv/bin:$PATH" make lint-yaml` -> rc=0 |
| Ansible | ≥ 2.16 | **absent** | host-side runs (`cd ansible && ansible-playbook … --check`) | the playbooks are the deployment path for rag/llm/mcp hosts; run from the venv or admin01 |
| kubectl | ≥ 1.28 | 1.35.1 | pilot manifests | no managed cluster today; manifests are staged for the pilot VLAN |
| Python (repo venv) | 3.12 | 3.12.16 (`.venv/bin/python`, uv-managed base) | checkers (`check-changelog-table.py`, `check-record-stamps.py`) | stdlib-only by design so CI needs no setup-python |
| Node.js | 20.x | 20.20.2 (`/usr/bin/node`) | front-end repos, not this one | an nvm-managed 20.11.0 also exists — resolve with `which node` |
| pnpm | 10.30.3 | per jol-hub `packageManager` | front-end fleet | never substitute `npm install` |

**Advisory, never a failure** (AWS-era stack; this platform is 100% on-prem Proxmox — AGENTS.md §0.2):
`aws` (present, unused), `tfsec` (absent, deprecated — replaced by trivy), `kube-bench` (absent, no
managed cluster), `syft` (present, SBOMs are built in CI). Qodana is **removed from this matrix** — it
was retired fleet-wide (paid-job removal), so keeping a row for it documented a control that no longer
exists.

## Workstation IDE and agent-runtime matrix

The Qoder plugin and the binaries it self-installs are pinned here because the
agent receives repository context and, for Terraform work, sits upstream of
`plan`/`apply`. Automatic plugin updates are disabled in Qoder Settings — but an
IDE upgrade re-resolves the whole plugin set and can replace a build without
touching that setting. That is how the pin in the table above went stale
undetected: finding **QD-1**, observed 2026-09-17T14:28–14:30Z when both IDEs
moved to 2026.2.2 and the plugin moved to 2026.917.73315602. Verified on the
workstation 2026-09-17 by file inspection.

| Component | Pinned version | Identifier / evidence |
|-----------|----------------|-----------------------|
| PyCharm (back-end track) | 2026.2.2 | build `PY-262.10315.174` |
| WebStorm (front-end track) | 2026.2.2 | build `WS-262.10315.144` |
| Qoder plugin — PyCharm | 2026.917.73315602 | `~/.local/share/JetBrains/PyCharm2026.2/qoder-jetbrains/lib/instrumented-qoder-product-2026.917.73315602.jar` |
| Qoder plugin — WebStorm | 2026.917.73315602 | same jar name under `WebStorm2026.2/` — both IDEs share one `~/.qoder` state root, so a version skew between them would be a hidden config fork |
| security-scan plugin | 0.8.1 | `security-scan@qoder-bundler`. **Enablement switch is OFF** while its layer toggles read true — finding QD-6 in [qoder-setup.md](qoder-setup.md); do not cite it as an operating control until gate G2 closes |
| qodersec binary | 0.8.0 | `~/.qodersec/bin/qodersec-version.json`, channel `global`, written 2026-09-05T17:59:48Z |
| qodercli binary | 1.0.45 | `~/.qodersec/bin/qodercli-version.json`, channel `global` |
| terraform MCP plugin | 0.1.0 | `terraform@qoder-marketplace` |
| terraform MCP image | `hashicorp/terraform-mcp-server:1.0.0` @ `sha256:5ded3710465158bd671ff86ed58842076ec34017ed3bfb8116c158723a3b0399` | digest read from the local store 2026-09-17 (`docker image inspect --format '{{.RepoDigests}}'`). ⚠ QD-7 stays open: the vendor manifest at `~/.qoder/plugins/cache/qoder-marketplace/terraform/0.1.0/.qoder-plugin/mcp.json` still *launches* by mutable tag, so the digest above is a witness record, not an enforcement point. Enforce only by overriding the server in Qoder Settings → MCP with the `@sha256:` reference |
| context7 / playwright / chrome-devtools-mcp plugins | 1.0.0 / 1.0.0 / 1.2.0 | front-end track; each needs a reachable browser or network, so expect them to fail closed on an air-gapped host |
| Node.js | 20.20.2 | `/usr/bin/node`, system-wide. An nvm-managed 20.11.0 also exists and is **not** the active interpreter — resolve with `which node` |
| pnpm | 10.30.3 | required by jol-hub and every `jol-site-*` spoke (`packageManager`); never substitute `npm install` |
| Python (repository venv) | 3.12.16 | `.venv/bin/python` (uv-managed base under `~/.local/share/uv/python/`) |

`scripts/utils/check-tools.sh` enforces the FLOOR column above (real `sort -V` comparison since
2026-11-01 — before that it printed the floor and never compared it, finding F-37). It covers none of
the IDE or agent-runtime rows: that drift is checked manually at gate **G3** of
[qoder-setup.md](qoder-setup.md), after every IDE or plugin change and during the quarterly
maintenance window.

## Repository `.venv` rebuild record (2026-11-23)

The workstation checkout moved `/opt/jol/repos/jol-infrastructure` -> `/opt/projects/journeyoflife/repos/jol-infrastructure`
and the OS was upgraded to Ubuntu 26.04, which removed `/usr/bin/python3.12`. Both events were silent failures: the
environment kept existing on disk but every entry point in it became unresolvable. Measured 2026-11-23T12:40Z before the fix:

| Probe | Result |
|-------|--------|
| `readlink -f .venv/bin/python` | `/usr/bin/python3.12` — **no such file** (system python is 3.14.4), so PyCharm reported "No interpreter" |
| `head -1 .venv/bin/pre-commit` | `#!/opt/jol/repos/jol-infrastructure/.venv/bin/python` — retired path; all 60+ wrappers alike |
| `.git/hooks/pre-commit` `INSTALL_PYTHON` | `/opt/jol/repos/...` — the venv branch could never fire; the hook survived only on the `/usr/bin/pre-commit` 4.5.1 fallback |
| `.venv/lib/python3.12/site-packages` | 191 distributions, including the whole `jol-hub` Django/Celery application stack — no `.py` file in this repo imports it (the checkers are stdlib-only; only `pexpect` is used, by `.staging/` helpers) |

Rebuilt minimal, on the documented 3.12 floor, and archived rather than deleted:

```bash
# archived env: /opt/projects/journeyoflife/scratch/jol-infrastructure-dotvenv-orphan-20261123-124017
uv venv --python 3.12 .venv
uv pip install --python .venv/bin/python pre-commit==4.6.0 yamllint==1.38.0 pexpect
.venv/bin/pre-commit install && .venv/bin/pre-commit install-hooks
# re-verify: .venv/bin/python -V (3.12.16); .venv/bin/pre-commit --version (4.6.0);
#            .venv/bin/yamllint --version (1.38.0); sed -n '5p' .git/hooks/pre-commit (INSTALL_PYTHON path)
```

Application dependencies are deliberately NOT restored here: AGENTS.md §1 keeps application logic out of this repository,
and an infra venv that carries a Django stack is how drift becomes invisible. Install them in `jol-hub`'s own environment.

## Verification
```bash
./scripts/utils/check-tools.sh
```
