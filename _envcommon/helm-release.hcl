# Recipe for one Helm chart installed in the environment's AKS cluster.
#
# The FOLDER NAME picks the chart from platform in env.hcl, e.g.
# platform/argocd. The chart's settings are in values.yaml next to the unit.
# Like the cluster, it is only created when "Deploy AKS" is ticked.
locals {
  common  = read_terragrunt_config(find_in_parent_folders("common.hcl")).locals
  env     = read_terragrunt_config(find_in_parent_folders("env.hcl")).locals
  env_dir = dirname(find_in_parent_folders("env.hcl"))
  name    = basename(get_terragrunt_dir())
  release = local.env.platform[local.name]

  # Same names as _envcommon/aks.hcl and resource-group.hcl.
  cluster_name   = "aks-${local.common.project}-${local.env.environment}-${local.common.location_short}"
  resource_group = "rg-${local.common.project}-${local.env.environment}-${local.common.location_short}"
}

feature "deploy_aks" {
  default = false
}

exclude {
  if      = !feature.deploy_aks.value
  actions = ["apply"]
}

terraform {
  source = "${local.common.modules_source}//modules/helm-release?ref=${local.common.modules_version}"
}

# Install only after the cluster has a node for apps, and after this pipeline
# has the Cluster Admin role that Helm needs. Destroy runs in reverse, so the
# charts are removed before those.
dependencies {
  paths = concat(
    [
      "${local.env_dir}/aks",
      "${local.env_dir}/aks-node-pools/apppool",
      "${local.env_dir}/role-assignments/pipeline-aks-cluster-admin",
    ],
    [for p in local.release.after : "${local.env_dir}/${p}"],
  )
}

# Writes the Helm provider: which cluster, and how to sign in. Local accounts are
# off, so kubelogin gets an Entra ID token from the job's Azure CLI login (the
# Terragrunt workflows sign in and install kubelogin). The server ID is the same
# for every AKS cluster with Entra ID.
generate "provider_helm" {
  path      = "provider_helm.tf"
  if_exists = "overwrite_terragrunt"
  contents  = <<-PROVIDER
    data "azurerm_kubernetes_cluster" "this" {
      name                = "${local.cluster_name}"
      resource_group_name = "${local.resource_group}"
    }

    provider "helm" {
      kubernetes = {
        host                   = data.azurerm_kubernetes_cluster.this.kube_config[0].host
        cluster_ca_certificate = base64decode(data.azurerm_kubernetes_cluster.this.kube_config[0].cluster_ca_certificate)
        exec = {
          api_version = "client.authentication.k8s.io/v1beta1"
          command     = "kubelogin"
          args        = ["get-token", "--login", "azurecli", "--server-id", "6dae42f8-4368-4678-94ff-3960e28e3630"]
        }
      }
    }
  PROVIDER
}

inputs = {
  name          = local.name
  namespace     = local.release.namespace
  repository    = local.release.repository
  chart         = local.release.chart
  chart_version = local.release.chart_version
  values        = [file("${get_terragrunt_dir()}/values.yaml")]
}
