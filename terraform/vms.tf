# ============================================================
# Branch VMs — one per enabled service in the branch YAML
# ============================================================

module "branch_vm" {
  for_each = local.vms
  source   = "./modules/branch_vms"

  vm_name        = each.value.name
  vmid           = each.value.vmid
  ip_address     = each.value.ip
  cidr_bits      = each.value.cidr_bits
  gateway        = each.value.gateway
  vlan_tag       = each.value.vlan_tag
  proxmox_node   = var.proxmox_node
  template_vmid  = var.proxmox_template_vmid
  ssh_public_key = var.ssh_public_key
  vm_user        = var.vm_default_user
  storage_pool   = local.branch.proxmox.storage
  bridge         = local.branch.proxmox.bridge

  tags = concat(
    ["branch", local.branch.metadata.name, "iac"],
    [each.key]
  )
}
