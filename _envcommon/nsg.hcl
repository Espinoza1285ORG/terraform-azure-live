# Recipe for one network security group (a subnet's firewall).
locals {
  common  = read_terragrunt_config(find_in_parent_folders("common.hcl")).locals
  env     = read_terragrunt_config(find_in_parent_folders("env.hcl")).locals
  env_dir = dirname(find_in_parent_folders("env.hcl"))

  # The unit's folder name picks its values from env.hcl.
  key = basename(get_terragrunt_dir())
}

terraform {
  source = "${local.common.modules_source}//modules/nsg?ref=${local.common.modules_version}"
}

dependency "resource_group" {
  config_path = "${local.env_dir}/resource-group"

  # Placeholders for planning before the real thing exists. Never used by apply.
  mock_outputs = {
    name     = "mock-rg"
    location = "eastus2"
  }
  mock_outputs_allowed_terraform_commands = ["init", "validate", "plan"]
}

inputs = {
  name                = "nsg-${local.key}-${local.common.project}-${local.env.environment}-${local.common.location_short}"
  resource_group_name = dependency.resource_group.outputs.name
  location            = dependency.resource_group.outputs.location

  # The module adds managed_by = "terraform" itself.
  tags = {
    project     = local.common.project
    environment = local.env.environment
  }
}
