# GitHub Resources
#
# Organization settings and repository configuration for signalstratum.

# =============================================================================
# DATA SOURCES
# =============================================================================

data "github_organization" "signalstratum" {
  name = "signalstratum"
}

# The organization owner, looked up by name. The provider authenticates as a
# GitHub App, and an App has no "current user" to ask for.
data "github_user" "owner" {
  username = local.owner_login
}

# =============================================================================
# ORGANIZATION SETTINGS
# =============================================================================

resource "github_actions_organization_permissions" "this" {
  allowed_actions      = "selected"
  enabled_repositories = "all"

  allowed_actions_config {
    github_owned_allowed = true
    patterns_allowed = [
      "1password/*",
      "bridgecrewio/*",
      "cloudflare/*",
      "hashicorp/*",
      "terraform-linters/*",
    ]
  }
}

# =============================================================================
# REPOSITORIES
# =============================================================================

module "repo_infrastructure" {
  source = "./modules/github-repository"

  name        = "infrastructure"
  description = "Infrastructure as Code for Signal Stratum"
  visibility  = "public"

  owner_bypass_node_id   = local.owner_node_id
  required_status_checks = ["Terraform"]
  topics                 = ["terraform", "infrastructure-as-code", "cloudflare", "github"]
}

module "repo_talos_clusters" {
  source = "./modules/github-repository"

  name        = "talos-clusters"
  description = "Talos Kubernetes clusters on Hetzner Cloud with Cloudflare zero-trust access"
  visibility  = "public"
  auto_init   = true

  owner_bypass_node_id   = local.owner_node_id
  required_status_checks = ["Terraform"]
  topics                 = ["kubernetes", "talos", "hetzner-cloud", "terraform"]
}

module "repo_site" {
  source = "./modules/github-repository"

  name        = "site"
  description = "Signal Stratum website"
  visibility  = "private"

  # Under the org's Free plan, GitHub refuses branch protection on private
  # repositories and ignores auto-merge. Both stay off until the repository
  # is public or the plan changes.
  enable_branch_protection = false
  allow_auto_merge         = false

  owner_bypass_node_id = local.owner_node_id
  topics               = ["blazor", "dotnet", "kubernetes", "skaffold"]
}

module "repo_devcontainer_features" {
  source = "./modules/github-repository"

  name        = "devcontainer-features"
  description = "Dev container Features shared by Signal Stratum projects"
  visibility  = "private"

  # Private under the Free plan: see repo_site.
  enable_branch_protection = false
  allow_auto_merge         = false

  owner_bypass_node_id = local.owner_node_id
  topics               = ["devcontainers", "skaffold", "pre-commit"]
}

module "repo_project_template" {
  source = "./modules/github-repository"

  name        = "project-template"
  description = "Working environment template for new repositories"
  visibility  = "private"
  is_template = true

  # Private under the Free plan: see repo_site.
  enable_branch_protection = false
  allow_auto_merge         = false

  owner_bypass_node_id = local.owner_node_id
  topics               = ["template", "devcontainers", "pre-commit"]
}
