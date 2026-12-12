# -----------------------------------------------------------------------------
# main.tf — per-tenant PVE backup (vzdump) jobs
#
# RUNS ON: the Ubuntu 26.04 WORKSTATION (terraform CLI) -> PVE 10.60.60.21.
#
# THREE JOBS, THREE TENANTS. Each job is scoped to one tenant's guests and writes to
# that tenant's PVE storage object (`pbs-jol` / `pbs-vv` / `pbs-ca`), each of which is
# bound to a SEPARATE PBS namespace created in Phase 1. This is the enforcement point of
# ISO 27001 A.8.13 (information segregation) — a church-tier backup can never land in a
# marketplace namespace, and vice versa.
#
# PREREQUISITE — PVE PBS storage objects are created OUT OF BAND (browser/GUI), NOT here:
#   A `proxmox` PBS storage stanza carries the tenant token as its password, and the
#   fleet rule is that secret-bearing objects are registered browser-to-browser so the
#   value never traverses stdout, plan JSON, or a shared transcript. Terraform would
#   write that secret into STATE and into `terraform plan` output. The storage ids below
#   therefore must already exist on pve-prod-hv02 (`pvesm status`). Verify presence with
#   the CLUSTER-level oracle `pvesh get /storage/pbs-jol` — NOT the node-scoped path,
#   which answers identically for nonexistent storages (measured fleet trap).
#
# RETENTION: GFS lives in `prune_backups` on the JOB. PVE injects `--ns <namespace>` into
#   every proxmox-backup-client call, so the prune is namespace-correct automatically.
#   DO NOT additionally create a PBS-side prune job on these namespaces — two pruners on
#   one namespace silently intersect (the fleet's documented retention defect).
# -----------------------------------------------------------------------------

locals {
  # Single source of truth for placement. VMID assignments MUST be re-read from
  # `qm list` before any apply (a guest added to a tenant must be added to the SAME
  # change, or it is born UNPROTECTED while the job still reads green).
  tenants = {
    jol = {
      job_id    = 1 # PVE vzdump job id (proxmox_backup_job.id is required)
      namespace = "ns-jol"
      storage   = var.storage_names["jol"]
      vm_ids    = ["301", "302", "303"] # church trio (provider wants list(string))
      schedule  = "01:00"               # daily at 01:00 (PVE vzdump cron form)
    }
    vv = {
      job_id    = 2
      namespace = "ns-vv"
      storage   = var.storage_names["vv"]
      vm_ids    = ["304", "305", "306"] # ViaVitae trio
      schedule  = "01:30"
    }
    ca = {
      job_id    = 3
      namespace = "ns-ca"
      storage   = var.storage_names["ca"]
      vm_ids    = ["307", "308", "309"] # Custos-Arcae trio
      schedule  = "02:00"
    }
  }
}

# Job 1/2/3 — one vzdump job per tenant, driven from the placement map above.
resource "proxmox_backup_job" "tenant" {
  for_each = local.tenants

  # PVE vzdump job id (schema-verified required). Stable per tenant for idempotent plans.
  id = each.value.job_id

  # Cluster-level vzdump jobs must name the node that owns the guests.
  node = "pve-prod-hv02"

  # Storage object that maps to this tenant's PBS namespace (created out of band).
  # Provider attribute is `storage` (schema-verified), NOT `datastore_id`.
  storage = each.value.storage

  # Explicit VMID allowlist -> guarantees no cross-tenant capture even if a guest is
  # moved between pools. Provider attribute is `vmid`, type list(string).
  vmid = each.value.vm_ids

  # Online snapshot mode: quiesces via the guest agent when present. NOTE (measured):
  # an agentless guest yields a CRASH-CONSISTENT archive silently — prove the agent is
  # running per guest, or accept and document crash-consistency for that VM.
  mode = "snapshot"

  # Daily schedule; repeat_missed catches up a run a powered-off host missed (GDPR 32(1)(c)).
  schedule      = each.value.schedule
  repeat_missed = true

  # GFS retention — the single pruner for this namespace (schema type map(string)).
  prune_backups = var.gfs_prune_policy

  enabled = true

  # Human-readable provenance so the Web UI shows which compliance ticket owns the job.
  comment = "Terraform-managed · tenant=${each.key} · ns=${each.value.namespace}"

  # SOC 2 CC7.1: alert a real mailbox when a scheduled run fails; a green-but-unwatched
  # job is how "the backup didn't run for 3 weeks" is discovered during an incident.
  mailto = ["ops@jol.lan"]

  # Notes template records the tenant into the snapshot itself, so an offsite
  # object is self-describing at restore time (chain-of-custody, ISO 22095).
  # The {{job}}/{{vmid}} tokens are PVE vzdump template placeholders; HCL interpolates
  # only `${...}`, so the double braces are written literally (no escaping).
  notes_template = "tenant=${each.key} job={{job}} vmid={{vmid}}"
}

# -----------------------------------------------------------------------------
# OPTIONAL / NOT APPLIED: reference shape for the PVE PBS storage stanza. Kept commented
# because registering it here puts a tenant token into state + plan output. If you MUST
# manage storage in Terraform, route the backend through the WORM-protected S3 bucket
# (backend.tf) and mark every token `sensitive`, then audit that no plan JSON is committed.
# -----------------------------------------------------------------------------
# resource "proxmox_virtual_environment_storage" "pbs_tenant" {
#   for_each   = local.tenants
#   storage_id = each.value.storage
#   type       = "pbs"
#   pbs {
#     datastore = var.pbs_datastore
#     server    = var.pbs_server
#     namespace = each.value.namespace          # travels out-of-band, NOT in the volid
#     username  = var.tenant_userids[each.key]  # backup-<tenant>@pbs!<tokenid>
#     password  = var.tenant_tokens[each.key]   # SENSITIVE -> state
#     fingerprint = var.pbs_tls_fingerprint     # pinned; pbs01 has no DNS record
#   }
# }
