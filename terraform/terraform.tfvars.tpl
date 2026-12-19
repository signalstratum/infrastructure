# Terraform Variables
# Injected from 1Password via: op inject -i terraform.tfvars.tpl -o terraform.tfvars

cloudflare_account_id  = "{{ op://ss-infrastructure/cloudflare/account-id }}"
cloudflare_zone_id_com = "{{ op://ss-infrastructure/cloudflare/com-zone-id }}"
cloudflare_zone_id_io  = "{{ op://ss-infrastructure/cloudflare/io-zone-id }}"
# GitHub OAuth App (for Cloudflare Zero Trust)
github_oauth_client_id     = "{{ op://ss-infrastructure/github/oauth-client-id }}"
github_oauth_client_secret = "{{ op://ss-infrastructure/github/oauth-client-secret }}"

