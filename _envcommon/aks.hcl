# Recipe for the environment's AKS cluster, on our own subnet and identities.
#
# AKS is billed every hour it exists, so it is only created when someone asks:
# "Deploy AKS" in the Terragrunt apply workflow sets the deploy_aks flag. Plan
# and destroy always include it.
locals {
  common  = read_terragrunt_config(find_in_parent_folders("common.hcl")).locals
  env     = read_terragrunt_config(find_in_parent_folders("env.hcl")).locals
  env_dir = dirname(find_in_parent_folders("env.hcl"))
}

feature "deploy_aks" {
  default = false
}

# With the flag off, apply skips this unit (shown as "Excluded"), whether it
# runs on the whole environment or on aks alone.
exclude {
  if      = !feature.deploy_aks.value
  actions = ["apply"]
}

terraform {
  source = "${local.common.modules_source}//modules/aks?ref=${local.common.modules_version}"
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

dependency "subnet" {
  config_path = "${local.env_dir}/network/subnets/aks"

  # Placeholders for planning before the real thing exists. Never used by apply.
  mock_outputs = {
    id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/mock-rg/providers/Microsoft.Network/virtualNetworks/mock-vnet/subnets/mock-snet"
  }
  mock_outputs_allowed_terraform_commands = ["init", "validate", "plan"]
}

dependency "control_plane_identity" {
  config_path = "${local.env_dir}/identities/aks-control-plane"

  # Placeholders for planning before the real thing exists. Never used by apply.
  mock_outputs = {
    id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/mock-rg/providers/Microsoft.ManagedIdentity/userAssignedIdentities/mock-cp"
  }
  mock_outputs_allowed_terraform_commands = ["init", "validate", "plan"]
}

dependency "kubelet_identity" {
  config_path = "${local.env_dir}/identities/aks-kubelet"

  # Placeholders for planning before the real thing exists. Never used by apply.
  mock_outputs = {
    id           = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/mock-rg/providers/Microsoft.ManagedIdentity/userAssignedIdentities/mock-kubelet"
    client_id    = "00000000-0000-0000-0000-000000000000"
    principal_id = "00000000-0000-0000-0000-000000000000"
  }
  mock_outputs_allowed_terraform_commands = ["init", "validate", "plan"]
}

# AKS needs these roles in place before it is created: the network roles and
# Managed Identity Operator to start, AcrPull to download images.
dependencies {
  paths = [
    "${local.env_dir}/role-assignments/aks-network-contributor-subnet",
    "${local.env_dir}/role-assignments/aks-network-contributor-route-table",
    "${local.env_dir}/role-assignments/aks-identity-operator-kubelet",
    "${local.env_dir}/acr/kubelet-acr-pull",
  ]
}

inputs = {
  name                = "aks-${local.common.project}-${local.env.environment}-${local.common.location_short}"
  resource_group_name = dependency.resource_group.outputs.name
  location            = dependency.resource_group.outputs.location
  sku_tier            = local.env.aks.sku_tier
  kubernetes_version  = local.env.aks.kubernetes_version

  # Nodes get IPs from our subnet; pods use the module's overlay ranges
  # (192.168.0.0/16 and 172.16.0.0/16), which don't overlap the VNets.
  vnet_subnet_id = dependency.subnet.outputs.id

  control_plane_identity_id  = dependency.control_plane_identity.outputs.id
  kubelet_identity_id        = dependency.kubelet_identity.outputs.id
  kubelet_identity_client_id = dependency.kubelet_identity.outputs.client_id
  kubelet_identity_object_id = dependency.kubelet_identity.outputs.principal_id

  # The default pool is SYSTEM-ONLY (taint CriticalAddonsOnly=true:NoSchedule):
  # the app runs on the user pools in aks-node-pools/ (see aks-node-pool.hcl).
  only_critical_addons_enabled = true

  node_vm_size    = local.env.aks.node_vm_size
  node_count      = local.env.aks.node_count
  os_disk_size_gb = local.env.aks.os_disk_size_gb
  zones           = local.env.aks.zones

  # The module adds managed_by = "terraform" itself.
  tags = {
    project     = local.common.project
    environment = local.env.environment
  }
}
