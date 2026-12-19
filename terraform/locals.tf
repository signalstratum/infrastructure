# Local values used across resources

locals {
  # Cloudflare
  cloudflare_account_id = var.cloudflare_account_id

  zones = {
    com = {
      name    = "signalstratum.com"
      zone_id = var.cloudflare_zone_id_com
    }
    io = {
      name    = "signalstratum.io"
      zone_id = var.cloudflare_zone_id_io
    }
  }

  # Signal Stratum site (repo signalstratum/site, namespace signalstratum on
  # the home cluster). Public traffic enters through the home cluster's
  # cloudflared tunnel, which is in this Cloudflare account.
  site = {
    preview_hostname = "preview.signalstratum.com"
    tunnel_cname     = "79e7271a-7edc-40e8-9a5c-6990ed3ca605.cfargotunnel.com"
  }

  # 1Password vault for Terraform-generated secrets. The cluster's 1Password
  # Operator reads items from it (and from ss-cluster).
  onepassword_tf_vault = "ss-tf-managed"

  # GitHub
  owner_login   = "JaredMichaelHawkins"
  owner_node_id = data.github_user.owner.node_id

  # Email routing
  email_destination = "signalstratum@gmail.com"
}
