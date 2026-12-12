# -----------------------------------------------------------------------------
# outputs.tf — non-secret summary for humans and CI
#
# Nothing here exposes a credential. `terraform output` is safe to paste into a change
# ticket; `terraform show -json` is NOT (it renders the full state, tokens included).
# -----------------------------------------------------------------------------

output "backup_jobs" {
  description = "Created vzdump jobs: tenant -> storage / VM allowlist / schedule / GFS."
  value = {
    for k, job in proxmox_backup_job.tenant :
    k => {
      storage       = job.storage
      vm_ids        = job.vmid
      schedule      = job.schedule
      prune_backups = job.prune_backups
      node          = job.node
    }
  }
}

output "segregation_assertion" {
  description = "Echo of the tenant->namespace mapping for the Phase 5 verifier to cross-check."
  value       = { for k, v in local.tenants : k => v.namespace }
}
