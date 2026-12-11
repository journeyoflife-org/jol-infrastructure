#!/usr/bin/env bash
# =============================================================================
# check-tracked-secrets.sh — deterministic tracked-artifact secret guard
#
# SINGLE SOURCE OF TRUTH for the "a secret-bearing artifact must never be committed"
# control. Invoked from THREE places so local and CI can never drift:
#   - .pre-commit-config.yaml hook `tracked-secret-guard`  (fast local catch)
#   - Makefile target `check-secrets`                       (operator parity)
#   - infra-validate.yml job `secret-artifact-guard`        (CI enforcement point)
#
# WHY GIT-TRACKED, NOT THE WORKING TREE:
#   The control is about what gets COMMITTED. `ls`/`find` on the working tree produces
#   false findings for gitignored files that are never sent anywhere (a present-but-ignored
#   file is NOT a leak — fleet lesson 2026-12-07). This guard reads `git ls-files` (the
#   index) so it matches exactly the blobs that become a commit, and `--staged` narrows to
#   the set for THIS commit.
#
# SELF-TEST MANDATE (F-23 / repo convention): a checker that has never been observed to
# FAIL cannot be trusted with a gate. `--self-test` first proves the matcher flags a planted
# tfstate and spares a safe `.example`, THEN runs the real scan. If the self-test can fail,
# so can the gate.
# =============================================================================
set -euo pipefail

# File classes that must NEVER be tracked. `$` anchors keep *.example templates (which ship
# literal placeholders) OUT of scope; `.tfvars` matches only the real variable file, not
# `.tfvars.example`. A legitimate public cert that must be tracked under .pem/.key is handled
# by the --allow override below, not by weakening the default.
PATTERN='\.tfstate(\.|$)|\.tfvars$|\.enc$|\.key$|\.pem$|(^|/)id_rsa$|credentials\.tfrc\.json$'

MODE="tracked"          # tracked | staged
ALLOW=""                # optional newline-separated exact-path allowlist (file: or "" )
SELFTEST=0

usage() {
  cat <<'USAGE'
Usage: check-tracked-secrets.sh [--tracked|--staged] [--allow FILE] [--self-test]
  --tracked   scan the whole git index (default; matches CI)
  --staged    scan only files staged for this commit (git diff --cached --name-only)
  --allow     path to a text file of exact paths to exempt (one per line)
  --self-test prove the matcher works (red + green fixture) before the real scan
USAGE
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --tracked) MODE="tracked" ;;
    --staged)  MODE="staged" ;;
    --allow)   ALLOW="${2:?--allow needs a file}"; shift ;;
    --self-test) SELFTEST=1 ;;
    -h|--help) usage; exit 0 ;;
    *) usage; exit 2 ;;
  esac
  shift
done

# scan_list: read candidate paths on stdin, print the ones that are secret-bearing.
scan_list() {
  local allowed=""
  [[ -n "$ALLOW" && -f "$ALLOW" ]] && allowed="$(cat "$ALLOW")"
  local f
  while IFS= read -r f; do
    [[ -z "$f" ]] && continue
    if printf '%s\n' "$allowed" | grep -qxF "$f"; then continue; fi
    printf '%s\n' "$f" | grep -E "$PATTERN" || true
  done
}

# ---------------------------------------------------------------------------
# Self-test: the matcher MUST flag a planted tfstate and MUST spare safe names.
# ---------------------------------------------------------------------------
if [[ "$SELFTEST" -eq 1 ]]; then
  bad="$(printf '%s\n' 'terraform/terraform.tfstate' 'prod/override.tfvars' \
                   'keys/deploy.enc' 'certs/server.key' | scan_list)"
  if [[ "$bad" != "terraform/terraform.tfstate
prod/override.tfvars
keys/deploy.enc
certs/server.key" ]]; then
    echo "SELF-TEST FAIL: matcher did not flag all planted artifacts" >&2
    echo "got: $bad" >&2; exit 1
  fi
  safe="$(printf '%s\n' 'main.tf' 'vars.auto.tfvars.example' 'cert.pem.example' 'README.md' | scan_list)"
  if [[ -n "$safe" ]]; then
    echo "SELF-TEST FAIL: matcher flagged a safe file (over-broad): $safe" >&2; exit 1
  fi
  echo "self-test OK: planted artifacts flagged, safe names spared"
fi

# ---------------------------------------------------------------------------
# Real scan. Never silently pass on "not a git repo" — that would be a blind green.
# ---------------------------------------------------------------------------
git rev-parse --is-inside-work-tree >/dev/null 2>&1 \
  || { echo "ERROR: not inside a git work tree — cannot assess tracked files" >&2; exit 1; }

if [[ "$MODE" == "staged" ]]; then
  listing="$(git diff --cached --name-only)"
else
  listing="$(git ls-files)"
fi

matches="$(printf '%s\n' "$listing" | scan_list)"
if [[ -n "$matches" ]]; then
  echo "ERROR: SECRET-BEARING ARTIFACT(S) ARE GIT-TRACKED:" >&2
  # Intentional word-splitting: $matches holds one path per line; we want each printed
  # separately. Paths here are git ls-files output (no spaces expected); disable the lint
  # for this line only rather than change semantics.
  # shellcheck disable=SC2086
  printf '  %s\n' $matches >&2
  echo "Remediation: 'git rm --cached <file>' and confirm it is covered by .gitignore." >&2
  echo "If a file is a legitimately-public certificate, list it in a --allow file (auditable)." >&2
  exit 1
fi
echo "tracked-secret-guard OK: no .tfstate/.tfvars/.key/.pem/.enc blobs in ${MODE} set"
