# ============================================================
# AutoVPN: attach this branch as a spoke to the HQ hub
# ============================================================

locals {
  autovpn_enabled = try(local.secrets.meraki.hub_network_id, null) != null && local.branch.auto_vpn.mode == "spoke"
}

resource "meraki_appliance_site_to_site_vpn" "spoke" {
  count = local.autovpn_enabled ? 1 : 0

  network_id = meraki_network.branch.id
  mode       = "spoke"

  hubs = [
    {
      hub_id            = local.secrets.meraki.hub_network_id
      use_default_route = false
    }
  ]

  subnets = [
    for cidr in local.branch.auto_vpn.subnets_to_advertise : {
      local_subnet = cidr
      use_vpn      = true
    }
  ]

  depends_on = [
    meraki_appliance_vlan.vlan,
    meraki_network_device_claim.devices,
  ]
}
