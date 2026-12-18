# Recipe for a role assignment whose target is in ANOTHER environment, e.g. the
# prod app identity reading the dev registry to promote images.
#
# The normal recipe reads the target's ID from its Terragrunt state, but each
# environment's pipeline may only read its own state container. So here the
# target is written as a resource ID in env.hcl (scope_id), with
# {subscription_id} filled in from ARM_SUBSCRIPTION_ID at run time, which keeps
# the subscription ID out of the code. The target must already exist.
locals {
  common  = read_terragrunt_config(find_in_parent_folders("common.hcl")).locals
  env     = read_terragrunt_config(find_in_parent_folders("env.hcl")).locals
  env_dir = dirname(find_in_parent_folders("env.hcl"))

  key        = basename(get_terragrunt_dir())
  assignment = local.env.role_assignments[local.key]

  # The all-zero placeholder only lets validate run on a laptop without Azure
  # settings; Azure would reject it, so it can never create anything.
  subscription_id = get_env("ARM_SUBSCRIPTION_ID", "00000000-0000-0000-0000-000000000000")
}

terraform {
  source = "${local.common.modules_source}//modules/role-assignment?ref=${local.common.modules_version}"
}

# Who gets the role.
dependency "identity" {
  config_path = "${local.env_dir}/identities/${local.assignment.identity}"

  # Placeholders for planning before the real thing exists. Never used by apply.
  mock_outputs = {
    principal_id = "00000000-0000-0000-0000-000000000000"
  }
  mock_outputs_allowed_terraform_commands = ["init", "validate", "plan"]
}

inputs = {
  scope                = replace(local.assignment.scope_id, "{subscription_id}", local.subscription_id)
  role_definition_name = local.assignment.role
  principal_id         = dependency.identity.outputs.principal_id
  description          = local.assignment.description
}
