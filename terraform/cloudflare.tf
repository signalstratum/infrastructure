# Cloudflare Resources
#
# All Cloudflare configuration for signalstratum.com and signalstratum.io:
#   - Zone data sources (connectivity verification)
#   - Zero Trust WARP client settings (split tunnels, enrollment)
#   - Zero Trust Gateway (DNS filtering, logging)
#   - Zero Trust Access for the site preview host
#   - Zero Trust Access App Launcher (independent MFA enrollment)
#   - DNS records
#   - Email routing
#   - Turnstile and rate limiting for the site contact form
#   - Public site DNS, www redirect, bot protection
#   - DNSSEC
#   - Security settings (TLS, HTTPS)

# =============================================================================
# DATA SOURCES
# =============================================================================

data "cloudflare_zone" "com" {
  zone_id = local.zones.com.zone_id
}

data "cloudflare_zone" "io" {
  zone_id = local.zones.io.zone_id
}

# =============================================================================
# ZERO TRUST ACCESS - Enrollment & Identity
# =============================================================================
# Identity providers for WARP device enrollment, the App Launcher and the site preview
# Entra first. GitHub and email OTP also work, and do not depend on Entra.

resource "cloudflare_zero_trust_access_identity_provider" "email_otp" {
  account_id = local.cloudflare_account_id
  name       = "Email OTP"
  type       = "onetimepin"
  config     = {}
}

resource "cloudflare_zero_trust_access_identity_provider" "github" {
  count      = var.github_oauth_client_id != "" ? 1 : 0
  account_id = local.cloudflare_account_id
  name       = "GitHub"
  type       = "github"

  config = {
    client_id     = var.github_oauth_client_id
    client_secret = var.github_oauth_client_secret
  }
}

# Entra through SAML: no client secret, only a public certificate. The app on the
# Entra side is made by hand, like the AWS and Databricks ones.
# The certificate ends on 31 December 2029. Renew it before then.
resource "cloudflare_zero_trust_access_identity_provider" "entra" {
  account_id = local.cloudflare_account_id
  name       = "Entra"
  type       = "saml"

  config = {
    sso_target_url       = "https://login.microsoftonline.com/${local.entra_tenant_id}/saml2"
    issuer_url           = "https://sts.windows.net/${local.entra_tenant_id}/"
    idp_public_certs     = [file("${path.module}/entra-saml.pem")]
    email_attribute_name = "http://schemas.xmlsoap.org/ws/2005/05/identity/claims/emailaddress"
  }
}

resource "cloudflare_zero_trust_access_group" "allowed_users" {
  account_id = local.cloudflare_account_id
  name       = "Allowed Users - WARP Enrollment"

  include = [
    { email = { email = "jaredhawkins@tool-chain.io" } },
    { email_domain = { domain = "signalstratum.com" } },
    { email_domain = { domain = "signalstratum.io" } }
  ]
}

# Access group for GitHub org members (when GitHub IdP is configured)
resource "cloudflare_zero_trust_access_group" "github_org_members" {
  count = var.github_oauth_client_id != "" ? 1 : 0

  account_id = local.cloudflare_account_id
  name       = "GitHub - signalstratum org"

  include = [
    {
      github_organization = {
        name                 = "signalstratum"
        identity_provider_id = cloudflare_zero_trust_access_identity_provider.github[0].id
      }
    }
  ]
}

# WARP Device Enrollment - allows users to enroll devices via WARP client
resource "cloudflare_zero_trust_access_application" "warp_enrollment" {
  account_id = local.cloudflare_account_id
  name       = "Warp Login App" # Cloudflare's default name for WARP enrollment
  type       = "warp"

  session_duration = "720h" # 30 days

  # Allow the Entra, GitHub and Email OTP login methods
  allowed_idps = concat(
    [
      cloudflare_zero_trust_access_identity_provider.entra.id,
      cloudflare_zero_trust_access_identity_provider.email_otp.id,
    ],
    var.github_oauth_client_id != "" ? [cloudflare_zero_trust_access_identity_provider.github[0].id] : []
  )

  # Enrollment policy - who can enroll devices
  policies = [
    {
      name     = "Allow signalstratum users"
      decision = "allow"
      include = [
        { group = { id = cloudflare_zero_trust_access_group.allowed_users.id } }
      ]
    }
  ]
}

