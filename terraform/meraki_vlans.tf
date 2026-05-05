# ============================================================
# Create VLANs from branch YAML — only local (non-external) ones.
# External VLANs (e.g., HQ servers VLAN at 10.250.50.0/24) live
# outside the branch and are reached via AutoVPN.
# ============================================================

locals {
  # Filter out external VLANs — those are defined elsewhere (HQ)
  local_vlans = {
    for name, v in local.branch.network.vlans :
    name => v
    if !try(v.external, false)
  }
}

resource "meraki_appliance_vlan" "vlan" {
  for_each = local.local_vlans

  network_id   = meraki_network.branch.id
  vlan_id      = tostring(each.value.id)
  name         = title(each.key)
  subnet       = each.value.subnet
  appliance_ip = each.value.appliance_ip

  # Only set DNS servers for the corporate VLAN when configured as "custom"
  dns_nameservers = each.value.dns_mode == "custom" ? join("\n", each.value.dns_custom_servers) : null

  depends_on = [meraki_appliance_vlans_settings.enable_vlans]
}
