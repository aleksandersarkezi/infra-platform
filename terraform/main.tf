locals {
  labels = {
    project    = var.project_name
    managed_by = "terraform"
  }

  ssh_public_key = trimspace(
    var.ssh_public_key != "" ? var.ssh_public_key : file(pathexpand(var.ssh_public_key_path))
  )
}

resource "hcloud_ssh_key" "admin" {
  name       = "${var.project_name}-admin"
  public_key = local.ssh_public_key
  labels     = local.labels
}

# Cloud firewall in front of the server: only SSH, HTTP(S) and ping get in.
# Docker publishes ports by editing iptables directly, which bypasses host
# firewalls like ufw. A provider-level firewall avoids that problem.
resource "hcloud_firewall" "main" {
  name   = "${var.project_name}-fw"
  labels = local.labels

  rule {
    description = "SSH"
    direction   = "in"
    protocol    = "tcp"
    port        = "22"
    source_ips  = var.ssh_allowed_cidrs
  }

  rule {
    description = "HTTP (ACME challenge + redirect to HTTPS)"
    direction   = "in"
    protocol    = "tcp"
    port        = "80"
    source_ips  = ["0.0.0.0/0", "::/0"]
  }

  rule {
    description = "HTTPS"
    direction   = "in"
    protocol    = "tcp"
    port        = "443"
    source_ips  = ["0.0.0.0/0", "::/0"]
  }

  rule {
    description = "HTTP/3 (QUIC)"
    direction   = "in"
    protocol    = "udp"
    port        = "443"
    source_ips  = ["0.0.0.0/0", "::/0"]
  }

  rule {
    description = "ICMP (ping, path MTU discovery)"
    direction   = "in"
    protocol    = "icmp"
    source_ips  = ["0.0.0.0/0", "::/0"]
  }
}

resource "hcloud_server" "main" {
  name         = "${var.project_name}-01"
  server_type  = var.server_type
  image        = var.image
  location     = var.location
  ssh_keys     = [hcloud_ssh_key.admin.id]
  firewall_ids = [hcloud_firewall.main.id]
  backups      = var.enable_backups
  labels       = local.labels

  delete_protection  = var.protect_server
  rebuild_protection = var.protect_server

  public_net {
    ipv4_enabled = true
    ipv6_enabled = true
  }

  # Minimal bootstrap: a sudo user with our key and Python for Ansible.
  # Everything else is configured by Ansible so it can be re-applied at any time.
  user_data = templatefile("${path.module}/templates/cloud-init.yaml.tftpl", {
    admin_user     = var.admin_user
    ssh_public_key = local.ssh_public_key
  })

  lifecycle {
    # Changing these would destroy and recreate the server.
    ignore_changes = [user_data, ssh_keys, image]
  }
}
