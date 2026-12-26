# CHG-hv02-yougile-codify — VM 316 becomes Ansible-managed; YouGile tooling leaves /root

**Status: DRAFT — repo-only. Nothing on any host is changed by this change.**
**Date:** 2026-12-26  **Change class:** provisioning / codification (ADR-0013 debt)  **Risk:** NONE to the estate, MEDIUM at first apply
**Authority:** ADR-0013 §1–§2 (declarative cattle; Ansible authoritative) · #329 (install record) · #330 (hierarchy record) · owner instruction 2026-12-26.

## 0. Measured reason this change exists

- `git grep -il yougile origin/main -- ansible inventory` returned **zero hits** in this repo, and zero in `custos-arcae-control`.
- `inventory/prod/hosts.yml` had **no entry for VMID 316** — the guest served `https://yougile.jol.lan` while existing in no inventory, playbook or role: a shadow asset and a pet host.
- The operational scripts lived only in `/root` on the machine they administer (`yougile_bootstrap.py`, `yougile-mintkey.sh`, `yougile-setkey.sh`, `yougile-watch-mcp.sh`, `yougile-trace-mcp.sh`), so a rebuild lost the tooling along with the host.
- The live build itself (archive unpack, systemd unit, CA, nginx site, ufw rules, `conf.json`) existed only on the guest.

## 1. Executor / approver

Executor: agent (authored this change). **Applying the role to 316 is a separate, explicitly authorised action** and must start with `--check --diff` (§4). Approver: platform owner under ADR-012 single-operator governance.

## 2. Target environment and device list

- Repository only: `ansible/roles/yougile_server/**`, `ansible/playbooks/deploy-yougile.yml`, `inventory/prod/hosts.yml`, `scripts/yougile/**`, `CHANGELOG.md`.
- Nominal target of a future apply: `yougile-lab-01` (VMID 316 on pve-prod-hv02, 10.40.40.72, VLAN 40).

## 3. Maintenance window

None for this change. A real apply touches one lab guest and restarts the app once (≈5 s) when the unit or `conf.json` changes.

## 4. Pre-flight before any apply

1. `ansible-inventory -i inventory/prod/hosts.yml --host yougile-lab-01` resolves and shows `vmid: 316`.
2. `ansible-playbook -i inventory/prod/hosts.yml ansible/playbooks/deploy-yougile.yml --syntax-check`.
3. `ansible-lint ansible/roles/yougile_server ansible/playbooks/deploy-yougile.yml`.
4. `ansible-playbook -i inventory/prod/hosts.yml ansible/playbooks/deploy-yougile.yml --check --diff --tags yougile` — **must** run first and be read. The host was built by hand, so first-run drift is expected; that drift list is the deliverable of the first apply attempt.
5. Confirm the pre-change snapshot exists: `ns/jol-hv02/vm/316/2026-12-26T02:50:03Z`.

## 5. What the role converges — and what it deliberately does not

| Converged | Not converged, and why |
|---|---|
| packages; `yougile` account; `/opt/yougile`, `/var/lib/yougile`, `/var/log/yougile`; SHA256-pinned archive unpack; `yougile.service`; internal CA + leaf (created **only when absent**); nginx TLS site with websocket headers; ufw allow 22/80/443 and deny 8001; `mainPageUrl`; key-file modes | **Licence activation** — `license.key` and `machine.key` are host-bound and were obtained interactively; a rebuilt guest needs the owner to re-activate. **First admin account** — a web-UI signup; the agent does not set passwords. **RB5009 DNS record** — router change class. **Board content** — `scripts/yougile/bootstrap-hierarchy.py`. **Baseline hardening** (`roles/common`, `base_firewall`, `monitoring`) — 316 has never been onboarded to them; recorded as debt rather than silently bundled into this PR |

## 6. Verification of this change

Static only, because nothing was applied: `shellcheck` on the four scripts, `python3 -m py_compile` on the hierarchy runner, `ansible-playbook --syntax-check`, `ansible-lint` on the new role and playbook, and the repo's pre-commit hooks (yamllint, TruffleHog, detect-private-key, CHANGELOG table structure, record stamps).

Behavioural convergence is **not claimed**: it is deferred to the first `--check --diff` run, whose output will be reported separately rather than assumed.

## 7. Stop conditions

- A `--check` run that would delete or rewrite `license.key`, `machine.key`, `webplatform.key` or `database/` → stop and fix the role; those are live state, not build artefacts.
- Any task regenerating the CA while `ca.crt` exists → stop (invalidates every leaf and every client trust anchor).
- ufw enabled before the allow rules land → stop (admin lockout class). The role orders rules first for exactly this reason.

## 8. Rollback

Revert this commit. No host state is touched by the codification itself. The whole-host fallback remains `ns/jol-hv02/vm/316/2026-12-26T02:50:03Z`.

## 9. Outstanding after this change

1. Run `--check --diff` against 316 and record the drift list (expected candidates: app-tree ownership, `80_hygiene` modes, CA directory permissions).
2. Decide whether 316 joins `roles/common`, `base_firewall` and `monitoring` — it is currently outside all three, so `monitoring_enabled: false` in the inventory is honest, not a target.
3. CA private-key escrow — still a single copy on the guest.
4. `/admin` exposure, SMTP placeholders, the #323 rename, the seeded demo content and the stray `Profile` company.
5. Fold `bootstrap-hierarchy.py` into the role as a post-provision step once the API shapes are stable, so infrastructure and content converge from one place.

