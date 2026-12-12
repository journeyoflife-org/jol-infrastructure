#!/usr/bin/env bash
# =============================================================================
# Tool Version Checker
# Verifies the tools this platform actually runs, at the versions it actually needs.
#
# REWRITTEN 2026-11-01 (finding F-37). Two defects measured on this workstation:
#  1. the old script COMPARED NOTHING — `min_version` was captured and printed as "(min: X)" and
#     never used, so `make check-tools` answered "All required tools are installed!" over a trivy
#     0.52.2 that cannot scan this tree at all (measured: `trivy fs --scanners misconfig terraform/`
#     -> FATAL walk error rc=1, and `trivy fs --scanners misconfig .` -> rc=0 with
#     "Detected config files num=0", i.e. a green exit from a scan that parsed zero files — the same
#     "absent measurement presented as health" class as pbs01 gate 3 / F-5). A version floor that is
#     printed but not enforced is documentation wearing a gate.
#  2. it demanded the AWS stack (`aws`, `tfsec`, `kube-bench`) as MANDATORY on a platform that is
#     100% on-prem Proxmox (no AWS in use; `tfsec` is deprecated — the Makefile itself says trivy
#     replaces it). Measured: 5 "missing" tools, rc=2, every run — a gate that can never be green is
#     not a gate, it is noise that teaches the operator to skip it.
#
# Now: real `sort -V` comparison, a per-tool resolution that also looks in the repo `.venv/bin`
# (measured 2026-11-01: `command -v pre-commit` -> not found while `.venv/bin/pre-commit` exists and
# the git hook IS installed — reporting that as missing is a false red), and a mandatory set that
# matches what CI runs. AWS-era tools are reported as ADVISORY and never fail the check.
# =============================================================================
set -uo pipefail

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m'

ERRORS=0
ADVISORY_SKIPS=0

resolve() {  # print an executable path for a tool, or nothing
  local name="$1"
  if command -v "$name" &>/dev/null; then
    command -v "$name"
  elif [[ -x ".venv/bin/$name" ]]; then
    echo ".venv/bin/$name"
  fi
}

version_at_least() {  # $1 = floor, $2 = actual   (sort -V puts the smaller first)
  [[ "$(printf '%s\n%s\n' "$1" "$2" | sort -V | head -1)" == "$1" ]]
}

