# Project-wide values, the same in every environment.
locals {
  project        = "espinoza" # used in names, e.g. rg-espinoza-dev-eus2
  location       = "eastus2"
  location_short = "eus2"

  # Every unit takes its module from this repo, pinned to a release. Changing
  # the version here is what upgrades the environments.
  modules_source  = "git::https://github.com/Espinoza1285ORG/terraform-azure-modules.git"
  modules_version = "v0.0.1"

  # State storage, created once by hand (see README, "Bootstrap").
  state_resource_group  = "rg-tfstate-eus2"
  state_storage_account = "sttfstate7quzmeus2"
}
