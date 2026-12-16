# Offline unit tests: providers are mocked, no API tokens or money needed.
# Run with: terraform test

mock_provider "hcloud" {
  # Hetzner IDs are numeric; the default mock IDs are random strings.
  mock_resource "hcloud_firewall" {
    defaults = { id = "1001" }
  }

  mock_resource "hcloud_ssh_key" {
    defaults = { id = "2001" }
  }

  override_resource {
    target = hcloud_server.main
    values = {
      name         = "infra-platform-01"
      ipv4_address = "203.0.113.10"
      ipv6_address = "2001:db8::1"
    }
  }
}

mock_provider "cloudflare" {}
mock_provider "local" {}

variables {
  domain             = "example.com"
  cloudflare_zone_id = "0123456789abcdef0123456789abcdef"
  dns_names          = ["@", "infra"]
  ssh_public_key     = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAITestKeyOnlyForTerraformTests test@example"
}

run "firewall_only_opens_expected_ports" {
  command = plan

  assert {
    condition = toset([for r in hcloud_firewall.main.rule : "${r.protocol}/${coalesce(r.port, "-")}"]) == toset([
      "tcp/22", "tcp/80", "tcp/443", "udp/443", "icmp/-",
    ])
    error_message = "Firewall must expose only SSH, HTTP, HTTPS, HTTP/3 and ICMP."
  }
}

run "server_bootstraps_non_root_user" {
  command = plan

  assert {
    condition     = strcontains(hcloud_server.main.user_data, "name: deploy")
    error_message = "cloud-init must create the admin user."
  }

  assert {
    condition     = strcontains(hcloud_server.main.user_data, "disable_root: true")
    error_message = "cloud-init must disable root SSH login."
  }

  assert {
    condition     = hcloud_server.main.labels["managed_by"] == "terraform"
    error_message = "Resources must carry the managed_by label."
  }
}

run "dns_records_point_at_server" {
  command = apply

  assert {
    condition     = cloudflare_dns_record.ipv4["@"].name == "example.com"
    error_message = "Apex record must use the bare domain."
  }

  assert {
    condition     = cloudflare_dns_record.ipv4["infra"].content == "203.0.113.10"
    error_message = "A record must point at the server IPv4."
  }

  assert {
    condition     = cloudflare_dns_record.ipv6["infra"].content == "2001:db8::1"
    error_message = "AAAA record must point at the server IPv6."
  }

  assert {
    condition     = strcontains(local_file.ansible_inventory.content, "ansible_host: 203.0.113.10")
    error_message = "Generated Ansible inventory must contain the server IP."
  }
}

run "rejects_invalid_project_name" {
  command = plan

  variables {
    project_name = "Bad_Name"
  }

  expect_failures = [var.project_name]
}

run "rejects_invalid_ssh_cidr" {
  command = plan

  variables {
    ssh_allowed_cidrs = ["not-a-cidr"]
  }

  expect_failures = [var.ssh_allowed_cidrs]
}

run "rejects_root_as_admin_user" {
  command = plan

  variables {
    admin_user = "root"
  }

  expect_failures = [var.admin_user]
}
