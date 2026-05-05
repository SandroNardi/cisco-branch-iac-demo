# ============================================================
# Claim physical devices (MX + MR) into the branch network
# Only runs if serials are set in <branch>.secrets.yml
# ============================================================

locals {
  device_serials = compact([
    try(local.secrets.meraki.device_serials.mx, null),
    try(local.secrets.meraki.device_serials.mr, null),
  ])

  has_devices = length(local.device_serials) > 0
}

resource "meraki_network_device_claim" "devices" {
  count = local.has_devices ? 1 : 0

  network_id = meraki_network.branch.id
  serials    = local.device_serials

  depends_on = [
    meraki_appliance_vlan.vlan,
    meraki_wireless_ssid.ssid,
  ]
}
