output "tokens" {
  description = "Token names, IDs and expiry (no values)"
  value = {
    for k, t in {
      ci_infrastructure = cloudflare_account_token.ci_infrastructure
      cert_manager      = cloudflare_account_token.cert_manager
      external_dns      = cloudflare_account_token.external_dns
    } : k => { name = t.name, id = t.id, expires_on = t.expires_on }
  }
}

output "onepassword_items" {
  description = "Where each token value was written"
  value = {
    ci_infrastructure = "op://ss-infrastructure/cloudflare-token-ci/credential"
    cert_manager      = "op://ss-cluster/cloudflare-token-cert-manager/api-token"
    external_dns      = "op://ss-cluster/cloudflare-token-external-dns/zone-token"
  }
}
