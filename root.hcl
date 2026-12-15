# Shared by EVERY unit: tool versions, where state is stored, and the Azure
# provider. A "unit" is one folder with a terragrunt.hcl and its own state file.

terraform_version_constraint  = "~> 1.17"
terragrunt_version_constraint = "~> 1.2"

locals {
  # find_in_parent_folders searches upwards from the UNIT's folder, so a unit
  # under dev/ finds dev/env.hcl and a unit under prod/ finds prod/env.hcl.
  common = read_terragrunt_config(find_in_parent_folders("common.hcl")).locals
  env    = read_terragrunt_config(find_in_parent_folders("env.hcl")).locals
}

# Writes backend.tf: one container per environment, one state file per unit,
# e.g. container tfstate-dev, key dev/resource-group/terraform.tfstate.
remote_state {
  backend = "azurerm"

  generate = {
    path      = "backend.tf"
    if_exists = "overwrite_terragrunt"
  }

  config = {
    resource_group_name  = local.common.state_resource_group
    storage_account_name = local.common.state_storage_account
    container_name       = "tfstate-${local.env.environment}"
    key                  = "${path_relative_to_include()}/terraform.tfstate"
    use_azuread_auth     = true # Entra ID login; the account's keys are disabled
  }
}

# Writes provider.tf. The subscription ID is deliberately not in the code: it
# comes from the ARM_SUBSCRIPTION_ID environment variable.
generate "provider" {
  path      = "provider.tf"
  if_exists = "overwrite_terragrunt"
  contents  = <<-PROVIDER
    provider "azurerm" {
      features {}

      # Use Entra ID for storage data, because access keys are disabled.
      storage_use_azuread = true

      # Register exactly the Azure services this project uses, nothing else.
      resource_provider_registrations = "none"
      resource_providers_to_register = [
        "Microsoft.Compute",
        "Microsoft.ContainerRegistry",
        "Microsoft.ContainerService",
        "Microsoft.ManagedIdentity",
        "Microsoft.Network",
        "Microsoft.Storage",
      ]
    }
  PROVIDER
}

# Azure refuses some changes while another change to the same network is still
# running. Units run in parallel, so wait and try again instead of failing.
errors {
  retry "azure_network_busy" {
    retryable_errors   = ["(?s).*AnotherOperationInProgress.*", "(?s).*RetryableError.*"]
    max_attempts       = 5
    sleep_interval_sec = 20
  }
}
