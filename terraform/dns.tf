locals {
  fqdns = {
    for name in var.dns_names : name => (name == "@" ? var.domain : "${name}.${var.domain}")
  }
}

resource "cloudflare_dns_record" "ipv4" {
  for_each = local.fqdns

  zone_id = var.cloudflare_zone_id
  name    = each.value
  type    = "A"
  content = hcloud_server.main.ipv4_address
  ttl     = var.cloudflare_proxied ? 1 : 300 # 1 = "auto", required when proxied
  proxied = var.cloudflare_proxied
  comment = "Managed by Terraform (${var.project_name})"
}

resource "cloudflare_dns_record" "ipv6" {
  for_each = local.fqdns

  zone_id = var.cloudflare_zone_id
  name    = each.value
  type    = "AAAA"
  content = hcloud_server.main.ipv6_address
  ttl     = var.cloudflare_proxied ? 1 : 300
  proxied = var.cloudflare_proxied
  comment = "Managed by Terraform (${var.project_name})"
}
