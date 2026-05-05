# ============================================================
# Generate ansible-deployment/inventory/hosts.ini from branch data.
# Runs on every apply — does NOT depend on VM resources so it refreshes
# even on targeted operations.
# ============================================================

resource "local_file" "ansible_inventory" {
  filename = "${path.module}/../ansible-deployment/inventory/hosts.ini"
  content = templatefile(
    "${path.module}/templates/inventory.ini.tftpl",
    {
      branch_name = var.branch_name
      vm_user     = var.vm_default_user
      vms = {
        for svc_name, vm in local.vms :
        svc_name => {
          name = vm.name
          ip   = vm.ip
        }
      }
    }
  )
  file_permission = "0644"
}
