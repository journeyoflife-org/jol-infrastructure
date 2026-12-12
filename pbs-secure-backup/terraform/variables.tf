# -----------------------------------------------------------------------------
# variables.tf — inputs and secret handles
#
# SECRETS POLICY (AGENTS.md §0.1): every *sensitive* variable below must be supplied
# via TF_VAR_<NAME> environment variables or a vault-sourced terraform.tfvars that is
# git-ignored. NEVER commit a plaintext credential. Because PBS tokens end up in the
# PVE storage objects, they are persisted in Terraform STATE — which makes the encrypted,
# WORM-protected remote backend (see backend.tf) a hard compliance requirement, not an
# optional nicety (GDPR Art. 32, ISO 27001 A.8.24 crypto requirements for key material).
# -----------------------------------------------------------------------------

# ---- PVE control-plane connection ----
variable "pve_api_endpoint" {
  description = "PVE API endpoint of the hypervisor running the vzdump jobs (pve-prod-hv02)."
  type        = string
  default     = "https://10.60.60.21:8006/"
}

variable "pve_api_token" {
  description = "Scoped PVE API token 'user@realm!tokenid=secret'. Preferred over password."
  type        = string
  sensitive   = true
}

variable "pve_api_password" {
  description = "Optional root@pam (or user) password fallback. Leave unset to force token auth."
  type        = string
  sensitive   = true
  default     = null
}

variable "pve_tls_ca_cert" {
  description = "UNUSED with bpg/proxmox: the provider has no CA-cert argument (see providers.tf). Retained only so an operator's host-CA setup note is not lost; safe to delete."
  type        = string
  default     = null
}

# ---- PBS datastore / server facts (measured, not assumed) ----
variable "pbs_server" {
  description = "PBS host address. No .jol.lan DNS record exists for pbs01, so pin by IP."
  type        = string
  default     = "10.10.10.30"
}

variable "pbs_datastore" {
  description = "PBS datastore name that hosts the tenant namespaces (verified on the appliance)."
  type        = string
  default     = "pbs-store"
}

variable "pbs_tls_fingerprint" {
  description = "SHA256 TLS fingerprint of pbs01:8007, pinned on every storage stanza (no DNS pin)."
  type        = string
  default     = "4B:93:A9:7E:0B:9A:89:EE:1A:9F:64:2C:40:E1:8F:3A:4A:91:92:D4:29:ED:F5:A6:1B:1D:B3:26:E6:4C:54:92"
}

# ---- Per-tenant storage identities (names are NOT secrets; the tokens ARE) ----
variable "storage_names" {
  description = "PVE storage-id per tenant that maps to a PBS namespace on pbs01."
  type        = map(string)
  default = {
    jol = "pbs-jol"
    vv  = "pbs-vv"
    ca  = "pbs-ca"
  }
}

variable "tenant_userids" {
  description = "PBS backup user (created in Phase 1) per tenant, used for the storage auth."
  type        = map(string)
  default = {
    jol = "backup-jol@pbs"
    vv  = "backup-vv@pbs"
    ca  = "backup-ca@pbs"
  }
}

variable "tenant_tokens" {
  description = "Per-tenant PBS API token 'tokenid=secret' printed once by Phase 1. SENSITIVE -> lands in state."
  type        = map(string)
  sensitive   = true
}

# ---- GFS retention (identical across tenants; applied via vzdump prune_backups) ----
variable "gfs_prune_policy" {
  description = "PBS GFS retention as a map<string>, fed to each vzdump job's prune_backups (provider type is map(string), NOT a comma string). ONE pruner per namespace."
  type        = map(string)
  default = {
    keep_daily   = "7"
    keep_weekly  = "4"
    keep_monthly = "6"
  }
}
