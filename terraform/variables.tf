variable "project_name" {
  description = "Prefix for all resource names and labels."
  type        = string
  default     = "infra-platform"

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{1,30}$", var.project_name))
    error_message = "Use lowercase letters, digits and hyphens (2-31 chars)."
  }
}

# --- Server -----------------------------------------------------------------

variable "location" {
  description = "Hetzner location (nbg1, fsn1, hel1, ash, hil, sin)."
  type        = string
  default     = "nbg1"
}

variable "server_type" {
  description = "Hetzner server type. cx23 = 2 vCPU / 4 GB RAM / 40 GB disk."
  type        = string
  default     = "cx23"
}

variable "image" {
  description = "OS image. The Ansible roles target Ubuntu 24.04."
  type        = string
  default     = "ubuntu-24.04"
}

variable "enable_backups" {
  description = "Hetzner automatic daily backups (+20% of server price)."
  type        = bool
  default     = false
}

variable "protect_server" {
  description = "Enable delete/rebuild protection on the server."
  type        = bool
  default     = false
}

# --- Access -----------------------------------------------------------------

variable "admin_user" {
  description = "Non-root sudo user created by cloud-init; Ansible connects as this user."
  type        = string
  default     = "deploy"
}

variable "ssh_public_key" {
  description = "SSH public key as a string. Takes precedence over ssh_public_key_path."
  type        = string
  default     = ""
}

variable "ssh_public_key_path" {
  description = "Path to the SSH public key used for the admin user."
  type        = string
  default     = "~/.ssh/id_ed25519.pub"
}

variable "ssh_allowed_cidrs" {
  description = "Source CIDRs allowed to reach SSH. Narrow this to your own IP if you can."
  type        = list(string)
  default     = ["0.0.0.0/0", "::/0"]
}

# --- DNS --------------------------------------------------------------------

variable "domain" {
  description = "Apex domain managed in Cloudflare, e.g. example.com."
  type        = string
}

variable "cloudflare_zone_id" {
  description = "Cloudflare zone ID of the domain (Overview page, right column)."
  type        = string
}

variable "dns_names" {
  description = "Hostnames to point at the server. Use \"@\" for the apex."
  type        = list(string)
  default     = ["infra"]
}

variable "cloudflare_proxied" {
  description = "Route traffic through the Cloudflare proxy (orange cloud)."
  type        = bool
  default     = false
}
