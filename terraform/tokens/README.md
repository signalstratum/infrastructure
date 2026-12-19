# Cloudflare API tokens

Separate Terraform root for least-privilege Cloudflare API tokens. **Only the owner applies it, locally.** CI never runs it.

| Token | Used by | Scope |
|---|---|---|
| `ci-infrastructure` | GitHub Actions and local plans of `../` | **signalstratum.com, signalstratum.io:** Zone Read, DNS, Zone DNS Settings, Zone Settings, SSL and Certificates, Zone WAF, Single Redirect, Bot Management, Email Routing Rules. **Account:** Access (apps/policies, IdPs/groups, service tokens), Zero Trust, Cloudflare Tunnel, Turnstile, Email Routing Addresses |
| `cert-manager-dns01` | cert-manager DNS-01 | Zone Read and DNS Write on the four issuer zones |
| `external-dns-toolchain` | external-dns `network/cloudflare-dns` | Zone Read and DNS Write on tool-chain.io |

These replace the shared `ss-com-token`. All three expire on `var.token_expires_on`.

## Run

1. In the dashboard, create a **bootstrap** token:
   - permissions: **Account API Tokens: Edit** plus **Zone: Read** (all zones);
   - expiry: 1 day.
2. From `terraform/tokens/`:

   ```bash
   unset OP_SERVICE_ACCOUNT_TOKEN
   export OP_ACCOUNT=my.1password.com
   export CLOUDFLARE_API_TOKEN='<bootstrap token>'
   op run --env-file=env.tpl -- terraform init
   op run --env-file=env.tpl -- terraform plan -out=tfplan
   op run --env-file=env.tpl -- terraform apply tfplan
   ```

3. Delete the bootstrap token.

## Switch consumers over (after apply)

1. **CI:** `CLOUDFLARE_API_TOKEN` in `.github/workflows/terraform.yml` and `.env.tpl` points at `op://ss-infrastructure/cloudflare-token-ci/credential` (done in the PR that added this root).
2. **cert-manager (home-lan):** point the ClusterIssuer's secret at item `ss-cluster/cloudflare-token-cert-manager`, key `api-token`. Watch the next renewal.
3. **external-dns (home-lan):** point `network/cloudflare-dns` at item `ss-cluster/cloudflare-token-external-dns`, key `zone-token`. Check its logs.
4. **Revoke `ss-com-token`** last, once all three work.

## Rotate

Change `token_expires_on`, or taint a token, then apply. Consumers pick up the new value from 1Password through the Operator, or on the next CI run.
