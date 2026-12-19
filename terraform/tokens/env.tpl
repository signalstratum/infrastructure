# For `op run --env-file=env.tpl -- terraform ...` in terraform/tokens/.
# CLOUDFLARE_API_TOKEN (bootstrap token) and OP_ACCOUNT are exported by hand;
# OP_SERVICE_ACCOUNT_TOKEN must NOT be set (the 1Password provider would use it).
AWS_ACCESS_KEY_ID=op://ss-infrastructure/r2/access-key-id
AWS_SECRET_ACCESS_KEY=op://ss-infrastructure/r2/secret-access-key
AWS_ENDPOINT_URL_S3=op://ss-infrastructure/r2/url
TF_VAR_cloudflare_account_id=op://ss-infrastructure/cloudflare/account-id