## 10. Process note kept for the record

This file was first written with an **unquoted** heredoc while containing many backtick spans; the shell executed them, so the initial version had empty holes where commands were substituted and one stray tool message embedded. No host was touched — the substituted commands were all read-only (`git grep`, `ansible-inventory`, `--syntax-check`, `ansible-lint`) — but the file was rewritten with a quoted heredoc and re-checked. Recorded here rather than quietly replaced, because "the document that records a change" is itself an artefact that needs verification.

---

## 11. Dated erratum — the first `--check --diff` run, and what it found (2026-12-26)

§6 deferred behavioural convergence to this run. It happened, **read-only**, from the
workstation inside `ansible/`:
`ansible-playbook -i ../inventory/prod/hosts.yml playbooks/deploy-yougile.yml --check --diff`.
It found **five defects in the code merged as #331** and **four genuine host-drift
items**. §6's claim that nothing was applied still holds: `--check` only, no handler
executed.

### Defects in the merged role (all corrected in this follow-up)

| # | Defect | Evidence | Fix |
|---|---|---|---|
| D1 | `40_pki.yml` built the fullchain with `lookup('file', …)`, which evaluates on the **control node**, not the target | aborted the run at task 17/25: `Unable to access the file '/etc/ssl/yougile/tls.crt': File not found` — no such path on the workstation. Where a same-named path *did* exist it would silently assemble wrong content | `ansible.builtin.slurp` from the target + `copy` the concatenation |
| D2 | Three PKI `command` tasks carried `changed_when: true`, overriding the `creates:` short-circuit | a fully converged host reported it would **regenerate the CA and re-sign the leaf** — precisely the false alarm §7 makes a stop condition. Two-case probe: without `changed_when`, existing `creates` path → `ok`, missing → `changed` | `changed_when` removed; the follow-up run reports `ok` for all three |
| D3 | 🔴 leaf key generation gated on `creates: tls.csr` while the host has **no csr** (it holds `tls.key` + `tls.crt`) | a real apply would mint a NEW key and then SKIP signing (tls.crt exists) → nginx serving a certificate that no longer matches its key. Silent outage on first apply | gated on `creates: tls.key` |
| D4 | `60_firewall.yml` passed `port: "80/tcp"` | `community.general.ufw` → `ERROR: Bad port '80/tcp'`, `failed=1` on every item. **This was the exact task #331 disclosed as unvalidatable because galaxy returned 503 — the disclosure was honest but was not a substitute for verification** | split into `port` + `proto`; run now reports `ok` for 22/80/443 allow, 8001 deny, `enabled` |
| D5 | #331's bulk variable rename mangled six literal `yougile_server` strings into `yougile_server_server` | visible in the nginx diff as `role yougile_server_server`. My post-rename guard grepped `yougile_server_server_` **with a trailing underscore**, so it matched nothing → a vacuous pass, the same failure class as an empty grep on a wrong ref | all six corrected; guard rewritten |

Also: `ansible_user: ca-lab-admin` added to the inventory entry. #331 recorded no
connection user, so the playbook could not run without a manual `-e` override —
codification that cannot be executed is not codification.

### Genuine host drift (four items — the host is *less* correct than the role)

| # | Path | Live | Role | Note |
|---|---|---|---|---|
| H1 | `/opt/yougile/yougile/conf.json` | **0666** | 0644 | **cause proven, not assumed**: `tar tzvf … yougile/conf.json` shows `-rw-rw-rw- root/root` — the **vendor archive ships it world-writable**. On a host with `standaloneAdminConsole: true`, world-writable app config is a finding in its own right |
| H2 | `license.key`, `machine.key`, `webplatform.key` | 0644 yougile:yougile | 0640 root:yougile | the known hygiene item, now converging |
| H3 | `/etc/nginx/sites-available/yougile` | no managed-by marker | adds `# Managed by Ansible` | deliberate. A stray blank line the template added was removed so future diffs stay quiet |
| H4 | `/etc/systemd/system/yougile.service` | `Description=… (v41.4.8)` | was `(41.4.8)` | template corrected to match reality; re-run reports `ok` |

### Not drift — check-mode artefacts, labelled so nobody acts on them

- **A1** `Update apt cache` → `changed`: `cache_valid_time` cannot be evaluated under `--check`.
- **A2** `Download the pinned boxed archive` → `changed`: the archive **is** present (`/var/tmp/ygdl/yougile.tar.gz`, verified by stat); `get_url` cannot confirm a checksum it did not fetch.

### Corrected run, final state

`ok=32 changed=6 failed=0 skipped=1` — the six changed are exactly A1, A2, H1, H2 (×3)
and H3. The §7 stop conditions do **not** fire: no CA regeneration is predicted, the
firewall converges rather than rewrites, and nothing touches `database/`.

### One item deliberately left alone

`[WARNING]: Found variable using reserved name 'environment'` (hosts.yml). The
per-host `environment:` field collides with Ansible's reserved keyword, but it is the
repo-wide record schema (`prox01`, `pbs01` use it too), so it was **not** renamed
unilaterally here — that is a repository-level decision, not a YouGile one.
