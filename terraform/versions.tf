terraform {
  required_version = ">= 1.9"

  required_providers {
    hcloud = {
      source  = "hetznercloud/hcloud"
      version = "~> 1.71"
    }
    cloudflare = {
      source  = "cloudflare/cloudflare"
      version = "~> 5.30"
    }
    local = {
      source  = "hashicorp/local"
      version = "~> 2.9"
    }
  }

  # State is local by default. For team use / plan in CI, switch to a remote
  # backend, e.g. Hetzner Object Storage (S3-compatible):
  #
  # backend "s3" {
  #   bucket                      = "my-tfstate"
  #   key                         = "infra-platform/terraform.tfstate"
  #   region                      = "eu-central"
  #   endpoints                   = { s3 = "https://nbg1.your-objectstorage.com" }
  #   skip_credentials_validation = true
  #   skip_region_validation      = true
  #   skip_requesting_account_id  = true
  #   skip_metadata_api_check     = true
  #   use_path_style              = true
  #   use_lockfile                = true
  # }
}

# Credentials are read from the environment, never from files in this repo:
#   HCLOUD_TOKEN          - Hetzner Cloud API token (read/write)
#   CLOUDFLARE_API_TOKEN  - Cloudflare token with Zone.DNS:Edit on the zone
provider "hcloud" {}

provider "cloudflare" {}