# =============================================================================
# ZERO TRUST ORGANIZATION
# =============================================================================
# Imported 2026-12-19. Independent MFA (Access-managed TOTP, biometrics or a
# security key, separate from the IdP) is turned on here and required per app.

resource "cloudflare_zero_trust_organization" "this" {
  account_id                  = local.cloudflare_account_id
  name                        = "toolchain.cloudflareaccess.com"
  auth_domain                 = "signalstratum.cloudflareaccess.com"
  allow_authenticate_via_warp = true
  warp_auth_session_duration  = "8h"
  is_ui_read_only             = false

  # Pinned to live values so the import changes nothing else.
  deny_unmatched_requests                     = false
  deny_unmatched_requests_exempted_zone_names = []

  mfa_config = {
    allowed_authenticators = ["totp", "biometrics", "security_key"]
    session_duration       = "24h"
  }
}

import {
  to = cloudflare_zero_trust_organization.this
  id = local.cloudflare_account_id
}

# =============================================================================
# ZERO TRUST ACCESS - App Launcher
# =============================================================================
# Users enroll their independent MFA authenticator in the App Launcher
# (signalstratum.cloudflareaccess.com > Account > MFA devices). Cloudflare leaves
# the launcher disabled until it has a policy, so an app that requires MFA sends
# a first-time user to a dead end. Same identity providers and allowed_users
# group as the site preview. No mfa_config here: the provider accepts it only on
# self_hosted, ssh, vnc, rdp and infrastructure applications.

resource "cloudflare_zero_trust_access_application" "app_launcher" {
  account_id = local.cloudflare_account_id
  type       = "app_launcher"

  session_duration = "24h"

  allowed_idps = concat(
    [
      cloudflare_zero_trust_access_identity_provider.entra.id,
      cloudflare_zero_trust_access_identity_provider.email_otp.id,
    ],
    var.github_oauth_client_id != "" ? [cloudflare_zero_trust_access_identity_provider.github[0].id] : []
  )

  policies = [
    {
      name     = "Allow signalstratum users"
      decision = "allow"
      include = [
        { group = { id = cloudflare_zero_trust_access_group.allowed_users.id } }
      ]
    }
  ]
}

# =============================================================================
# ZERO TRUST ACCESS - Site preview
# =============================================================================
# Keeps the staging build of the site behind Access. Same identity providers and
# allowed_users group as WARP enrollment, plus a service token for monitors and
# smoke tests (they send CF-Access-Client-Id / CF-Access-Client-Secret headers).

resource "cloudflare_zero_trust_access_service_token" "site_preview_monitor" {
  account_id = local.cloudflare_account_id
  name       = "Site preview - monitors and smoke tests"
  # duration defaults to 8760h (1 year); rotate with client_secret_version.
}

resource "cloudflare_zero_trust_access_application" "site_preview" {
  account_id = local.cloudflare_account_id
  name       = "Signal Stratum site - preview"
  type       = "self_hosted"
  domain     = local.site.preview_hostname

  destinations = [
    { type = "public", uri = local.site.preview_hostname }
  ]

  session_duration = "24h"

  # Independent MFA on top of the IdP login: first visit enrolls an
  # authenticator; re-prompted every 24h.
  mfa_config = {
    allowed_authenticators = ["totp", "biometrics", "security_key"]
    mfa_disabled           = false
    session_duration       = "24h"
  }

  allowed_idps = concat(
    [
      cloudflare_zero_trust_access_identity_provider.entra.id,
      cloudflare_zero_trust_access_identity_provider.email_otp.id,
    ],
    var.github_oauth_client_id != "" ? [cloudflare_zero_trust_access_identity_provider.github[0].id] : []
  )

  policies = [
    {
      name     = "Allow signalstratum users"
      decision = "allow"
      include = [
        { group = { id = cloudflare_zero_trust_access_group.allowed_users.id } }
      ]
    },
    {
      name     = "Service token - monitors and smoke tests"
      decision = "non_identity"
      include = [
        { service_token = { token_id = cloudflare_zero_trust_access_service_token.site_preview_monitor.id } }
      ]
    }
  ]
}