check_tool() {  # $1 name, $2 min version, $3 command that prints the version
  local name="$1" min="$2" cmd="$3" bin version
  bin="$(resolve "$name")"
  if [[ -z "$bin" ]]; then
    echo -e "${RED}❌ ${name}${NC}: NOT INSTALLED (required >= ${min})"
    ERRORS=$((ERRORS + 1))
    return
  fi
  # Run the version probe through the RESOLVED path: `check_tool pre-commit ... "pre-commit --version"`
  # must not evaluate the bare name off PATH when the tool was found in .venv/bin (measured: the first
  # version of this rewrite reported pre-commit as "version could not be READ" for exactly that reason
  # — a defect in my own gate, found by running it).
  version="$(eval "${cmd/#$name/$bin}" 2>/dev/null | grep -oE '[0-9]+\.[0-9]+(\.[0-9]+)?' | head -1)"
  if [[ -z "$version" ]]; then
    echo -e "${RED}❌ ${name}${NC}: found at $bin but its version could not be READ (required >= ${min})"
    echo -e "   UNVERIFIED — an unreadable version is NOT a pass (F-37 rule)"
    ERRORS=$((ERRORS + 1))
    return
  fi
  if version_at_least "$min" "$version"; then
    echo -e "${GREEN}✅ ${name}${NC}: ${version} (>= ${min})  [$bin]"
  else
    echo -e "${RED}❌ ${name}${NC}: ${version} is OLDER than the required ${min}  [$bin]"
    echo -e "   A tool too old to run the gate honestly is a MISSING tool, not a warning."
    ERRORS=$((ERRORS + 1))
  fi
}

advisory_tool() {  # reported, never counted — the AWS-era stack is not deployed (AGENTS.md §0.2)
  local name="$1" why="$2" bin
  bin="$(resolve "$name")"
  if [[ -n "$bin" ]]; then
    echo -e "${YELLOW}ℹ️  ${name}${NC}: present, ADVISORY only — ${why}"
  else
    echo -e "${YELLOW}ℹ️  ${name}${NC}: absent, and that is EXPECTED — ${why}"
    ADVISORY_SKIPS=$((ADVISORY_SKIPS + 1))
  fi
}

echo "🔧 Checking the tools this platform runs (mandatory)..."
echo ""

# --- what `make validate` / CI actually executes -----------------------------
# trivy floor: CI's trivy-action (v0.36.0, pinned by sha) installs the current upstream release;
# verified 2026-11-01 with `gh release list --repo aquasecurity/trivy --limit 1` -> v0.76.1
# (2026-10-21). The workstation snap is 0.52.2 and MEASURED UNABLE to scan this tree, so 0.76 is the
# floor at which this gate is expected to work; upgrade the snap before trusting `make trivy`.
check_tool "terraform"  "1.9.0" "terraform version | head -1"
check_tool "opa"        "0.60"  "opa version | head -1"
check_tool "checkov"    "3.0"   "checkov --version"
check_tool "trivy"      "0.76"  "trivy --version | head -2"
check_tool "helm"       "3.14"  "helm version --short"
check_tool "pre-commit" "3.5"   "pre-commit --version"
check_tool "jq"         "1.7"   "jq --version"
check_tool "yq"         "4.0"   "yq --version"
check_tool "shellcheck" "0.9"   "shellcheck --version | tr ' ' '\n' | grep -E '^[0-9]+\.[0-9]+' | head -1"
check_tool "yamllint"   "1.35"  "yamllint --version"
check_tool "ansible"    "2.16"  "ansible --version | head -1"
check_tool "kubectl"    "1.28"  "kubectl version --client 2>/dev/null | head -1"

echo ""
echo "AWS-era stack (this platform is 100% on-prem Proxmox — see AGENTS.md §0.2 and README.md):"
advisory_tool "aws"        "no AWS account is in use; the terraform/ AWS trees are frozen, never applied"
advisory_tool "tfsec"      "deprecated — replaced by trivy (see the trivy target in the Makefile)"
advisory_tool "kube-bench" "no managed Kubernetes cluster exists on this platform; k8s manifests are for the pilot VLAN"
advisory_tool "syft"       "image SBOM is produced in CI, not on the workstation"

# --- local gate armed? (repo-local serving-proof, not a binary) --------------
# This is a DIFFERENT kind of check from the version floors above: it asserts the
# pre-commit HOOK is actually installed, so a fresh clone where every local gate (secrets,
# record-stamps, changelog) is silently dead is caught by the SAME pre-flight the operator
# runs before 'make validate' — the serving-proof rule (90faadcb): a control asserted but
# never verified armed is UNATTESTED, not present. Context-gated so it can NEVER produce a
# false red (the F-37 lesson): a missing hook is only a failure where a hook is EXPECTED.
#   * CI runner    -> skipped: CI checkouts never run 'pre-commit install', and the
#                     non-bypassable enforcement is the infra-validate.yml jobs, not the
#                     local hook (d3a8a4b0: CI is the enforcement point).
#   * not a repo   -> skipped: no .git/hooks can exist by definition.
# The detailed diagnostic (INSTALL_PYTHON, config wiring) lives in `make hooks-status`;
# this is the coarse always-run assertion. Both test the SAME predicate.
check_local_hook() {
  if [[ "${CI:-}" == "true" ]]; then
    echo -e "${YELLOW}ℹ️  pre-commit hook${NC}: skipped on a CI runner — the gate is the CI job, not .git/hooks"
    return
  fi
  if ! git rev-parse --is-inside-work-tree >/dev/null 2>&1; then
    echo -e "${YELLOW}ℹ️  pre-commit hook${NC}: skipped (not inside a git work tree)"
    return
  fi
  if [[ -x .git/hooks/pre-commit ]] && grep -q 'File generated by pre-commit' .git/hooks/pre-commit 2>/dev/null; then
    echo -e "${GREEN}✅ pre-commit hook${NC}: installed and armed (.git/hooks/pre-commit)"
  else
    echo -e "${RED}❌ pre-commit hook${NC}: NOT INSTALLED — every local gate is dead"
    echo -e "   Run 'make install-hooks'. A documented-but-uninstalled control is not a control (F-23)."
    ERRORS=$((ERRORS + 1))
  fi
}
echo ""
echo "Local gate state (repo-local, workstation-only):"
check_local_hook

echo ""
if [ $ERRORS -gt 0 ]; then
  echo -e "${RED}❌ ${ERRORS} check(s) failed: a mandatory tool is missing/too-old/unreadable, or the local git hook is not installed.${NC}"
  echo "   Do not run 'make validate' and read a partial result as a pass (F-33/F-37)."
  exit 1
else
  echo -e "${GREEN}✅ All mandatory tools are present at or above their floors, and the local gate is armed.${NC}"
  echo "   ${ADVISORY_SKIPS} advisory AWS-era tool(s) absent — expected, not a failure."
fi
