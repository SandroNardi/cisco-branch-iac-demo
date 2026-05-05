output "branch_name" {
  value = local.branch.metadata.name
}

output "branch_display_name" {
  value = local.branch.metadata.display_name
}

output "vms" {
  value = {
    for svc_name, vm_mod in module.branch_vm :
    svc_name => {
      name = vm_mod.name
      ip   = vm_mod.ipv4_address
      vmid = vm_mod.vmid
    }
  }
}

output "inventory_path" {
  value = local_file.ansible_inventory.filename
}

# ============================================================
# Meraki outputs
# ============================================================

output "meraki_network_id" {
  value       = meraki_network.branch.id
  description = "The ID of the newly created Meraki network"
}

output "meraki_network_name" {
  value = meraki_network.branch.name
}

output "meraki_vlans" {
  value = {
    for k, v in meraki_appliance_vlan.vlan :
    k => {
      vlan_id      = v.vlan_id
      name         = v.name
      subnet       = v.subnet
      appliance_ip = v.appliance_ip
    }
  }
}

output "meraki_ssids_configured" {
  value = [
    for k, v in meraki_wireless_ssid.ssid : {
      number = v.number
      name   = v.name
    }
  ]
}

output "meraki_autovpn_enabled" {
  value = local.autovpn_enabled
}


output "mx_ports_configured" {
  value = {
    for k, v in meraki_appliance_port.port :
    k => {
      type          = v.type
      vlan          = v.vlan
      allowed_vlans = v.allowed_vlans
      enabled       = v.enabled
    }
  }
}