module "site_preview_service_token_secret" {
  source = "./modules/onepassword-item"

  vault_id = data.onepassword_vault.tf_managed.uuid
  title    = "site-preview-access"
  url      = "https://${local.site.preview_hostname}/"

  fields = {
    CF_ACCESS_CLIENT_ID     = cloudflare_zero_trust_access_service_token.site_preview_monitor.client_id
    CF_ACCESS_CLIENT_SECRET = cloudflare_zero_trust_access_service_token.site_preview_monitor.client_secret
  }

  tags = ["terraform", "cloudflare", "signalstratum-site"]
}

# =============================================================================
# ZERO TRUST TUNNEL - home cluster
# =============================================================================
# The only live tunnel. cloudflared on the home cluster runs it with a local
# config.yaml (ingress lives in home-lan). config_src must stay "cloudflare" to
# match the live tunnel: in provider 5.x changing it forces a REPLACEMENT, which
# would give the tunnel a new ID and break every CNAME that points at it. Do not
# edit this tunnel's configuration in the dashboard (it would override the
# local ingress). The tunnel secret is not managed here.

resource "cloudflare_zero_trust_tunnel_cloudflared" "home" {
  account_id = local.cloudflare_account_id
  name       = "tc-external-dns"
  config_src = "cloudflare"
}

import {
  to = cloudflare_zero_trust_tunnel_cloudflared.home
  id = "${local.cloudflare_account_id}/79e7271a-7edc-40e8-9a5c-6990ed3ca605"
}

resource "cloudflare_zero_trust_tunnel_cloudflared_virtual_network" "default" {
  account_id         = local.cloudflare_account_id
  name               = "lan"
  is_default_network = true
}

import {
  to = cloudflare_zero_trust_tunnel_cloudflared_virtual_network.default
  id = "${local.cloudflare_account_id}/699fce46-842e-43c7-b931-8c76c3259710"
}

# =============================================================================
# ZERO TRUST GATEWAY - DNS Location
# =============================================================================
# DNS location for Gateway filtering and logging
# Configure router to use these DNS servers for Zero Trust visibility

resource "cloudflare_zero_trust_dns_location" "home_lan" {
  account_id = local.cloudflare_account_id
  name       = "Home LAN - tool-chain.io"

  # Networks that will use this DNS location (for identification)
  # Note: Home IP is dynamic, so this uses DNS-over-HTTPS for identification
  networks = []

  # Enables ECS (EDNS Client Subnet) for better geo-routing
  ecs_support = false

  # Default location for WARP clients. Replaces the old hand-made "lan"
  # location, which is deleted after this applies.
  client_default = true
}

# =============================================================================
# ZERO TRUST DEVICE SETTINGS
# =============================================================================
# Default WARP client profile - configures split tunnel routing
# Uses "Include" mode - only specified CIDRs go through WARP, rest goes direct.

resource "cloudflare_zero_trust_device_default_profile" "warp_settings" {
  account_id = local.cloudflare_account_id

  # Split tunnel: Include mode - route only these CIDRs through WARP
  include = [
    # Hetzner Cloud - Virginia Talos cluster
    {
      address     = "10.0.0.0/16"
      description = "Hetzner Cloud private network - Virginia Talos cluster"
    },
    {
      address     = "10.244.0.0/16"
      description = "Kubernetes Pod CIDR - Virginia Talos cluster"
    },
    {
      address     = "10.96.0.0/12"
      description = "Kubernetes Service CIDR - Virginia Talos cluster"
    },
    # Home LAN - tool-chain.io
    {
      address     = "192.168.1.0/24"
      description = "Home LAN - tool-chain.io (k8s nodes, infrastructure)"
    }
  ]

  # WARP mode (full tunnel with Gateway)
  service_mode_v2 = {
    mode = "warp"
  }

  # Client behavior
  allowed_to_leave  = true
  allow_mode_switch = true
  allow_updates     = true
  auto_connect      = 0
  switch_locked     = false
  captive_portal    = 180
  tunnel_protocol   = "wireguard"
  support_url       = "https://signalstratum.com"
}

# =============================================================================
# DNS RECORDS
# =============================================================================

