# Recipe for the environment's main resource group, shared by dev and prod.
locals {
  common = read_terragrunt_config(find_in_parent_folders("common.hcl")).locals
  env    = read_terragrunt_config(find_in_parent_folders("env.hcl")).locals
}

terraform {
  source = "${local.common.modules_source}//modules/resource-group?ref=${local.common.modules_version}"
}

inputs = {
  name     = "rg-${local.common.project}-${local.env.environment}-${local.common.location_short}"
  location = local.common.location

  # The module adds managed_by = "terraform" itself.
  tags = {
    project     = local.common.project
    environment = local.env.environment
  }
}
