# Recipe for one firewall rule. All rules here are inbound.
locals {
  common  = read_terragrunt_config(find_in_parent_folders("common.hcl")).locals
  env     = read_terragrunt_config(find_in_parent_folders("env.hcl")).locals
  env_dir = dirname(find_in_parent_folders("env.hcl"))

  # The unit's folder name picks its values from env.hcl.
  key  = basename(get_terragrunt_dir())
  rule = local.env.nsg_rules[local.key]
}

terraform {
  source = "${local.common.modules_source}//modules/nsg-rule?ref=${local.common.modules_version}"
}

dependency "nsg" {
  config_path = "${local.env_dir}/network/nsgs/${local.rule.nsg}"

  # Placeholders for planning before the real thing exists. Never used by apply.
  mock_outputs = {
    name                = "mock-nsg"
    resource_group_name = "mock-rg"
  }
  mock_outputs_allowed_terraform_commands = ["init", "validate", "plan"]
}

inputs = {
  name                         = local.key
  resource_group_name          = dependency.nsg.outputs.resource_group_name
  network_security_group_name  = dependency.nsg.outputs.name
  direction                    = "Inbound"
  priority                     = local.rule.priority
  access                       = local.rule.access
  protocol                     = local.rule.protocol
  description                  = local.rule.description
  destination_port_ranges      = local.rule.ports
  source_address_prefixes      = [local.rule.source]
  destination_address_prefixes = [local.rule.destination]
}
