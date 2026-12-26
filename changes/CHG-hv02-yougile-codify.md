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
