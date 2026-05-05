# ============================================================
# Platform-wide variables (from .env as TF_VAR_*)
# ============================================================

variable "proxmox_api_url" {
  description = "Proxmox API endpoint"
  type        = string
}

variable "proxmox_token_id" {
  description = "Proxmox API token ID (e.g., terraform@pve!tf-token)"
  type        = string
}

variable "proxmox_token_secret" {
  description = "Proxmox API token secret"
  type        = string
  sensitive   = true
}

variable "proxmox_node" {
  description = "Proxmox node name to deploy VMs on"
  type        = string
  default     = "pve"
}

variable "proxmox_template_vmid" {
  description = "VMID of the Cloud-Init template to clone from"
  type        = number
  default     = 9001
}

variable "ssh_public_key" {
  description = "SSH public key injected into VMs via Cloud-Init"
  type        = string
}

variable "vm_default_user" {
  description = "Default login user created by Cloud-Init"
  type        = string
  default     = "controller"
}

# ============================================================
# Branch selection
# ============================================================

variable "branch_name" {
  description = "Branch to provision (must match a file in branches/<name>.yml)"
  type        = string
}

# ============================================================
# Meraki
# ============================================================

variable "meraki_api_key" {
  description = "Cisco Meraki dashboard API key"
  type        = string
  sensitive   = true
}

variable "meraki_organization_id" {
  description = "Meraki organization ID"
  type        = string
}
