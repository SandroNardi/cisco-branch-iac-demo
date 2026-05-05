# ============================================================
# Load the branch definition from YAML.
# ============================================================

locals {
  branch_file = "${path.module}/../branches/${var.branch_name}.yml"
  branch      = yamldecode(file(local.branch_file))

  secrets_file = "${path.module}/../branches/${var.branch_name}.secrets.yml"
  secrets      = try(yamldecode(file(local.secrets_file)), {})

  vmid_offsets = {
    dns_primary   = 0
    dns_secondary = 1
    radius        = 2
    intranet      = 3
  }

  vlan_by_name = local.branch.network.vlans

  vms = {
    for svc_name, svc in local.branch.services :
    svc_name => {
      name       = "${local.branch.metadata.name}-${replace(svc_name, "_", "-")}"
      vmid       = local.branch.proxmox.vmid_base + local.vmid_offsets[svc_name]
      ip         = svc.ip
      vlan_name  = svc.vlan
      vlan_data  = local.vlan_by_name[svc.vlan]
      gateway    = local.vlan_by_name[svc.vlan].appliance_ip
      cidr_bits  = tonumber(split("/", local.vlan_by_name[svc.vlan].subnet)[1])
      vlan_tag   = local.branch.proxmox.vlan_tag
    }
    if svc.enabled
  }
}
