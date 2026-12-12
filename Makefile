# =============================================================================
# Makefile — jol-infrastructure
# Common targets for validation, scanning, planning, and deployment
# SOC 2 CC8.1 — All changes validated before merge
# =============================================================================

.DEFAULT_GOAL := help
SHELL := /bin/bash
.ONESHELL:
.DELETE_ON_ERROR:

# Colors
GREEN  := \033[0;32m
YELLOW := \033[1;33m
RED    := \033[0;31m
CYAN   := \033[0;36m
NC     := \033[0m

# Environments
ENVS := dev staging prod

# ---------------------------------------------------------------------------
# Validation & Linting
# ---------------------------------------------------------------------------
.PHONY: validate
validate: fmt lint opa-test opa-fmt helm-lint checkov trivy  ## Run all validation checks

.PHONY: fmt
fmt:  ## Format Terraform files
	@echo "$(GREEN)Formatting Terraform...$(NC)"
	terraform fmt -recursive terraform/

.PHONY: lint
lint: lint-yaml lint-shell lint-terraform lint-terraform-fmt lint-changelog lint-stamps lint-doc-claims check-secrets  ## Lint all code

.PHONY: lint-yaml
lint-yaml:  ## Lint YAML files, warnings included
	@echo "$(GREEN)Linting YAML...$(NC)"
	@# --strict added 2026-11-01 (finding F-35): without it yamllint EXITS 0 on warnings, and the fleet
	@# had two of them. They are NOT fixed by editing the files — cloud-init only recognises its
	@# directive as the literal `#cloud-config` at line 1 column 0, which `comments` flags; the files say
	@# so in their own headers. They are therefore linted by the second pass below, under a config that
	@# relaxes `comments` only. Measured before any of this: repo-wide non-strict rc=0 with 2 warnings.
	yamllint -c .yamllint.yaml --strict .
	@for f in ansible/roles/terraform_runner/files/cloud-init-userdata.yaml \
		  ansible/roles/terraform_state_db/files/cloud-init-userdata.yaml; do \
		echo "  → $$f (cloud-init config: comments rule relaxed, everything else still enforced)" ; \
		yamllint -c ansible/.yamllint-cloudinit.yaml --strict "$$f" || exit 1 ; \
	done
	@# REACH PROOF for the second pass — `ignore:` is inherited from the parent config, which excludes
	@# exactly these paths, so a mistake in ansible/.yamllint-cloudinit.yaml would make the pass lint
	@# NOTHING and still exit 0 (the F-5/F-16 class: an absent measurement wearing a green). Red test run
	@# in-line on a deliberately malformed file; if that passes, the gate is dead and the target fails.
	@tmp="$$(mktemp -d)"; printf '#cloud-config\nhostname: x\nusers:\n  - name: a\n   bad_indent: 1\n' > "$$tmp/bad.yaml"; \
	if yamllint -c ansible/.yamllint-cloudinit.yaml --strict "$$tmp/bad.yaml" > /dev/null 2>&1; then \
		echo "REACH FAILURE: the cloud-init config accepted a malformed file — it is linting nothing"; \
		rm -rf "$$tmp"; exit 1 ; \
	fi; \
	rm -rf "$$tmp"; echo "  ok   cloud-init config reach proved (a malformed userdata file is rejected)"

.PHONY: lint-shell
lint-shell:  ## Lint shell scripts
	@echo "$(GREEN)Linting shell scripts...$(NC)"
	find scripts/ -name '*.sh' -exec shellcheck -x {} +

.PHONY: lint-terraform
lint-terraform:  ## Validate Terraform per environment
	@echo "$(GREEN)Validating Terraform...$(NC)"
	@for env in $(ENVS); do \
		echo "  → $$env" ; \
		(cd "terraform/environments/$$env" && terraform init -backend=false -input=false > /dev/null 2>&1 && terraform validate) || exit 1 ; \
	done

.PHONY: lint-terraform-fmt
lint-terraform-fmt:  ## Check Terraform canonical formatting WITHOUT rewriting anything
	@echo "$(GREEN)Checking Terraform formatting...$(NC)"
	@# Added 2026-11-01 (finding F-34). `make fmt` REFORMATS, so it can never fail and therefore was
	@# never a gate: five `versions.tf` files reached `main` non-canonical (the `# frozen — Proxmox-only`
	@# comments use two spaces before `#`, `terraform fmt` wants one). Measured: `terraform fmt
	@# -recursive -check terraform/` -> rc=3 listing all five; after `make fmt` -> rc=0. The pre-commit
	@# hook `terraform_fmt` existed but `.git/hooks/pre-commit` did not (F-14/F-23 class: a control
	@# nothing invokes), so nothing in CI could see the drift either.
	terraform fmt -recursive -check -diff terraform/

.PHONY: lint-changelog
lint-changelog:  ## Check CHANGELOG.md rows are valid table rows (issue #134)
	@echo "$(GREEN)Checking CHANGELOG table structure...$(NC)"
	python3 scripts/maintenance/check-changelog-table.py --self-test

.PHONY: lint-stamps
lint-stamps:  ## Check every Z-labelled stamp in the ledger is a real UTC instant (issue #140)
	@echo "$(GREEN)Checking record-stamp integrity...$(NC)"
	@# self-test FIRST: a stamp checker that has never been observed to FAIL cannot be trusted with
	@# the SOC 2 CC8.1 ledger. Then the real scan of the eight default files.
	@# Wired here because the hook alone was not a control: `.git/hooks/pre-commit` has never
	@# existed on this working copy (measured 2026-11-01T16:31Z: `ls: cannot access
	@# '.git/hooks/pre-commit'`), so a bad stamp could only be caught by a human who happened
	@# to run this by hand — finding F-23, issue #140.
	python3 scripts/maintenance/check-record-stamps.py --self-test

.PHONY: lint-doc-claims
lint-doc-claims:  ## Check that prose claims about controls are re-checkable, not permanent (audit F-40..F-47)
	@echo "$(GREEN)Checking documentation claims...$(NC)"
	@# Added 2026-11-12. This target is NOT what makes the control work, and the comment says so
	@# because assuming otherwise is exactly the defect class the checker hunts. The enforcement
	@# point measured 2026-11-12T17:19Z: `infra-validate.yml` job `changelog-guard` runs
	@# `make test-gates` (line 73), which globs `scripts/maintenance/tests/test-doc-claims.sh`, and
	@# that fixture runs the LIVE scan of this repo (line 79) plus a floor on the debt-note count
	@# (line 46) so a blinded detector fails the suite. Locally, `.git/hooks/pre-commit` dispatches
	@# through `.venv/bin/python -m pre_commit` (pre-commit 4.6.0 verified present; the bare
	@# `pre-commit` on PATH is absent — which is why `command -v pre-commit` alone misleads).
	@# The target exists for OPERATOR PARITY only: `check-changelog-table.py` and
	@# `check-record-stamps.py` each have a `lint-*` target, `check-doc-claims.py` had none, so
	@# `make lint-doc-claims` returned "No rule to make target" (rc=2) and was read as a broken
	@# gate instead of a missing alias — by this operator, in this session. `lint:` now names it,
	@# which changes no CI behaviour: no workflow calls `make lint` (measured: CI calls
	@# `make lint-yaml` and `make test-gates` directly).
	@# self-test FIRST: a detector never observed to FAIL cannot be trusted over prose (F-23 lesson).
	python3 scripts/maintenance/check-doc-claims.py --self-test

.PHONY: test-gates
test-gates:  ## Run the watchdog/helper gate fixtures (scripts/maintenance/tests/)
	@echo "$(GREEN)Running gate fixtures...$(NC)"
	@for t in scripts/maintenance/tests/test-*.sh; do \
		echo "  → $$t" ; \
		bash "$$t" || exit 1 ; \
	done

.PHONY: opa-test
opa-test:  ## Run OPA policy tests
	@echo "$(GREEN)Running OPA tests...$(NC)"
	opa test policies/opa/ -v --coverage

.PHONY: opa-fmt
opa-fmt:  ## Check OPA formatting
	@echo "$(GREEN)Checking OPA format...$(NC)"
	opa fmt --fail policies/opa/

# ---------------------------------------------------------------------------
# Security Scanning
# ---------------------------------------------------------------------------
.PHONY: scan
scan: checkov trivy trufflehog  ## Run all security scans

.PHONY: checkov
checkov:  ## Run Checkov policy scan
	@echo "$(GREEN)Running Checkov...$(NC)"
	checkov -d terraform/ --config-file policies/checkov/.checkov.yaml

.PHONY: trivy
trivy:  ## Run Trivy IaC security scan, and refuse to report a scan that inspected nothing
	@echo "$(GREEN)Running Trivy...$(NC)"
	@# Reach guard added 2026-11-01 (finding F-33). Measured on this workstation (snap trivy 0.52.2):
	@#   `trivy fs --scanners misconfig ... terraform/`  -> FATAL "walk dir error: ... lstat terraform:
	@#     no such file or directory", rc=1  (also rc=1 on a PRISTINE `git archive main terraform` copy,
	@#     so it is not a local-artifact problem — this binary cannot walk this tree at all);
	@#   `trivy fs --scanners misconfig .`              -> rc=0 with "Detected config files num=0".
	@# That second result is the dangerous one: a GREEN exit code from a scan that parsed ZERO files, the
	@# same "unmeasured quantity presented as health" class as pbs01 gate 3 (F-5) and the dead gate 10.
	@# CI is unaffected: `infra-validate.yml` runs trivy-action (pinned version) on a fresh checkout and
	@# uploads SARIF, and it is green — so the enforcement point is CI, and the local target must now say
	@# so out loud instead of passing silently.
	@out="$$(mktemp)"; rc=0; \
	trivy fs --scanners misconfig --severity HIGH,CRITICAL --exit-code 1 terraform/ > "$$out" 2>&1 || rc=$$?; \
	cat "$$out"; \
	if [[ $$rc -eq 0 ]] && grep -qE "Detected config files\s+num=0" "$$out"; then \
		echo "TRIVY SCANNED NOTHING (num=0) — an absent measurement is NOT a pass; UNVERIFIED locally, CI is the enforcement point"; \
		rm -f "$$out"; exit 1; \
	fi; \
	if [[ $$rc -eq 0 ]] && ! grep -qE "Detected config files\s+num=[1-9]" "$$out"; then \
		echo "TRIVY REACH UNPROVEN — its own output never says it parsed at least one file; NOT a pass"; \
		rm -f "$$out"; exit 1; \
	fi; \
	rm -f "$$out"; exit $$rc

.PHONY: trufflehog
trufflehog:  ## Scan for secrets with TruffleHog
	@echo "$(GREEN)Running TruffleHog...$(NC)"
	trufflehog filesystem --only-verified .

# ---------------------------------------------------------------------------
# Helm
# ---------------------------------------------------------------------------
.PHONY: helm-lint
helm-lint:  ## Lint all Helm charts
	@echo "$(GREEN)Linting Helm charts...$(NC)"
	@for chart in helm/charts/jol-*/; do \
		if [ -f "$$chart/Chart.yaml" ]; then \
			echo "  → $$(basename $$chart)" ; \
			helm lint "$$chart" || exit 1 ; \
		fi \
	done

.PHONY: helm-template
helm-template:  ## Dry-run Helm template rendering
	@echo "$(GREEN)Rendering Helm templates...$(NC)"
	@for chart in helm/charts/jol-backend helm/charts/jol-frontend helm/charts/jol-analytics helm/charts/jol-commerce; do \
		name=$$(basename $$chart) ; \
		echo "  → $$name" ; \
		helm template "$$name" "$$chart" > /dev/null || exit 1 ; \
	done

# ---------------------------------------------------------------------------
# Terraform Plan
# ---------------------------------------------------------------------------
.PHONY: plan-dev
plan-dev:  ## Terraform plan for dev environment
	@echo "$(GREEN)Planning dev...$(NC)"
	cd terraform/environments/dev && terraform init -input=false && terraform plan -input=false -out=tfplan

.PHONY: plan-staging
plan-staging:  ## Terraform plan for staging environment
	@echo "$(GREEN)Planning staging...$(NC)"
	cd terraform/environments/staging && terraform init -input=false && terraform plan -input=false -out=tfplan

.PHONY: plan-prod
plan-prod:  ## Terraform plan for prod environment
	@echo "$(GREEN)Planning prod...$(NC)"
	cd terraform/environments/prod && terraform init -input=false && terraform plan -input=false -out=tfplan

# ---------------------------------------------------------------------------
# Kubernetes
# ---------------------------------------------------------------------------
.PHONY: kube-lint
kube-lint:  ## Validate Kubernetes manifests with kubeval
	@echo "$(GREEN)Validating Kubernetes manifests...$(NC)"
	find kubernetes/ -name '*.yaml' -exec kubeval --strict {} +

# ---------------------------------------------------------------------------
# Cost
# ---------------------------------------------------------------------------
.PHONY: cost-dev
cost-dev:  ## Estimate cost for dev environment
	@echo "$(CYAN)Estimating dev costs...$(NC)"
	./scripts/utils/tf-cost-estimate.sh dev

.PHONY: cost-staging
cost-staging:  ## Estimate cost for staging environment
	@echo "$(CYAN)Estimating staging costs...$(NC)"
	./scripts/utils/tf-cost-estimate.sh staging

.PHONY: cost-prod
cost-prod:  ## Estimate cost for prod environment
	@echo "$(CYAN)Estimating prod costs...$(NC)"
	./scripts/utils/tf-cost-estimate.sh prod

# ---------------------------------------------------------------------------
# Documentation
# ---------------------------------------------------------------------------
.PHONY: docs
docs:  ## Generate Terraform documentation
	@echo "$(GREEN)Generating Terraform docs...$(NC)"
	./scripts/utils/generate-terraform-docs.sh

# ---------------------------------------------------------------------------
# Pre-commit
# ---------------------------------------------------------------------------
.PHONY: pre-commit
pre-commit:  ## Run all pre-commit hooks
	@echo "$(GREEN)Running pre-commit...$(NC)"
	pre-commit run --all-files

.PHONY: check-secrets
check-secrets:  ## Tracked-artifact secret guard (same script the CI job + hook run)
	@echo "$(GREEN)Checking no secret-bearing artifact is git-tracked...$(NC)"
	@bash scripts/maintenance/check-tracked-secrets.sh --self-test

.PHONY: install-hooks
install-hooks:  ## Install the pre-commit git hook (rewrites INSTALL_PYTHON after a venv rebuild)
	@echo "$(GREEN)Installing pre-commit hook...$(NC)"
	@# The installed hook resolves its interpreter from the INSTALL_PYTHON line, so it MUST be
	@# re-run after any .venv rebuild or checkout-path change (workstation baseline note).
	@if [ -x .venv/bin/pre-commit ]; then \
		.venv/bin/pre-commit install ; \
	else \
		pre-commit install ; \
	fi

.PHONY: hooks-status
hooks-status:  ## PROVE the git hook is installed (never trust the docstring — measure it)
	@echo "$(GREEN)Verifying .git/hooks/pre-commit is installed...$(NC)"
	@# Added 2026-12-11 because the repo records CONTRADICT themselves on this (Makefile: "never
	@# existed" vs .pre-commit-config.yaml 2026-11-05: "measured false, hook exists"). A control
	@# that is documented-but-not-installed is not a control (F-23). This target makes install
	@# state a MEASUREMENT, not an assertion, and fails loudly so a fresh clone cannot silently
	@# skip every local gate. Note: CI (`secret-artifact-guard`, `gitleaks-scan`) is the
	@# non-bypassable enforcement; this hook is the fast local convenience layer.
	@if [ -x .git/hooks/pre-commit ] && grep -q 'File generated by pre-commit' .git/hooks/pre-commit; then \
		echo "  ✓ .git/hooks/pre-commit present, executable, pre-commit-generated" ; \
		echo "  INSTALL_PYTHON: $$(grep -m1 INSTALL_PYTHON .git/hooks/pre-commit || echo '<none found>')" ; \
		grep -q tracked-secret-guard .pre-commit-config.yaml \
			&& echo "  ✓ tracked-secret-guard hook is wired into the config" \
			|| { echo "  ✗ tracked-secret-guard MISSING from .pre-commit-config.yaml"; exit 1; } ; \
	else \
		echo "  ✗ git hook NOT installed — run 'make install-hooks'" ; exit 1 ; \
	fi

# ---------------------------------------------------------------------------
# Audit
# ---------------------------------------------------------------------------
.PHONY: audit-evidence
audit-evidence:  ## Collect SOC 2 evidence artifacts
	@echo "$(GREEN)Collecting SOC 2 evidence...$(NC)"
	./scripts/audit/collect-soc2-evidence.sh

.PHONY: verify-encryption
verify-encryption:  ## Verify state bucket encryption
	@echo "$(GREEN)Verifying encryption...$(NC)"
	./scripts/utils/verify-state-encryption.sh

.PHONY: check-tools
check-tools:  ## Verify all required tools are installed
	@echo "$(GREEN)Checking tools...$(NC)"
	./scripts/utils/check-tools.sh

# ---------------------------------------------------------------------------
# Help
# ---------------------------------------------------------------------------
.PHONY: help
help:  ## Show this help
	@echo "jol-infrastructure Makefile targets:"
	@echo ""
	@grep -E '^[a-zA-Z_-]+:.*?## .*$$' $(MAKEFILE_LIST) | sort | \
		awk 'BEGIN {FS = ":.*?## "}; {printf "  $(GREEN)%-20s$(NC) %s\n", $$1, $$2}'
