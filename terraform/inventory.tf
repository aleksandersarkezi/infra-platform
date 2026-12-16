# Hand-off from Terraform to Ansible: write an inventory with the new server.
resource "local_file" "ansible_inventory" {
  filename        = "${path.module}/../ansible/inventory/hosts.yml"
  file_permission = "0644"
  content = templatefile("${path.module}/templates/inventory.yml.tftpl", {
    host       = hcloud_server.main.name
    ipv4       = hcloud_server.main.ipv4_address
    admin_user = var.admin_user
    fqdns      = values(local.fqdns)
  })
}