# DMARC records for email authentication
resource "cloudflare_dns_record" "com_dmarc" {
  zone_id = local.zones.com.zone_id
  name    = "_dmarc.${local.zones.com.name}"
  type    = "TXT"
  content = "v=DMARC1; p=quarantine; rua=mailto:dmarc@${local.zones.com.name}"
  ttl     = 3600
}

resource "cloudflare_dns_record" "io_dmarc" {
  zone_id = local.zones.io.zone_id
  name    = "_dmarc.${local.zones.io.name}"
  type    = "TXT"
  content = "v=DMARC1; p=quarantine; rua=mailto:dmarc@${local.zones.io.name}"
  ttl     = 3600
}

# Proves to Cloudflare that the domain is mine, for sign-in to the dashboard
# through Entra. That sign-in is managed in my private infrastructure repository.
resource "cloudflare_dns_record" "com_dashboard_sso" {
  zone_id = local.zones.com.zone_id
  name    = local.zones.com.name
  type    = "TXT"
  content = "cloudflare_dashboard_sso=736ae7abf90f648fa68f09bcd3e6e45c"
  ttl     = 3600
}

# CAA: only listed CAs may issue. Cloudflare adds CAA records for its own
# Universal SSL CAs automatically; Let's Encrypt is for cert-manager (DNS-01).
resource "cloudflare_dns_record" "caa" {
  for_each = local.zones

  zone_id = each.value.zone_id
  name    = each.value.name
  type    = "CAA"
  ttl     = 3600
  data = {
    flags = 0
    tag   = "issue"
    value = "letsencrypt.org"
  }
}

# Site preview host -> home cluster tunnel (ingress rule lives in home-lan)
resource "cloudflare_dns_record" "com_site_preview" {
  zone_id = local.zones.com.zone_id
  name    = local.site.preview_hostname
  type    = "CNAME"
  content = local.site.tunnel_cname
  proxied = true
  ttl     = 1 # automatic; required for proxied records
  comment = "Signal Stratum site preview - home cluster tunnel, behind Access"
}

# Public site: apex (CNAME flattening) and www -> home cluster tunnel. No Access
# app on these hosts. www is redirected to the apex by the rule below.
resource "cloudflare_dns_record" "com_site_apex" {
  zone_id = local.zones.com.zone_id
  name    = local.zones.com.name
  type    = "CNAME"
  content = local.site.tunnel_cname
  proxied = true
  ttl     = 1
  comment = "Signal Stratum site - home cluster tunnel (public)"
}

resource "cloudflare_dns_record" "com_site_www" {
  zone_id = local.zones.com.zone_id
  name    = "www.${local.zones.com.name}"
  type    = "CNAME"
  content = local.site.tunnel_cname
  proxied = true
  ttl     = 1
  comment = "Signal Stratum site - redirected to the apex at the edge"
}

# =============================================================================
# EMAIL ROUTING
# =============================================================================
# Forwards all emails to gmail. MX/SPF records auto-created by cloudflare_email_routing_dns.

resource "cloudflare_email_routing_address" "primary" {
  account_id = local.cloudflare_account_id
  email      = local.email_destination
}

# Owner's personal mailbox; destination for the jared@ rules below.
resource "cloudflare_email_routing_address" "owner" {
  account_id = local.cloudflare_account_id
  email      = local.email_owner
}

import {
  to = cloudflare_email_routing_address.owner
  id = "${local.cloudflare_account_id}/41f09ce75238409c95a2997599bec350"
}

# signalstratum.com
resource "cloudflare_email_routing_settings" "com" {
  zone_id = local.zones.com.zone_id
}

resource "cloudflare_email_routing_dns" "com" {
  zone_id    = local.zones.com.zone_id
  depends_on = [cloudflare_email_routing_settings.com]
}

resource "cloudflare_email_routing_catch_all" "com" {
  zone_id  = local.zones.com.zone_id
  enabled  = true
  name     = "Catch-all forward to ${local.email_destination}"
  matchers = [{ type = "all" }]
  actions  = [{ type = "forward", value = [local.email_destination] }]

  depends_on = [cloudflare_email_routing_dns.com, cloudflare_email_routing_address.primary]
}

# signalstratum.io
resource "cloudflare_email_routing_settings" "io" {
  zone_id = local.zones.io.zone_id
}

