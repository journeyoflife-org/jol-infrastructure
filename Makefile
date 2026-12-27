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
lint: lint-yaml lint-shell lint-terraform lint-changelog check-secrets  ## Lint all code

.PHONY: lint-yaml
lint-yaml:  ## Lint YAML files
	@echo "$(GREEN)Linting YAML...$(NC)"
	yamllint -c .yamllint.yaml .
	@echo "$(GREEN)Linting cloud-init userdata (relaxed comments rule, F-35)...$(NC)"
	yamllint -c ansible/.yamllint-cloudinit.yaml \
		ansible/roles/terraform_runner/files/cloud-init-userdata.yaml \
		ansible/roles/terraform_state_db/files/cloud-init-userdata.yaml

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

.PHONY: lint-changelog
lint-changelog:  ## Check CHANGELOG.md rows are valid table rows (issue #134)
	@echo "$(GREEN)Checking CHANGELOG table structure...$(NC)"
	python3 scripts/maintenance/check-changelog-table.py --self-test

# Floor, not an expected count: set at today's fixture total so ADDING a fixture never
# needs an edit here, while wholesale deletion or a moved directory does. Override on the
# command line to exercise the guard: make test-gates GATE_MIN_FIXTURES=99
GATE_MIN_FIXTURES ?= 16

.PHONY: test-gates
test-gates:  ## Run the watchdog/helper gate fixtures (scripts/maintenance/tests/)
# Fixed 2026-12-12 (audit sweep). The old recipe used `bash "$t" || exit 1`, which
# stopped at the FIRST failing fixture alphabetically. test-home-migration-e2e.sh (a
# workstation home-cutover simulation reading stale /tmp state) sorts early, so a purely
# environmental failure there silently masked every later hv0x/pbs01 fixture - an
# unmeasured quantity presented as a green suite (repo F-5 class). Now every fixture runs,
# failures are collected, and the target exits non-zero if ANY failed.
# Added 2026-12-27 (zero-coverage guard, changes/CHG-gate-fixture-zero-coverage.md).
# This target is the enforcement point for the whole suite - infra-validate.yml runs it in
# the changelog-guard job - so the target has to prove it measured something. Before this
# change an empty or renamed fixture directory left the bash glob unexpanded: the loop ran
# ONE iteration over the literal pattern, printed ran=1 beside a "No such file or
# directory" line, and exited 1. That is non-zero, so the suite did not go green, but it
# was reported as a failed fixture rather than as a suite that ran nothing, and a reader
# could not tell a broken gate from a vanished one. Three structural states now abort with
# rc=2 and their own line: the directory is missing, the glob matches no fixture, or the
# count is under GATE_MIN_FIXTURES. A .sh in the directory that does not match test-*.sh
# aborts too, because the glob would skip it and the suite would be smaller than it looks.
# make exits 2 for any recipe failure, so the abort/failure distinction is carried by the
# printed line and by make's own "Error N" suffix, not by make's exit status alone.
# Proven in both directions by scripts/maintenance/tests/test-gate-coverage.sh.
	@echo "$(GREEN)Running gate fixtures (independently, no fail-fast masking)...$(NC)"
	@GATE_DIR=scripts/maintenance/tests; \
	if [ ! -d "$$GATE_DIR" ]; then printf 'GATE ABORT: %s is missing - the fixture suite cannot be measured, so it is not a pass\n' "$$GATE_DIR"; exit 2; fi; \
	declare -a GATE_MATCHED=() GATE_STRAY=(); \
	shopt -s nullglob; \
	GATE_MATCHED=( $$GATE_DIR/test-*.sh ); \
	for f in $$GATE_DIR/*.sh; do case "$$f" in */test-*.sh) : ;; *) GATE_STRAY+=( "$$f" ) ;; esac; done; \
	shopt -u nullglob; \
	if [ "$${#GATE_MATCHED[@]}" -eq 0 ]; then printf 'GATE ABORT: zero-coverage - %s/test-*.sh matched no fixture. An empty suite is not a green suite.\n' "$$GATE_DIR"; exit 2; fi; \
	if [ "$${#GATE_STRAY[@]}" -ne 0 ]; then printf 'GATE ABORT: %s .sh file(s) in %s do not match test-*.sh, so the glob skips them: %s\nName them test-*.sh, or move a shared helper out of the fixture directory.\n' "$${#GATE_STRAY[@]}" "$$GATE_DIR" "$${GATE_STRAY[*]}"; exit 2; fi; \
	if [ "$${#GATE_MATCHED[@]}" -lt $(GATE_MIN_FIXTURES) ]; then printf 'GATE ABORT: only %s fixture(s) matched, the floor is GATE_MIN_FIXTURES=$(GATE_MIN_FIXTURES). Restore the missing fixtures, or lower the floor in the Makefile as a deliberate act.\n' "$${#GATE_MATCHED[@]}"; exit 2; fi; \
	echo "  coverage: $${#GATE_MATCHED[@]} fixture(s) matched, floor $(GATE_MIN_FIXTURES)"; \
	fail=0; failed=""; \
	for t in "$${GATE_MATCHED[@]}"; do \
		echo "  -> $$t" ; \
		if bash "$$t"; then : ; else fail=1 ; failed="$$failed $$t" ; fi ; \
	done ; \
	echo "--- gate summary: ran=$${#GATE_MATCHED[@]} fixture(s); failures:$${failed:- none} ---" ; \
	if [ "$$fail" -ne 0 ]; then echo "GATE FAILURE(S) above - not a pass"; exit 1; fi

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
trivy:  ## Run Trivy IaC security scan (replaces deprecated tfsec)
	@echo "$(GREEN)Running Trivy...$(NC)"
	trivy fs --scanners misconfig --severity HIGH,CRITICAL --exit-code 1 terraform/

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
install-hooks:  ## Install the pre-commit git hook (rewrites INSTALL_PYTHON after venv rebuild)
	@echo "$(GREEN)Installing pre-commit hook...$(NC)"
	@if [ -x .venv/bin/pre-commit ]; then .venv/bin/pre-commit install ; else pre-commit install ; fi

.PHONY: hooks-status
hooks-status:  ## PROVE the git hook is installed (measure it, never trust the comment)
	@echo "$(GREEN)Verifying .git/hooks/pre-commit is installed...$(NC)"
	@# Added 2026-12-11 (issue #215). Repo records contradict themselves on this, so make
	@# install state a MEASUREMENT. A control documented-but-not-installed is not a control.
	@if [ -x .git/hooks/pre-commit ] && grep -q "File generated by pre-commit" .git/hooks/pre-commit; then \
		echo "  OK: hook present, executable, pre-commit-generated (INSTALL_PYTHON: $$(grep -m1 INSTALL_PYTHON .git/hooks/pre-commit))" ; \
		grep -q tracked-secret-guard .pre-commit-config.yaml && echo "  OK: tracked-secret-guard wired into config" || { echo "  MISSING hook entry in config"; exit 1; } ; \
	else echo "  NOT installed - run 'make install-hooks'" ; exit 1 ; fi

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
