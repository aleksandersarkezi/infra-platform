# infra-platform

[![terraform](https://github.com/aleksandersarkezi/infra-platform/actions/workflows/terraform.yml/badge.svg)](https://github.com/aleksandersarkezi/infra-platform/actions/workflows/terraform.yml)
[![ansible](https://github.com/aleksandersarkezi/infra-platform/actions/workflows/ansible.yml/badge.svg)](https://github.com/aleksandersarkezi/infra-platform/actions/workflows/ansible.yml)

A production-style web server built entirely from code. **Terraform** creates a VPS on Hetzner Cloud, a firewall and Cloudflare DNS records. **Ansible** then hardens and configures it: SSH, users, automatic security updates, fail2ban, Docker and Caddy as an HTTPS reverse proxy, plus a full **monitoring stack**: Prometheus, Grafana, Loki, Alertmanager and exporters, with provisioned dashboards and unit-tested alert rules.

One `terraform apply` plus one `ansible-playbook` is designed to take you from nothing to a hardened server with HTTPS. Running the playbook again changes nothing, and CI checks that on every change.

Ansible configures my own server, where the [sitecheck](https://github.com/aleksandersarkezi/sitecheck) service and [aleksandersarkezi.com](https://aleksandersarkezi.com) are monitored by this stack, with dashboards at [grafana.aleksandersarkezi.com](https://grafana.aleksandersarkezi.com) and alerts to Discord. That server existed before this repo, so Terraform did not create it: the Terraform code is tested in CI with mocked providers but has not provisioned a production server yet. Backups are the next layer (see [Roadmap](#roadmap)).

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
                apps[apps]
                mon[monitoring stack<br/>see below]
            end
        end
    end

    an -->|SSH| ssh
    user([Visitor]) -->|infra.example.com| cf
    cf --> fw --> caddy
    caddy -->|proxy network| apps
    caddy -->|grafana.example.com| mon
```

### Monitoring

```mermaid
flowchart LR
    subgraph host [Host]
        ne[node_exporter<br/>CPU · memory · disk · network]
        de[Docker engine<br/>metrics endpoint]
        jr[systemd journal<br/>sshd · fail2ban · docker]
        dl[container logs]
    end

    alloy[Grafana Alloy<br/>collector, host network]
    ne --> alloy
    de --> alloy
    jr --> alloy
    dl --> alloy

    alloy -->|remote write| prom[Prometheus<br/>15 days · 2 GB cap]
    alloy -->|push| loki[Loki<br/>60 days]

    cad[cAdvisor<br/>per-container metrics] --> prom
    bb[blackbox_exporter<br/>HTTP + TLS probes] --> prom
    app[application /metrics] --> prom

    prom -->|alert rules| am[Alertmanager] --> discord([Discord / Telegram])
    prom --> graf[Grafana<br/>provisioned dashboards]
    loki --> graf
    am --> graf
    graf --> caddy[Caddy, HTTPS] --> you([Browser])
```

Everything runs in Docker with memory limits. Only Caddy is reachable from the internet; Prometheus, Loki and Alertmanager listen on `127.0.0.1` (use an SSH tunnel), Grafana sits behind Caddy with a login.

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
| Metrics | Ansible `monitoring` | Prometheus, node_exporter, cAdvisor, Docker engine metrics, blackbox_exporter probes, scraping of app `/metrics` |
| Logs | Ansible `monitoring` | Grafana Alloy ships container logs and the systemd journal to Loki |
| Dashboards | Ansible `monitoring` | Grafana with provisioned datasources and four dashboards (host, containers, endpoints and alerts, logs) |
| Alerting | Ansible `monitoring` | 17 Prometheus alert rules with `promtool` unit tests, Alertmanager to Discord or Telegram, external heartbeat |

## Design decisions

- **Cloud firewall instead of ufw.** Docker writes its own iptables rules and bypasses ufw, so a published container port would be public despite ufw. A firewall at the provider level sits in front of the VM and cannot be bypassed from inside.
- **Thin cloud-init, thick Ansible.** cloud-init runs once at first boot, while Ansible can run at any time. Keeping cloud-init to the minimum needed for Ansible to connect means everything else is changeable and testable.
- **Terraform writes the inventory.** No copy-pasting IP addresses: `terraform apply` generates `ansible/inventory/hosts.yml`.
- **Tokens only in environment variables.** Nothing secret lives in the repo or in `*.tfvars`. `.gitignore` excludes state, tfvars and the generated inventory.
- **One shared Docker network (`proxy`).** Any future stack (Grafana, an app) joins it and gets HTTPS by adding one entry to `caddy_sites`. No ports are published except Caddy's.
- **`docker` group is root-equivalent.** Only the admin user is added to it (`docker_users`); add others deliberately.
- **Lock-out protection.** The SSH role asserts that the admin user is in `AllowUsers` and validates `sshd -t` before restarting.
- **Alloy as the only host-level collector.** Prometheus runs on an isolated Docker network and cannot reach services bound to the host's `127.0.0.1` (node_exporter, Docker engine metrics). Instead of opening ports, Alloy runs on the host network, scrapes them and pushes the samples to Prometheus via remote write. The same agent ships logs, so there is one collector instead of node scraping plus Promtail (which is end-of-life).
- **Alerts on symptoms and trends.** Besides thresholds ("disk 85% full") there is a `predict_linear` rule that fires a day *before* the disk fills, an alert for when host metrics stop arriving at all (otherwise a dead collector would look like silence), and certificate expiry alerts. Every rule is unit-tested with `promtool test rules` in CI.
- **Sized for a small server.** Each container has a memory limit and Go services get `GOMEMLIMIT`; cAdvisor collects only CPU, memory, network, disk I/O and OOM events; Prometheus keeps 15 days capped at 2 GB, Loki 60 days. On my 4 GB server the whole stack adds about 650 MB of used memory, a third of it Grafana.
- **A heartbeat for the monitoring itself.** Prometheus cannot report its own outage. An always-firing `Watchdog` alert pings an external check (e.g. Healthchecks.io) about every 5 minutes, and that service raises the alarm when the pings stop. It exists because of a real outage: after a reboot three containers stayed down for 12 days unnoticed.
- **Logs survive a root compromise.** Whoever gets root can delete the local Loki. Alloy can send a second copy to a Loki elsewhere (e.g. Grafana Cloud) with a write-only token. Retries to it are short, so an outage there doesn't hold back the local logs, and an alert fires when the copy fails.
- **Config reloads run inside the container.** `docker kill --signal=HUP` makes Docker treat a container as manually stopped, so `restart: unless-stopped` skips it after the next reboot. The handlers use `docker exec ... kill -HUP 1`, and CI checks the flag.
- **Status page stays external.** A status page on the same server goes down together with it, so public uptime checks run on an external service. blackbox_exporter covers the inside view (latency, HTTP status, certificate expiry) and feeds alerts.
- **Secrets never in the repo or the logs.** The Grafana admin password is generated on the server on the first run; the Discord webhook or Telegram token is read from an environment variable, written to a root-only file and mounted into Alertmanager (`*_file` options). Tasks that touch them use `no_log`.
- **Works next to an existing reverse proxy.** On a server where another stack already owns ports 80/443 (`monitoring_proxy_mode: external`), the role drops a `grafana.caddy` file into a directory that Caddy imports and reloads that Caddy gracefully, instead of starting a second proxy.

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
                       fail2ban, docker, caddy, monitoring
  roles/monitoring/
    templates/         compose file, Prometheus, Alertmanager, Loki, Alloy,
                       blackbox and Grafana provisioning
    files/prometheus/  alerts.yml + alerts.test.yml (promtool unit tests)
    files/dashboards/  Grafana dashboards (JSON)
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

5. **Monitoring (optional settings).** Grafana is exposed when `monitoring_grafana_domain` is set (add the name to `dns_names` too). Alerts go to Discord or Telegram:

   ```bash
   export MONITORING_DISCORD_WEBHOOK_URL=https://discord.com/api/webhooks/...
   ansible-playbook site.yml --tags monitoring \
     -e monitoring_grafana_domain=grafana.<your-domain> -e monitoring_alert_receiver=discord
   ```

   To be told when the monitoring itself is down, create a check on an external heartbeat service (period 10 minutes, grace 10 minutes) and also export its ping URL as `MONITORING_HEARTBEAT_URL`.

   For a copy of the logs off the host, set `monitoring_offsite_logs_url` and `monitoring_offsite_logs_user`, and export a token with the scope `logs:write` as `MONITORING_OFFSITE_LOGS_TOKEN` on the first run.

   The Grafana admin password is generated on the first run: `sudo cat /opt/monitoring/secrets/grafana_admin_password`. Prometheus and Alertmanager are not public: `ssh -L 9090:127.0.0.1:9090 -L 9093:127.0.0.1:9093 deploy@<server>`.

6. **Tear down** when you are done: `terraform destroy`.

## CI

| Workflow | Runs on | Checks |
|---|---|---|
| `terraform` | PR and push to `main` | `fmt -check`, `validate`, `tflint`, `terraform test` (mocked providers, no cloud access needed) |
| `terraform` → plan | PR, once remote state is configured | `terraform plan`, posted as a PR comment (updated in place) |
| `ansible` | PR and push to `main` | `yamllint`, `ansible-lint --profile production`, `--syntax-check` |
| `ansible` → alert rules | PR and push to `main` | `promtool check rules` and `promtool test rules` (alert unit tests), dashboard JSON checks |
| `ansible` → converge | after lint | Applies the whole playbook to the CI runner VM, runs it **again and fails if anything changed** (idempotence), then smoke-tests HTTPS, sshd, fail2ban and the monitoring stack: all Prometheus targets up, host metrics arriving through Alloy, logs in Loki, Grafana login, datasource health and dashboards |

The plan job needs a remote backend (otherwise every plan is "create everything"). To enable it: configure the `s3` backend in `versions.tf` (e.g. Hetzner Object Storage), add the secrets `HCLOUD_TOKEN`, `CLOUDFLARE_API_TOKEN`, `TF_STATE_ACCESS_KEY` and `TF_STATE_SECRET_KEY`, the variables `DOMAIN`, `CLOUDFLARE_ZONE_ID` and `SSH_PUBLIC_KEY`, and set `TF_PLAN_ENABLED=true`.

## Cost

| Item | Monthly |
|---|---|
| Hetzner `cx23` incl. IPv4 | about €6 + VAT (after the June 2026 price change) |
| Hetzner backups (optional) | +20% of server price |
| Cloudflare DNS | free |

Prices and availability change: Hetzner has at times paused new orders of the cost-optimized (CX/CAX) line. Check [hetzner.com/cloud](https://www.hetzner.com/cloud) and set `server_type` accordingly.

## Roadmap

- [x] **Monitoring** (`roles/monitoring`): Prometheus, Grafana, Loki, Alloy, Alertmanager, node_exporter, cAdvisor, blackbox_exporter.
- [ ] **Backup and restore** (`roles/backup`): restic to object storage on a schedule, plus a monthly automated restore test.
- [ ] Remote Terraform state, enabling `plan` on every PR.
- [ ] Deploy an application through the `proxy` network with a CI/CD pipeline.

## License

MIT
