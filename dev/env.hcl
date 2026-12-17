# Values that belong to the dev environment only.
# In every map below, the key is the name of the unit's folder, e.g.
# subnets["aks"] configures dev/network/subnets/aks.
locals {
  environment = "dev"

  vnet_cidr       = "10.10.0.0/16"
  other_env_cidrs = { prod = "10.20.0.0/16" }

  subnets = {
    aks       = { cidr = "10.10.1.0/24" } # AKS nodes
    endpoints = { cidr = "10.10.2.0/24" } # private endpoints, later
  }

  # Sources use real address ranges, not the VirtualNetwork tag: Azure also
  # counts addresses from custom routes as part of that tag.
  nsg_rules = {
    aks-allow-web-inbound = {
      nsg         = "aks"
      priority    = 100
      access      = "Allow"
      protocol    = "Tcp"
      ports       = ["80", "443"]
      source      = "Internet"
      destination = "*" # AKS traffic arrives addressed to the load balancer's public IP
      description = "Users reach the app through the AKS load balancer."
    }
    endpoints-allow-https-inbound = {
      nsg         = "endpoints"
      priority    = 100
      access      = "Allow"
      protocol    = "Tcp"
      ports       = ["443"]
      source      = local.vnet_cidr
      destination = local.subnets.endpoints.cidr
      description = "Only this VNet reaches the private endpoints, over HTTPS."
    }
    endpoints-deny-all-inbound = {
      nsg         = "endpoints"
      priority    = 4000
      access      = "Deny"
      protocol    = "*"
      ports       = ["*"]
      source      = "*"
      destination = "*"
      description = "Everything not allowed above is blocked."
    }
  }

  # No 0.0.0.0/0 route: Azure already sends internet traffic to the internet,
  # and adding one would make the VirtualNetwork tag cover every address.
  routes = {
    local-vnet = { cidr = local.vnet_cidr, next_hop = "VnetLocal" }
    block-prod = { cidr = local.other_env_cidrs.prod, next_hop = "None" } # dropped
  }

  # Identities with no password. AKS uses two: the control plane manages the
  # cluster's Azure resources, the kubelet identity is used by the machines.
  identities = ["aks-control-plane", "aks-kubelet"]

  # Who gets which role on what. "scope" is the unit whose resource the role
  # applies to. Each is the smallest scope that works.
  role_assignments = {
    aks-network-contributor-subnet = {
      identity    = "aks-control-plane"
      role        = "Network Contributor"
      scope       = "network/subnets/aks"
      description = "AKS manages load balancer IPs and node networking in its subnet."
    }
    aks-network-contributor-route-table = {
      identity    = "aks-control-plane"
      role        = "Network Contributor"
      scope       = "network/route-table"
      description = "AKS reads and updates the route table attached to its subnet."
    }
    aks-identity-operator-kubelet = {
      identity    = "aks-control-plane"
      role        = "Managed Identity Operator"
      scope       = "identities/aks-kubelet"
      description = "AKS assigns the kubelet identity to the cluster's machines."
    }
  }
}
