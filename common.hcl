# Project-wide values, the same in every environment.
locals {
  project        = "espinoza" # used in names, e.g. rg-espinoza-dev-eus2
  location       = "eastus2"
  location_short = "eus2"

  # Every unit takes its module from this repo, pinned to a release. Changing
  # the version here is what upgrades the environments.
  modules_source  = "git::https://github.com/Espinoza1285ORG/terraform-azure-modules.git"
  modules_version = "v0.2.0"

  # GitHub Actions sign-in (OIDC). Azure trusts a job only if its token's
  # subject matches exactly. These repos use GitHub's immutable subject format,
  # which includes the owner and repo ID numbers (shown by
  # gh api repos/<owner>/<repo>/actions/oidc/customization/sub).
  github_oidc_issuer = "https://token.actions.githubusercontent.com"
  github_subject_prefixes = {
    python-demo-app = "repo:Espinoza1285ORG@367270133/python-demo-app@1490905652"
  }

  # State storage, created once by hand (see README, "Bootstrap").
  state_resource_group  = "rg-tfstate-eus2"
  state_storage_account = "sttfstate7quzmeus2"
}
