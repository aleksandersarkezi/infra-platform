output "server_ipv4" {
  description = "Public IPv4 address."
  value       = hcloud_server.main.ipv4_address
}

output "server_ipv6" {
  description = "Public IPv6 address."
  value       = hcloud_server.main.ipv6_address
}

output "fqdns" {
  description = "Hostnames pointing at the server."
  value       = values(local.fqdns)
}

output "ssh_command" {
  description = "How to log in."
  value       = "ssh ${var.admin_user}@${hcloud_server.main.ipv4_address}"
}
