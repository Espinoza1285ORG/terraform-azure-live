# Recipe for a role assignment to a principal that isn't one of this repo's
# managed identities: the student, or this pipeline's own identity.
#
# Its object ID comes from a GitHub environment variable named in env.hcl
# (principal_env), so no object ID is written in this public repo.
# bootstrap/oidc-setup.sh sets the variables, and the Terragrunt workflows pass
# them to Terragrunt. The folder name picks the entry in env.hcl's role_assignments.
locals {
  common  = read_terragrunt_config(find_in_parent_folders("common.hcl")).locals
  env     = read_terragrunt_config(find_in_parent_folders("env.hcl")).locals
  env_dir = dirname(find_in_parent_folders("env.hcl"))

  key        = basename(get_terragrunt_dir())
  assignment = local.env.role_assignments[local.key]

  # Empty when the variable isn't set. The module then stops with a clear error,
  # because principal_id must be a GUID.
  principal_id = get_env(local.assignment.principal_env, "")
}

# Assignments on AKS or something inside it (requires_aks = true in env.hcl) can
# only exist while AKS does, so they follow the same "Deploy AKS" switch.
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
  principal_id         = local.principal_id
  principal_type       = local.assignment.principal_type
  description          = local.assignment.description
}
