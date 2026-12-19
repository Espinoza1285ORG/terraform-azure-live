# Recipe for the app's AKS MANAGED NAMESPACE: a Kubernetes namespace created by
# Azure as a normal Azure resource. The app pipeline gets roles on this
# namespace only, so it can deploy here without any cluster-wide rights.
#
# It lives inside AKS, so like AKS it is only created when "Deploy AKS" is
# ticked, and it is deleted (with everything in it) when it is destroyed.
locals {
  common  = read_terragrunt_config(find_in_parent_folders("common.hcl")).locals
  env     = read_terragrunt_config(find_in_parent_folders("env.hcl")).locals
  env_dir = dirname(find_in_parent_folders("env.hcl"))
}

feature "deploy_aks" {
  default = false
}

exclude {
  if      = !feature.deploy_aks.value
  actions = ["apply"]
}

terraform {
  source = "${local.common.modules_source}//modules/aks-managed-namespace?ref=${local.common.modules_version}"
}

# The module uses the azapi provider (azurerm has no managed namespace
# resource yet). Like azurerm, it signs in from the ARM_* environment
# variables, so this block needs no settings. Only this unit gets it.
generate "provider_azapi" {
  path      = "provider_azapi.tf"
  if_exists = "overwrite_terragrunt"
  contents  = <<-PROVIDER
    provider "azapi" {}
  PROVIDER
}

dependency "aks" {
  config_path = "${local.env_dir}/aks"

  # Placeholders for planning before the real thing exists. Never used by apply.
  mock_outputs = {
    id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/mock-rg/providers/Microsoft.ContainerService/managedClusters/mock-aks"
  }
  mock_outputs_allowed_terraform_commands = ["init", "validate", "plan"]
}

inputs = {
  name           = local.env.app_namespace.name
  cluster_id     = dependency.aks.outputs.id
  location       = local.common.location # must be the cluster's region
  resource_quota = local.env.app_namespace.resource_quota

  # Pod Security Standards: "restricted" is the strictest built-in profile
  # (non-root, no privilege escalation, dropped capabilities, seccomp).
  labels = {
    "pod-security.kubernetes.io/enforce" = "restricted"
    "pod-security.kubernetes.io/warn"    = "restricted"
  }

  # The module adds managed_by = "terraform" itself.
  tags = {
    project     = local.common.project
    environment = local.env.environment
  }
}
