# Cloudflare API tokens - separate root, applied ONLY by the owner, locally.
#
# CI never runs this root: creating tokens needs a token that can create tokens,
# which is account-admin in practice. See README.md for the run procedure.

terraform {
  required_version = ">= 1.14.0"

  required_providers {
    cloudflare = {
      source  = "cloudflare/cloudflare"
      version = "~> 5.15"
    }
    onepassword = {
      source  = "1Password/onepassword"
      version = "~> 3.0"
    }
  }

  # Same R2 bucket as the main root, separate state key.
  # Credentials via AWS_ACCESS_KEY_ID / AWS_SECRET_ACCESS_KEY / AWS_ENDPOINT_URL_S3.
  backend "s3" {
    bucket = "signalstratum-tfstate"
    key    = "infrastructure/tokens.tfstate"
    region = "auto"

    skip_credentials_validation = true
    skip_metadata_api_check     = true
    skip_region_validation      = true
    skip_requesting_account_id  = true
    skip_s3_checksum            = true
    use_path_style              = true
  }
}

provider "cloudflare" {
  # CLOUDFLARE_API_TOKEN: a short-lived bootstrap token with
  # "Account API Tokens: Edit" (+ Zone Read), created by the owner for the run
  # and deleted afterwards.
}

provider "onepassword" {
  # Desktop app authentication (OP_ACCOUNT, e.g. my.1password.com), so the
  # owner's own 1Password session writes the new tokens. Service accounts
  # cannot reach ss-infrastructure and ss-cluster together.
}