resource "cloudflare_email_routing_dns" "io" {
  zone_id    = local.zones.io.zone_id
  depends_on = [cloudflare_email_routing_settings.io]
}

# Literal rules created in the dashboard, now managed here. The .com ones go
# away with the Proton cutover.
resource "cloudflare_email_routing_rule" "com_jared" {
  zone_id  = local.zones.com.zone_id
  enabled  = true
  priority = 0
  matchers = [{ type = "literal", field = "to", value = "jared@${local.zones.com.name}" }]
  actions  = [{ type = "forward", value = [local.email_owner] }]

  depends_on = [cloudflare_email_routing_address.owner]
}

import {
  to = cloudflare_email_routing_rule.com_jared
  id = "${local.zones.com.zone_id}/be038295794b4e8d8987af3e1cdffc69"
}

resource "cloudflare_email_routing_rule" "com_finance" {
  zone_id  = local.zones.com.zone_id
  enabled  = true
  priority = 0
  matchers = [{ type = "literal", field = "to", value = "finance@${local.zones.com.name}" }]
  actions  = [{ type = "forward", value = [local.email_destination] }]
}

import {
  to = cloudflare_email_routing_rule.com_finance
  id = "${local.zones.com.zone_id}/2bb00f1c1e48455fafb85086cbf13822"
}

resource "cloudflare_email_routing_rule" "io_jared" {
  zone_id  = local.zones.io.zone_id
  enabled  = true
  priority = 0
  matchers = [{ type = "literal", field = "to", value = "jared@${local.zones.io.name}" }]
  actions  = [{ type = "forward", value = [local.email_owner] }]

  depends_on = [cloudflare_email_routing_address.owner]
}

import {
  to = cloudflare_email_routing_rule.io_jared
  id = "${local.zones.io.zone_id}/a62737e9356a498e87ca66745e945f5a"
}

resource "cloudflare_email_routing_catch_all" "io" {
  zone_id  = local.zones.io.zone_id
  enabled  = true
  name     = "Catch-all forward to ${local.email_destination}"
  matchers = [{ type = "all" }]
  actions  = [{ type = "forward", value = [local.email_destination] }]

  depends_on = [cloudflare_email_routing_dns.io, cloudflare_email_routing_address.primary]
}

# =============================================================================
# SITE CONTACT FORM - Turnstile and rate limiting
# =============================================================================
# The form on /contact posts to /contact/send, which verifies the Turnstile
# token server-side. The site reads both keys from Kubernetes Secret
# site-turnstile (namespace signalstratum), synced by the 1Password Operator from
# the item below (vault ss-tf-managed). The widget secret is also stored in Terraform state.

resource "cloudflare_turnstile_widget" "site_contact" {
  account_id = local.cloudflare_account_id
  name       = "signalstratum.com contact form"
  mode       = "managed"
  domains    = sort([local.zones.com.name, local.site.preview_hostname])
}

data "onepassword_vault" "tf_managed" {
  name = local.onepassword_tf_vault
}

module "site_turnstile_secret" {
  source = "./modules/onepassword-item"

  vault_id = data.onepassword_vault.tf_managed.uuid
  title    = "site-turnstile"
  url      = "https://dash.cloudflare.com/${local.cloudflare_account_id}/turnstile"

  # Field labels become the Secret's keys, which the site reads as env vars.
  fields = {
    Contact__Turnstile__SiteKey   = cloudflare_turnstile_widget.site_contact.sitekey
    Contact__Turnstile__SecretKey = cloudflare_turnstile_widget.site_contact.secret
  }

  tags = ["terraform", "cloudflare", "signalstratum-site"]
}

