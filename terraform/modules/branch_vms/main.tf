terraform {
  required_providers {
    proxmox = {
      source  = "bpg/proxmox"
      version = "~> 0.66"
    }
  }
}

resource "proxmox_virtual_environment_vm" "vm" {
  name        = var.vm_name
  vm_id       = var.vmid
  node_name   = var.proxmox_node
  tags        = var.tags

  clone {
    vm_id = var.template_vmid
    full  = true
  }

  cpu {
    cores = var.cpu_cores
    type  = "host"
  }

  memory {
    dedicated = var.memory_mb
  }

  disk {
    datastore_id = var.storage_pool
    interface    = "scsi0"
    size         = var.disk_gb
  }

  network_device {
    bridge  = var.bridge
    vlan_id = var.vlan_tag
    model   = "virtio"
  }

  initialization {
    datastore_id = var.storage_pool
    interface    = "ide2"

    ip_config {
      ipv4 {
        address = "${var.ip_address}/${var.cidr_bits}"
        gateway = var.gateway
      }
    }

    user_account {
      username = var.vm_user
      keys     = [var.ssh_public_key]
    }
  }

  agent {
    enabled = false
  }

  operating_system {
    type = "l26"
  }

  serial_device {}

  lifecycle {
    ignore_changes = [
      # Cloud-Init drive can differ after first boot
      initialization[0].user_account,
    ]
  }
}

output "name" {
  value = proxmox_virtual_environment_vm.vm.name
}

output "ipv4_address" {
  value = var.ip_address
}

output "vmid" {
  value = proxmox_virtual_environment_vm.vm.vm_id
}
