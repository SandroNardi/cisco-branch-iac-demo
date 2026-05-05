variable "vm_name" {
  type = string
}

variable "vmid" {
  type = number
}

variable "ip_address" {
  type        = string
  description = "IPv4 address"
}

variable "cidr_bits" {
  type        = number
  description = "Subnet CIDR bits (e.g., 24)"
}

variable "gateway" {
  type        = string
  description = "Default gateway IP"
}

variable "vlan_tag" {
  type        = number
  description = "VLAN tag for the primary network interface"
}

variable "proxmox_node" {
  type = string
}

variable "template_vmid" {
  type = number
}

variable "ssh_public_key" {
  type = string
}

variable "vm_user" {
  type    = string
  default = "controller"
}

variable "cpu_cores" {
  type    = number
  default = 2
}

variable "memory_mb" {
  type    = number
  default = 2048
}

variable "disk_gb" {
  type    = number
  default = 16
}

variable "storage_pool" {
  type    = string
  default = "local-lvm"
}

variable "bridge" {
  type    = string
  default = "vmbr0"
}

variable "tags" {
  type    = list(string)
  default = []
}