# Zone entry-point ruleset for WAF custom rules (Free plan: up to 5 rules, no
# regex). Applies to every host in the zone, preview included.
resource "cloudflare_ruleset" "com_waf_custom" {
  zone_id     = local.zones.com.zone_id
  name        = "default"
  description = "Zone WAF custom rules"
  kind        = "zone"
  phase       = "http_request_firewall_custom"

  rules = [
    {
      ref         = "block_probe_paths"
      description = "Block scanner probes for files and apps this site does not have"
      expression  = <<-EOT
        (starts_with(http.request.uri.path, "/.") and not starts_with(http.request.uri.path, "/.well-known/"))
        or ends_with(lower(http.request.uri.path), ".php")
        or starts_with(lower(http.request.uri.path), "/wp-")
        or starts_with(lower(http.request.uri.path), "/cgi-bin")
      EOT
      action      = "block"
      enabled     = true
    },
    {
      ref         = "allowed_methods"
      description = "Only GET, HEAD and POST"
      expression  = "not (http.request.method in {\"GET\" \"HEAD\" \"POST\"})"
      action      = "block"
      enabled     = true
    },
    {
      ref         = "contact_post_only"
      description = "The contact form endpoint only accepts POST"
      expression  = "(http.request.uri.path eq \"/contact/send\" and http.request.method ne \"POST\")"
      action      = "block"
      enabled     = true
    },
  ]
}

# Zone entry-point ruleset for the http_ratelimit phase (one per zone).
# Free plan: one rule, path field only, counted per IP per colo, 10 s period and
# 10 s mitigation timeout. Applies to every host in the zone, preview included.
resource "cloudflare_ruleset" "com_rate_limit" {
  zone_id     = local.zones.com.zone_id
  name        = "default"
  description = "Zone rate limiting rules"
  kind        = "zone"
  phase       = "http_ratelimit"

  rules = [
    {
      ref         = "site_contact_send"
      description = "Contact form submissions (/contact/send)"
      expression  = "(http.request.uri.path eq \"/contact/send\")"
      action      = "block"
      enabled     = true

      ratelimit = {
        characteristics     = ["cf.colo.id", "ip.src"]
        period              = 10
        requests_per_period = 3
        mitigation_timeout  = 10
      }
    }
  ]
}

# =============================================================================
# SITE PUBLIC LAUNCH - redirect and bot protection (signalstratum.com)
# =============================================================================

# Single Redirects entry point (one per zone): www -> apex, keeping path and query.
resource "cloudflare_ruleset" "com_redirects" {
  zone_id     = local.zones.com.zone_id
  name        = "default"
  description = "Zone single redirects"
  kind        = "zone"
  phase       = "http_request_dynamic_redirect"

  rules = [
    {
      ref         = "www_to_apex"
      description = "www.signalstratum.com -> signalstratum.com"
      expression  = "(http.host eq \"www.${local.zones.com.name}\")"
      action      = "redirect"
      enabled     = true

      action_parameters = {
        from_value = {
          status_code           = 301
          preserve_query_string = true
          target_url = {
            expression = "concat(\"https://${local.zones.com.name}\", http.request.uri.path)"
          }
        }
      }
    }
  ]
}

# Bot Fight Mode (Free). Its JavaScript detections are always on and cannot be
# skipped by WAF rules; they inject an inline bootstrap that needs a CSP nonce
# in the response header (Cloudflare copies the header's nonce).
# AI crawlers: training is disallowed (robots.txt plus an edge block for pure
# training crawlers once preference sync is on); AI search and AI assistants or
# agents are allowed. "block" for training would also block mixed-purpose
# crawlers that serve search.
resource "cloudflare_bot_management" "com" {
  zone_id                     = local.zones.com.zone_id
  fight_mode                  = true
  enable_js                   = true # the API rejects fight_mode without it (10400)
  ai_training                 = "disallow"
  aisearch                    = "disabled"
  ai_user                     = "disabled"
  bot_preference_sync_enabled = true
}

# =============================================================================
# SECURITY SETTINGS
# =============================================================================
# TLS and security configuration applied to both zones

# signalstratum.com
resource "cloudflare_zone_setting" "com_ssl" {
  zone_id    = local.zones.com.zone_id
  setting_id = "ssl"
  value      = "strict"
}

resource "cloudflare_zone_setting" "com_always_use_https" {
  zone_id    = local.zones.com.zone_id
  setting_id = "always_use_https"
  value      = "on"
}

resource "cloudflare_zone_setting" "com_min_tls_version" {
  zone_id    = local.zones.com.zone_id
  setting_id = "min_tls_version"
  value      = "1.2"
}

resource "cloudflare_zone_setting" "com_tls_1_3" {
  zone_id    = local.zones.com.zone_id
  setting_id = "tls_1_3"
  value      = "on"
}

