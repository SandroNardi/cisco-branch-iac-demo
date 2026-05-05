# ============================================================
# MX appliance port configuration
# Applies trunk/access settings to specified ports on the branch MX
# ============================================================

locals {
  # Build a map keyed by port number for for_each
  mx_ports_map = {
    for port in try(local.branch.mx_ports, []) :
    tostring(port.number) => port
  }
}

resource "meraki_appliance_port" "port" {
  for_each = local.mx_ports_map

  network_id            = meraki_network.branch.id
  port_id               = each.key
  enabled               = each.value.enabled
  type                  = each.value.type
  vlan                  = each.value.native_vlan
  allowed_vlans         = each.value.allowed_vlans
  drop_untagged_traffic = each.value.drop_untagged_traffic
  access_policy         = try(each.value.access_policy, null)

  depends_on = [
    meraki_appliance_vlan.vlan,
    meraki_network_device_claim.devices,
  ]
}
