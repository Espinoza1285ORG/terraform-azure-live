# Recipe for one extra AKS node pool (a group of machines that run the app).
#
# The FOLDER NAME picks the pool from aks.node_pools in env.hcl, e.g.
# aks-node-pools/apppool. Like AKS, it is billed every hour it exists, so it is
# only created when "Deploy AKS" is ticked.
locals {
  common  = read_terragrunt_config(find_in_parent_folders("common.hcl")).locals
  env     = read_terragrunt_config(find_in_parent_folders("env.hcl")).locals
  env_dir = dirname(find_in_parent_folders("env.hcl"))
  name    = basename(get_terragrunt_dir())
  pool    = local.env.aks.node_pools[local.name]
}

feature "deploy_aks" {
  default = false
}

exclude {
  if      = !feature.deploy_aks.value
  actions = ["apply"]
}

terraform {
  source = "${local.common.modules_source}//modules/aks-node-pool?ref=${local.common.modules_version}"
}

dependency "aks" {
  config_path = "${local.env_dir}/aks"

  # Placeholders for planning before the real thing exists. Never used by apply.
  mock_outputs = {
    id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/mock-rg/providers/Microsoft.ContainerService/managedClusters/mock-aks"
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

inputs = {
  name               = local.name
  cluster_id         = dependency.aks.outputs.id
  vnet_subnet_id     = dependency.subnet.outputs.id # the cluster's own subnet
  kubernetes_version = local.env.aks.kubernetes_version
  vm_size            = local.pool.vm_size
  node_count         = local.pool.node_count
  os_disk_size_gb    = local.pool.os_disk_size_gb
  zones              = local.env.aks.zones

  # Optional. A label lets pods ask for this pool (nodeSelector); a taint keeps
  # out every pod that doesn't tolerate it. Pools without them get none.
  node_labels = try(local.pool.node_labels, {})
  node_taints = try(local.pool.node_taints, [])

  # The module adds managed_by = "terraform" itself.
  tags = {
    project     = local.common.project
    environment = local.env.environment
  }
}