resource "cloudflare_zone_setting" "com_automatic_https_rewrites" {
  zone_id    = local.zones.com.zone_id
  setting_id = "automatic_https_rewrites"
  value      = "on"
}

resource "cloudflare_zone_setting" "com_security_level" {
  zone_id    = local.zones.com.zone_id
  setting_id = "security_level"
  value      = "medium"
}

resource "cloudflare_zone_setting" "com_brotli" {
  zone_id    = local.zones.com.zone_id
  setting_id = "brotli"
  value      = "on"
}

# Launch hardening (signalstratum.com). Pins current values that matter for the
# site's CSP and caching, and turns off features that rewrite HTML.

# HSTS is set in one place, here at the edge (zone-wide); the app does not send
# it. No preload yet: it needs a 12-month max-age and is hard to undo. nosniff is
# left to the app's own headers to avoid duplicates.
resource "cloudflare_zone_setting" "com_security_header" {
  zone_id    = local.zones.com.zone_id
  setting_id = "security_header"
  value = {
    strict_transport_security = {
      enabled            = true
      max_age            = 15552000 # 180 days
      include_subdomains = true
      preload            = false
      nosniff            = false
    }
  }
}

# Rewrites mailto: links and injects a decoder script; breaks the CSP.
resource "cloudflare_zone_setting" "com_email_obfuscation" {
  zone_id    = local.zones.com.zone_id
  setting_id = "email_obfuscation"
  value      = "off"
}

# Rewrites script tags; breaks the CSP. Already off; pinned.
resource "cloudflare_zone_setting" "com_rocket_loader" {
  zone_id    = local.zones.com.zone_id
  setting_id = "rocket_loader"
  value      = "off"
}

# 0 = respect the origin's Cache-Control (long-lived for fingerprinted assets).
resource "cloudflare_zone_setting" "com_browser_cache_ttl" {
  zone_id    = local.zones.com.zone_id
  setting_id = "browser_cache_ttl"
  value      = 0
}

resource "cloudflare_zone_setting" "com_browser_check" {
  zone_id    = local.zones.com.zone_id
  setting_id = "browser_check"
  value      = "on"
}

resource "cloudflare_zone_setting" "com_http3" {
  zone_id    = local.zones.com.zone_id
  setting_id = "http3"
  value      = "on"
}

resource "cloudflare_zone_setting" "com_opportunistic_encryption" {
  zone_id    = local.zones.com.zone_id
  setting_id = "opportunistic_encryption"
  value      = "on"
}

# signalstratum.io
resource "cloudflare_zone_setting" "io_ssl" {
  zone_id    = local.zones.io.zone_id
  setting_id = "ssl"
  value      = "strict"
}

resource "cloudflare_zone_setting" "io_always_use_https" {
  zone_id    = local.zones.io.zone_id
  setting_id = "always_use_https"
  value      = "on"
}

resource "cloudflare_zone_setting" "io_min_tls_version" {
  zone_id    = local.zones.io.zone_id
  setting_id = "min_tls_version"
  value      = "1.2"
}

resource "cloudflare_zone_setting" "io_tls_1_3" {
  zone_id    = local.zones.io.zone_id
  setting_id = "tls_1_3"
  value      = "on"
}

resource "cloudflare_zone_setting" "io_automatic_https_rewrites" {
  zone_id    = local.zones.io.zone_id
  setting_id = "automatic_https_rewrites"
  value      = "on"
}

resource "cloudflare_zone_setting" "io_security_level" {
  zone_id    = local.zones.io.zone_id
  setting_id = "security_level"
  value      = "medium"
}

resource "cloudflare_zone_setting" "io_brotli" {
  zone_id    = local.zones.io.zone_id
  setting_id = "brotli"
  value      = "on"
}

# =============================================================================
# DNSSEC
# =============================================================================
# Both domains are registered with Cloudflare Registrar, which publishes the DS
# record automatically once DNSSEC is active.

resource "cloudflare_zone_dnssec" "com" {
  zone_id = local.zones.com.zone_id
  status  = "active"
}

resource "cloudflare_zone_dnssec" "io" {
  zone_id = local.zones.io.zone_id
  status  = "active"
}
