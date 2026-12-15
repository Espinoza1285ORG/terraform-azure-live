# Recipe for one route.
locals {
  common  = read_terragrunt_config(find_in_parent_folders("common.hcl")).locals
  env     = read_terragrunt_config(find_in_parent_folders("env.hcl")).locals
  env_dir = dirname(find_in_parent_folders("env.hcl"))

  # The unit's folder name picks its values from env.hcl.
  key = basename(get_terragrunt_dir())
}

terraform {
  source = "${local.common.modules_source}//modules/route?ref=${local.common.modules_version}"
}

dependency "route_table" {
  config_path = "${local.env_dir}/network/route-table"

  # Placeholders for planning before the real thing exists. Never used by apply.
  mock_outputs = {
    name                = "mock-rt"
    resource_group_name = "mock-rg"
  }
  mock_outputs_allowed_terraform_commands = ["init", "validate", "plan"]
}

inputs = {
  name                = local.key
  resource_group_name = dependency.route_table.outputs.resource_group_name
  route_table_name    = dependency.route_table.outputs.name
  address_prefix      = local.env.routes[local.key].cidr
  next_hop_type       = local.env.routes[local.key].next_hop
}
