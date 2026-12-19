# Least-privilege Cloudflare API tokens that replace the shared "ss-com-token".
#
#   ci-infrastructure       GitHub Actions + local plans of ../ (the main root)
#   cert-manager-dns01      cert-manager DNS-01 (ClusterIssuer letsencrypt-production)
#   external-dns-toolchain  external-dns network/cloudflare-dns (tool-chain.io only)
#
# Token values are written to 1Password and are also stored in this root's state.

locals {
  zone_names = {
    com       = "signalstratum.com"
    io        = "signalstratum.io"
    toolchain = "tool-chain.io"
    jhdev     = "jaredhawkins.dev"
  }

  account_resource = jsonencode({ "com.cloudflare.api.account.${var.cloudflare_account_id}" = "*" })

  zone_resources = {
    for k, z in data.cloudflare_zone.this : k => "com.cloudflare.api.account.zone.${z.zone_id}"
  }

  # Permission-group API names (Cloudflare docs, "API token permissions",
  # "Permission-groups API name" column). Resolved to IDs below; any name that
  # does not resolve fails the plan with the list of unresolved names.
  permissions = {
    ci_zone = [
      "Zone Read",
      "DNS Write",
      "DNS Settings Write", # dashboard "DNS Settings: Edit" (DNSSEC); API name UNVERIFIED
      "Zone Settings Write",
      "SSL and Certificates Write",
      "Zone WAF Write",
      "Dynamic URL Redirects Write", # dashboard "Single Redirect: Edit"
      "Bot Management Write",
      "Email Routing Rules Write",
    ]
    ci_account = [
      "Access: Apps and Policies Write",
      "Access: Organizations, Identity Providers, and Groups Write",
      "Access: Service Tokens Write",
      "Zero Trust Write",
      "Cloudflare Tunnel Write",
      "Turnstile Write",
      "Email Routing Addresses Write",
    ]
    dns_only = [
      "Zone Read",
      "DNS Write",
    ]
  }

  # Some names exist at both account and zone scope; key each group by
  # "<name>|zone" or "<name>|account" so each policy gets the matching one.
  scoped_ids = {
    for g in data.cloudflare_account_api_token_permission_groups_list.all.result :
    "${g.name}|${contains(g.scopes, "com.cloudflare.api.account.zone") ? "zone" : "account"}" => g.id...
  }

  wanted = concat(
    [for n in distinct(concat(local.permissions.ci_zone, local.permissions.dns_only)) : "${n}|zone"],
    [for n in local.permissions.ci_account : "${n}|account"],
  )

  unresolved = [for k in local.wanted : k if !contains(keys(local.scoped_ids), k)]

  zone_groups = {
    for k in ["ci_zone", "dns_only"] : k => [
      for n in local.permissions[k] : { id = try(local.scoped_ids["${n}|zone"][0], "UNRESOLVED") }
    ]
  }
  account_groups = [
    for n in local.permissions.ci_account : { id = try(local.scoped_ids["${n}|account"][0], "UNRESOLVED") }
  ]
}

data "cloudflare_zone" "this" {
  for_each = local.zone_names
  filter   = { name = each.value }
}

data "cloudflare_account_api_token_permission_groups_list" "all" {
  account_id = var.cloudflare_account_id
}

resource "terraform_data" "permission_names_check" {
  input = local.unresolved

  lifecycle {
    precondition {
      condition     = length(local.unresolved) == 0
      error_message = "Unresolved permission-group names: ${join(", ", local.unresolved)}. Fix the names in main.tf."
    }
  }
}

# -----------------------------------------------------------------------------
# Tokens
# -----------------------------------------------------------------------------

resource "cloudflare_account_token" "ci_infrastructure" {
  account_id = var.cloudflare_account_id
  name       = "ci-infrastructure"
  expires_on = var.token_expires_on

  policies = [
    {
      effect            = "allow"
      permission_groups = local.zone_groups.ci_zone
      resources = jsonencode({
        (local.zone_resources.com) = "*"
        (local.zone_resources.io)  = "*"
      })
    },
    {
      effect            = "allow"
      permission_groups = local.account_groups
      resources         = local.account_resource
    },
  ]

  depends_on = [terraform_data.permission_names_check]
}

resource "cloudflare_account_token" "cert_manager" {
  account_id = var.cloudflare_account_id
  name       = "cert-manager-dns01"
  expires_on = var.token_expires_on

  policies = [
    {
      effect            = "allow"
      permission_groups = local.zone_groups.dns_only
      resources         = jsonencode({ for k, r in local.zone_resources : r => "*" })
    },
  ]

  depends_on = [terraform_data.permission_names_check]
}

resource "cloudflare_account_token" "external_dns" {
  account_id = var.cloudflare_account_id
  name       = "external-dns-toolchain"
  expires_on = var.token_expires_on

  policies = [
    {
      effect            = "allow"
      permission_groups = local.zone_groups.dns_only
      resources         = jsonencode({ (local.zone_resources.toolchain) = "*" })
    },
  ]

  depends_on = [terraform_data.permission_names_check]
}

# -----------------------------------------------------------------------------
# 1Password items (new items; consumers are switched over separately)
# -----------------------------------------------------------------------------

data "onepassword_vault" "infrastructure" {
  name = "ss-infrastructure"
}

data "onepassword_vault" "cluster" {
  name = "ss-cluster"
}

module "ci_token_item" {
  source = "../modules/onepassword-item"

  vault_id = data.onepassword_vault.infrastructure.uuid
  title    = "cloudflare-token-ci"
  url      = "https://dash.cloudflare.com/${var.cloudflare_account_id}/api-tokens"
  fields   = { credential = cloudflare_account_token.ci_infrastructure.value }
  tags     = ["terraform", "cloudflare", "api-token"]
}

module "cert_manager_token_item" {
  source = "../modules/onepassword-item"

  vault_id = data.onepassword_vault.cluster.uuid
  title    = "cloudflare-token-cert-manager"
  url      = "https://dash.cloudflare.com/${var.cloudflare_account_id}/api-tokens"
  fields   = { api-token = cloudflare_account_token.cert_manager.value }
  tags     = ["terraform", "cloudflare", "api-token"]
}

module "external_dns_token_item" {
  source = "../modules/onepassword-item"

  vault_id = data.onepassword_vault.cluster.uuid
  title    = "cloudflare-token-external-dns"
  url      = "https://dash.cloudflare.com/${var.cloudflare_account_id}/api-tokens"
  fields   = { zone-token = cloudflare_account_token.external_dns.value }
  tags     = ["terraform", "cloudflare", "api-token"]
}
