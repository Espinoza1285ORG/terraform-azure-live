# Recipe for one user-assigned managed identity (an Azure identity with no
# password). The folder name must be listed in env.hcl's identities.
locals {
  common  = read_terragrunt_config(find_in_parent_folders("common.hcl")).locals
  env     = read_terragrunt_config(find_in_parent_folders("env.hcl")).locals
  env_dir = dirname(find_in_parent_folders("env.hcl"))

  # The unit's folder name is the identity's purpose, e.g. aks-kubelet.
  key = basename(get_terragrunt_dir())
  # Stops with a clear error if the folder is not listed in env.hcl.
  checked_key = contains(local.env.identities, local.key) ? local.key : file("ERROR: add ${local.key} to identities in env.hcl")

  # Optional: let a GitHub repo's jobs in one GitHub environment sign in as this
  # identity (env.hcl's github_trust). The subject must match the token exactly.
  trust = lookup(local.env.github_trust, local.key, null)
  federated_credentials = local.trust == null ? {} : {
    "github-${local.trust.repo}-${local.trust.environment}" = {
      issuer  = local.common.github_oidc_issuer
      subject = "${local.common.github_subject_prefixes[local.trust.repo]}:environment:${local.trust.environment}"
    }
  }
}

terraform {
  source = "${local.common.modules_source}//modules/managed-identity?ref=${local.common.modules_version}"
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
  name                  = "id-${local.checked_key}-${local.common.project}-${local.env.environment}-${local.common.location_short}"
  resource_group_name   = dependency.resource_group.outputs.name
  location              = dependency.resource_group.outputs.location
  federated_credentials = local.federated_credentials

  # The module adds managed_by = "terraform" itself.
  tags = {
    project     = local.common.project
    environment = local.env.environment
  }
}
