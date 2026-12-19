# Recipe for a role assignment to a PERSON instead of a managed identity: the
# entry in env.hcl holds their Entra ID object ID (user_object_id).
# The folder name picks the entry in env.hcl's role_assignments.
locals {
  common  = read_terragrunt_config(find_in_parent_folders("common.hcl")).locals
  env     = read_terragrunt_config(find_in_parent_folders("env.hcl")).locals
  env_dir = dirname(find_in_parent_folders("env.hcl"))

  key        = basename(get_terragrunt_dir())
  assignment = local.env.role_assignments[local.key]
}

# Assignments on something inside AKS (requires_aks = true in env.hcl) can only
# exist while AKS does, so they follow the same "Deploy AKS" switch.
feature "deploy_aks" {
  default = false
}

exclude {
  if      = try(local.assignment.requires_aks, false) && !feature.deploy_aks.value
  actions = ["apply"]
}

terraform {
  source = "${local.common.modules_source}//modules/role-assignment?ref=${local.common.modules_version}"
}

# What the role applies to. Every unit used as a scope has an id output.
dependency "scope" {
  config_path = "${local.env_dir}/${local.assignment.scope}"

  mock_outputs = {
    id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/mock-rg/providers/Microsoft.Network/virtualNetworks/mock-vnet/subnets/mock-snet"
  }
  mock_outputs_allowed_terraform_commands = ["init", "validate", "plan"]
}

inputs = {
  scope                = dependency.scope.outputs.id
  role_definition_name = local.assignment.role
  principal_id         = local.assignment.user_object_id
  principal_type       = "User"
  description          = local.assignment.description
}
