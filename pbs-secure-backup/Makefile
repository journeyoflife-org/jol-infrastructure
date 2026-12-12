# =============================================================================
# Makefile — pbs-secure-backup scaffold
# init / plan / apply / verify (+ per-phase provisioning) targets.
# SOC 2 CC8.1: nothing is applied or attested without a reviewable gate first.
#
# RUNS ON: the Ubuntu 26.04 workstation (needs terraform, python3, mc) with a
#          network path to pbs01 (10.10.10.30), MinIO (:9000) and PVE (10.60.60.21).
# =============================================================================

.DEFAULT_GOAL := help
SHELL := /bin/bash
# -e aborts the whole .ONESHELL recipe on the first failing command; without it a
# mid-recipe error is swallowed and the target can exit 0 having done nothing (a dead
# branch that prints nothing reads as green — the fleet's recurring gate anti-pattern).
SHELLFLAGS := -euo pipefail -c
.ONESHELL:
.DELETE_ON_ERROR:

GREEN  := \033[0;32m
YELLOW := \033[1;33m
RED    := \033[0;31m
NC     := \033[0m

TF_DIR    := terraform
SCRIPTS   := scripts
STORE     ?= pbs-store
PBS_HOST  ?= 10.10.10.30
# apply is destructive-by-consequence (writes jobs to a live hypervisor): require an
# explicit acknowledgement so a stray `make apply` cannot fire. SOC 2 CC8.1 change control.
CONFIRM   ?= no

# ---------------------------------------------------------------------------
# Environment
# ---------------------------------------------------------------------------
.PHONY: venv
venv:  ## Create an isolated venv and install pinned deps
	@echo "$(GREEN)Creating venv...$(NC)"
	python3 -m venv .venv && source .venv/bin/activate && pip install -r requirements.txt

# ---------------------------------------------------------------------------
# Phase 1 / 2 provisioning (idempotent scripts, secrets via ENV not argv)
# ---------------------------------------------------------------------------
.PHONY: phase1
phase1:  ## Provision PBS namespaces/users/tokens/ACLs (needs PBS_ROOT_PASSWORD in env)
	@echo "$(GREEN)Phase 1: PBS identities...$(NC)"
	@test -n "$${PBS_ROOT_PASSWORD:-}" || { echo "$(RED)PBS_ROOT_PASSWORD not set$(NC)"; exit 2; }
	python3 $(SCRIPTS)/setup_pbs_identities.py --pbs-host $(PBS_HOST) --store $(STORE)

.PHONY: phase2
phase2:  ## Provision MinIO WORM bucket + service account (needs MINIO_* creds in env)
	@echo "$(GREEN)Phase 2: MinIO offsite...$(NC)"
	bash $(SCRIPTS)/setup_minio_s3.sh

# ---------------------------------------------------------------------------
# Terraform: init / validate / plan / apply / destroy
# ---------------------------------------------------------------------------
.PHONY: fmt
fmt:  ## Canonicalise Terraform formatting
	terraform fmt -recursive -diff $(TF_DIR)/

.PHONY: fmt-check
fmt-check:  ## FAIL on non-canonical Terraform formatting (CI gate)
	@echo "$(GREEN)Checking Terraform formatting...$(NC)"
	terraform fmt -recursive -check -diff $(TF_DIR)/

.PHONY: init
init:  ## terraform init against the REAL backend (never -backend=false)
	@echo "$(GREEN)Initializing Terraform...$(NC)"
	cd $(TF_DIR)
	# Backend init failure is FATAL: a `-backend=false` fallback would plan against EMPTY
	# state and report permanent false drift (every resource "N to add") — the fleet's
	# documented CI anti-pattern. Only a plan against authoritative state can attest anything.
	terraform init -input=false || { echo "$(RED)backend init failed — cannot proceed$(NC)"; exit 1; }

.PHONY: validate
validate:  ## Syntax/schema validation only (backend not needed; NOT a drift check)
	@echo "$(GREEN)Validating Terraform...$(NC)"
	cd $(TF_DIR)
	terraform init -backend=false -input=false >/dev/null || { echo "$(RED)init failed$(NC)"; exit 1; }
	terraform validate

.PHONY: plan
plan: init  ## Reviewable plan (real backend); writes NO changes
	@echo "$(GREEN)Planning...$(NC)"
	cd $(TF_DIR)
	terraform plan -input=false

.PHONY: apply
apply: init  ## Apply — REQUIRES CONFIRM=yes (writes vzdump jobs to live PVE)
	@echo "$(YELLOW)Applying...$(NC)"
	@test "$(CONFIRM)" = "yes" || { echo "$(RED)refusing to apply: set CONFIRM=yes after reviewing 'make plan'$(NC)"; exit 2; }
	cd $(TF_DIR)
	terraform apply -input=false
	@echo "$(GREEN)Apply complete. Run 'make verify' before declaring protected.$(NC)"

.PHONY: destroy
destroy: init  ## Remove only the Terraform-managed vzdump jobs (storage is out-of-band)
	@test "$(CONFIRM)" = "yes" || { echo "$(RED)refusing to destroy: set CONFIRM=yes$(NC)"; exit 2; }
	cd $(TF_DIR)
	terraform destroy -input=false

# ---------------------------------------------------------------------------
# Phase 5 verification — the do-not-trust gate (AGENTS.md §0.4)
# ---------------------------------------------------------------------------
.PHONY: verify
verify:  ## Read-only compliance audit; non-zero exit means NON-COMPLIANT
	@echo "$(GREEN)Phase 5: verifying segregation + immutability...$(NC)"
	@test -n "$${PBS_ROOT_PASSWORD:-}" || { echo "$(RED)PBS_ROOT_PASSWORD not set (tokens can't read /access/*)$(NC)"; exit 2; }
	python3 $(SCRIPTS)/verify_compliance.py --store $(STORE) --pbs-host $(PBS_HOST)

# ---------------------------------------------------------------------------
# Aggregate gate — exactly what CI runs so local and pipeline agree
# ---------------------------------------------------------------------------
.PHONY: gate
gate: fmt-check validate  ## Non-destructive pre-merge checks (no live credentials needed)
	@echo "$(GREEN)gate: fmt-check + validate PASSED (structural only)$(NC)"

.PHONY: help
help:  ## List targets
	@grep -hE '^[a-zA-Z0-9_-]+:.*?## .*$$' $(MAKEFILE_LIST) \
		| awk 'BEGIN {FS = ":.*?## "}; {printf "  $(GREEN)%-12s$(NC) %s\n", $$1, $$2}'
