# -----------------------------------------------------------------------------
# providers.tf — Terraform + bpg/proxmox provider configuration
#
# RUNS ON: the Ubuntu 26.04 WORKSTATION (terraform CLI), targeting PVE at
#          https://10.60.60.21:8006 (pve-prod-hv02).
#
# The bpg/proxmox provider is the maintained community provider for Proxmox VE 8/9.
# It talks to the PVE REST API. It does NOT manage PBS namespaces or PBS-side prune
# jobs — those are provisioned by Phase 1 / managed on the datastore — which is exactly
# why backup retention lives in the vzdump job (`prune_backups` below) and NOT in a
# second PBS prune job. The fleet invariant is: EXACTLY ONE pruner per namespace, or
# effective retention silently becomes the intersection of two policies.
# -----------------------------------------------------------------------------

terraform {
  # Pinned to the minor line the fleet validates against; never use an open ">= latest"
  # for infra that writes to production hypervisors (supply-chain / drift control,
  # ISO 27001 A.8.19, SOC 2 CC8.1 change control).
  required_version = ">= 1.6.0, < 2.0.0"

  required_providers {
    proxmox = {
      source  = "bpg/proxmox"
      version = "~> 0.60"
    }
  }
}

provider "proxmox" {
  # PVE API endpoint of the hypervisor that OWNS the guests and runs the vzdump jobs.
  endpoint = var.pve_api_endpoint # https://10.60.60.21:8006/

  # Authentication: prefer a scoped API token over root@pam password.
  #   The token must have VM.Backup / Datastore.Use on the affected guests.
  #   Prefer TF_VAR_* env injection or a vault-sourced file over tfvars (no plaintext
  #   credentials in a committed file — AGENTS.md §0.1).
  api_token = var.pve_api_token # "user@realm!tokenid=secret"  (takes precedence)
  # Fallback password auth is intentionally NOT configured here; leave username/password
  # unset so an accidental plaintext password cannot be committed.

  # TLS: this provider has NO CA-cert argument (verified against `terraform providers
  # schema -json`: valid args are api_headers, api_token, auth_ticket, csrf_prevention_token,
  # endpoint, insecure, min_tls, otp, password, random_vm_id_start/end, random_vm_ids,
  # tmp_dir, username). Enforce a TLS floor and NEVER disable verification — `insecure = true`
  # would defeat GDPR Art. 32 transport security. For a self-signed PVE cert, trust it via the
  # host CA store; PBS certificate pinning lives on the STORAGE object, not the provider.
  min_tls  = "1.2"
  insecure = false
}
