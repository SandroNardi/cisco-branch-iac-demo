# ============================================================
# Create wireless SSIDs (shells)
# Ansible day-2 playbooks will promote Corp SSIDs to 8021x-radius
# ============================================================

resource "meraki_wireless_ssid" "ssid" {
  for_each = {
    for ssid in local.branch.wireless.ssids :
    tostring(ssid.number) => ssid
  }

  network_id         = meraki_network.branch.id
  number             = each.key
  name               = each.value.name
  enabled            = each.value.enabled
  auth_mode          = each.value.auth_mode
  default_vlan_id    = each.value.vlan_id
  ip_assignment_mode = "Bridge mode"
  visible            = each.value.visible
  splash_page        = "None"
  use_vlan_tagging   = true

  depends_on = [meraki_appliance_vlan.vlan]
}
