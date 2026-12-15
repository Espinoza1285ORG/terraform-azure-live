# Recipe that attaches the route table to the subnet with the same folder name.
locals {
  common  = read_terragrunt_config(find_in_parent_folders("common.hcl")).locals
  env     = read_terragrunt_config(find_in_parent_folders("env.hcl")).locals
  env_dir = dirname(find_in_parent_folders("env.hcl"))

  # The unit's folder name picks its values from env.hcl.
  key = basename(get_terragrunt_dir())
}

terraform {
  source = "${local.common.modules_source}//modules/subnet-route-table-association?ref=${local.common.modules_version}"
}

dependency "subnet" {
  config_path = "${local.env_dir}/network/subnets/${local.key}"

  # Placeholders for planning before the real thing exists. Never used by apply.
  mock_outputs = {
    id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/mock-rg/providers/Microsoft.Network/virtualNetworks/mock-vnet/subnets/mock-snet"
  }
  mock_outputs_allowed_terraform_commands = ["init", "validate", "plan"]
}

dependency "route_table" {
  config_path = "${local.env_dir}/network/route-table"

  # Placeholders for planning before the real thing exists. Never used by apply.
  mock_outputs = {
    id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/mock-rg/providers/Microsoft.Network/routeTables/mock-rt"
  }
  mock_outputs_allowed_terraform_commands = ["init", "validate", "plan"]
}

# Both associations rewrite the same subnet, so run this one after the NSG's:
# at the same time, one could undo the other.
dependencies {
  paths = ["${local.env_dir}/network/nsg-associations/${local.key}"]
}

inputs = {
  subnet_id      = dependency.subnet.outputs.id
  route_table_id = dependency.route_table.outputs.id
}
