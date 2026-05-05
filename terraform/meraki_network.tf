# ============================================================
# Create the branch network in Meraki
# ============================================================

resource "meraki_network" "branch" {
  organization_id = var.meraki_organization_id
  name            = local.branch.meraki.network_name
  product_types   = local.branch.meraki.product_types
  tags            = local.branch.meraki.network_tags
  time_zone       = local.branch.metadata.timezone
  notes           = "Branch ${local.branch.metadata.display_name} - managed by Terraform"
}

# Enable VLANs on the appliance (required before creating custom VLANs)
resource "meraki_appliance_vlans_settings" "enable_vlans" {
  network_id    = meraki_network.branch.id
  vlans_enabled = true

  depends_on = [meraki_network.branch]
}
