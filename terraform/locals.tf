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

  # GitHub
  owner_login   = "JaredMichaelHawkins"
  owner_node_id = data.github_user.owner.node_id

  # Email routing
  email_destination = "signalstratum@gmail.com"
}
