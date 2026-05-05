provider "proxmox" {
  endpoint  = var.proxmox_api_url
  api_token = "${var.proxmox_token_id}=${var.proxmox_token_secret}"
  insecure  = true

  ssh {
    agent    = false
    username = "root"
  }
}

provider "meraki" {
  api_key = var.meraki_api_key
}
