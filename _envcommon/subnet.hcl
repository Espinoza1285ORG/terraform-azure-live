# Recipe for one subnet.
locals {
  common  = read_terragrunt_config(find_in_parent_folders("common.hcl")).locals
  env     = read_terragrunt_config(find_in_parent_folders("env.hcl")).locals
  env_dir = dirname(find_in_parent_folders("env.hcl"))

  # The unit's folder name picks its values from env.hcl.
  key = basename(get_terragrunt_dir())
}

terraform {
  source = "${local.common.modules_source}//modules/subnet?ref=${local.common.modules_version}"
}

dependency "vnet" {
  config_path = "${local.env_dir}/network/vnet"

  # Placeholders for planning before the real thing exists. Never used by apply.
  mock_outputs = {
    name                = "mock-vnet"
    resource_group_name = "mock-rg"
    address_space       = [local.env.vnet_cidr]
  }
  mock_outputs_allowed_terraform_commands = ["init", "validate", "plan"]
}

inputs = {
  name                 = "snet-${local.key}-${local.common.project}-${local.env.environment}-${local.common.location_short}"
  resource_group_name  = dependency.vnet.outputs.resource_group_name
  virtual_network_name = dependency.vnet.outputs.name
  vnet_address_space   = dependency.vnet.outputs.address_space
  address_prefixes     = [local.env.subnets[local.key].cidr]
}
