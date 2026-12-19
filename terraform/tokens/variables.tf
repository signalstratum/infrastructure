variable "cloudflare_account_id" {
  description = "Cloudflare account ID"
  type        = string
}

variable "token_expires_on" {
  description = "Expiry for all tokens (RFC 3339). Rotate before this date; see README.md."
  type        = string
  default     = "2027-12-19T00:00:00Z"
}
