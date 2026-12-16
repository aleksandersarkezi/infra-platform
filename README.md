# infra-platform

[![terraform](https://github.com/aleksandersarkezi/infra-platform/actions/workflows/terraform.yml/badge.svg)](https://github.com/aleksandersarkezi/infra-platform/actions/workflows/terraform.yml)
[![ansible](https://github.com/aleksandersarkezi/infra-platform/actions/workflows/ansible.yml/badge.svg)](https://github.com/aleksandersarkezi/infra-platform/actions/workflows/ansible.yml)

A production-style web server built entirely from code. **Terraform** creates a VPS on Hetzner Cloud, a firewall and Cloudflare DNS records. **Ansible** then hardens and configures it: SSH, users, automatic security updates, fail2ban, Docker and Caddy as an HTTPS reverse proxy.

One `terraform apply` plus one `ansible-playbook` takes you from nothing to a hardened server with HTTPS. Running the playbook again changes nothing, and CI checks that on every change.

This is the foundation layer of my DevOps portfolio. Monitoring and backups are planned as the next layers (see [Roadmap](#roadmap)).

## Architecture

```mermaid
flowchart LR
    dev([Developer]) -->|git push / PR| gh[GitHub Actions<br/>fmt · validate · tflint · test<br/>ansible-lint · converge]
    dev -->|terraform apply| tf[Terraform]
    dev -->|ansible-playbook| an[Ansible]

    tf -->|API| hz[(Hetzner Cloud)]
    tf -->|API| cf[(Cloudflare DNS)]
    tf -->|writes| inv[ansible/inventory/hosts.yml]
    inv --> an

    subgraph hz_box [Hetzner Cloud]
        fw[Cloud firewall<br/>22 · 80 · 443 tcp/udp · ICMP]
        subgraph vps [VPS · Ubuntu 24.04]
            ssh[sshd<br/>keys only · no root]
            f2b[fail2ban]
            uu[unattended-upgrades]
            subgraph docker [Docker]
                caddy[Caddy<br/>auto HTTPS]
                apps[apps / future monitoring]
            end
        end
    end

    an -->|SSH| ssh
    user([Visitor]) -->|infra.example.com| cf
    cf --> fw --> caddy
    caddy -->|proxy network| apps
```

**Flow:** Terraform creates the server with a minimal cloud-init (a sudo user with your SSH key, root login disabled) and writes the Ansible inventory. Ansible connects as that user and does everything else, so the configuration can be re-applied or changed at any time without rebuilding the server.

## What gets built

| Layer | Tool | Details |
|---|---|---|
| Server | Terraform `hcloud` | `cx23` (2 vCPU, 4 GB; `cpx22` or ARM `cax11` also work), Ubuntu 24.04, IPv4 + IPv6, optional backups and delete protection |
| Firewall | Terraform `hcloud` | Cloud firewall allowing only SSH (restrictable to your IP), HTTP, HTTPS, HTTP/3, ICMP |
| DNS | Terraform `cloudflare` v5 | A + AAAA records for every name in `dns_names`, optional Cloudflare proxy |
| Base OS | Ansible `common` | Packages, timezone, hostname, kernel sysctl hardening, swap file |
| Users | Ansible `users` | Declarative accounts with exclusive SSH keys, removal of retired accounts |
| SSH | Ansible `ssh_hardening` | Keys only, no root, `AllowUsers`, modern ciphers/KEX, weak DH moduli removed, config validated before restart |
| Updates | Ansible `unattended_upgrades` | Daily security updates, scheduled automatic reboot |
| Intrusion prevention | Ansible `fail2ban` | `sshd` jail (aggressive), `recidive` jail for repeat offenders, nftables |
| Containers | Ansible `docker` | Docker CE from the official repo, log rotation, `live-restore`, `no-new-privileges`, metrics endpoint, shared `proxy` network |
| Reverse proxy | Ansible `caddy` | Caddy in Docker, automatic Let's Encrypt, HTTP/3, security headers, graceful reloads |

## Design decisions

- **Cloud firewall instead of ufw.** Docker writes its own iptables rules and bypasses ufw, so a published container port would be public despite ufw. A firewall at the provider level sits in front of the VM and cannot be bypassed from inside.
- **Thin cloud-init, thick Ansible.** cloud-init runs once at first boot, while Ansible can run at any time. Keeping cloud-init to the minimum needed for Ansible to connect means everything else is changeable and testable.
- **Terraform writes the inventory.** No copy-pasting IP addresses: `terraform apply` generates `ansible/inventory/hosts.yml`.
- **Tokens only in environment variables.** Nothing secret lives in the repo or in `*.tfvars`. `.gitignore` excludes state, tfvars and the generated inventory.
- **One shared Docker network (`proxy`).** Any future stack (Grafana, an app) joins it and gets HTTPS by adding one entry to `caddy_sites`. No ports are published except Caddy's.
- **`docker` group is root-equivalent.** Only the admin user is added to it (`docker_users`); add others deliberately.
- **Lock-out protection.** The SSH role asserts that the admin user is in `AllowUsers` and validates `sshd -t` before restarting.

## Repository layout

```
terraform/
  versions.tf          providers, (optional) remote backend
  variables.tf         all inputs with validation
  main.tf              SSH key, firewall, server
  dns.tf               Cloudflare A/AAAA records
  inventory.tf         generates the Ansible inventory
  outputs.tf
  templates/           cloud-init, inventory
  tests/               terraform test with mocked providers
ansible/
  site.yml             the playbook
  group_vars/all.yml   all settings in one place
  roles/               common, users, ssh_hardening, unattended_upgrades,
                       fail2ban, docker, caddy
  tests/               inventory for the CI converge job
.github/workflows/     terraform.yml, ansible.yml
```

## Quick start

**Prerequisites:** Terraform ≥ 1.9, Ansible (Linux, macOS or WSL), an SSH key, a Hetzner Cloud project and a domain on Cloudflare.

1. **Tokens.** Create a Hetzner Cloud API token (read & write) and a Cloudflare API token with *Zone → DNS → Edit* for your zone.

   ```bash
   export HCLOUD_TOKEN=...
   export CLOUDFLARE_API_TOKEN=...
   ```

2. **Infrastructure.**

   ```bash
   cd terraform
   cp terraform.tfvars.example terraform.tfvars   # set domain, zone ID, dns_names
   terraform init
   terraform plan
   terraform apply
   ```

3. **Configuration.**

   ```bash
   cd ../ansible
   ansible-galaxy collection install -r requirements.yml
   ansible-playbook site.yml
   ansible-playbook site.yml --check --diff   # later: preview changes before applying
   ```

4. Open `https://infra.<your-domain>`: Caddy has already obtained a certificate.

5. **Tear down** when you are done: `terraform destroy`.

## CI

| Workflow | Runs on | Checks |
|---|---|---|
| `terraform` | PR and push to `main` | `fmt -check`, `validate`, `tflint`, `terraform test` (mocked providers, no cloud access needed) |
| `terraform` → plan | PR, once remote state is configured | `terraform plan`, posted as a PR comment (updated in place) |
| `ansible` | PR and push to `main` | `yamllint`, `ansible-lint --profile production`, `--syntax-check` |
| `ansible` → converge | after lint | Applies the whole playbook to the CI runner VM, runs it **again and fails if anything changed** (idempotence), then smoke-tests HTTPS, sshd and fail2ban |

The plan job needs a remote backend (otherwise every plan is "create everything"). To enable it: configure the `s3` backend in `versions.tf` (e.g. Hetzner Object Storage), add the secrets `HCLOUD_TOKEN`, `CLOUDFLARE_API_TOKEN`, `TF_STATE_ACCESS_KEY` and `TF_STATE_SECRET_KEY`, the variables `DOMAIN`, `CLOUDFLARE_ZONE_ID` and `SSH_PUBLIC_KEY`, and set `TF_PLAN_ENABLED=true`.

## Cost

| Item | Monthly |
|---|---|
| Hetzner `cx23` incl. IPv4 | about €6 + VAT (after the June 2026 price change) |
| Hetzner backups (optional) | +20% of server price |
| Cloudflare DNS | free |

Prices and availability change: Hetzner has at times paused new orders of the cost-optimized (CX/CAX) line. Check [hetzner.com/cloud](https://www.hetzner.com/cloud) and set `server_type` accordingly.

## Roadmap

- [ ] **Monitoring** (`roles/monitoring`): node_exporter, cAdvisor, Prometheus, Grafana, Loki, Alertmanager to Telegram/Discord. The Docker engine already exposes metrics on `127.0.0.1:9323`, and Grafana plugs in via `caddy_sites`.
- [ ] **Backup and restore** (`roles/backup`): restic to object storage on a schedule, plus a monthly automated restore test.
- [ ] Remote Terraform state, enabling `plan` on every PR.
- [ ] Deploy an application through the `proxy` network with a CI/CD pipeline.

## License

MIT
