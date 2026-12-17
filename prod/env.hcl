# Values that belong to the prod environment only. Prod is defined in code and
# planned, but only created when needed: it is billed while it exists.
# In every map below, the key is the name of the unit's folder, e.g.
# subnets["aks"] configures prod/network/subnets/aks.
locals {
  environment = "prod"

  vnet_cidr       = "10.20.0.0/16"
  other_env_cidrs = { dev = "10.10.0.0/16" }

  subnets = {
    aks       = { cidr = "10.20.1.0/24" } # AKS nodes
    endpoints = { cidr = "10.20.2.0/24" } # private endpoints, later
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
    block-dev  = { cidr = local.other_env_cidrs.dev, next_hop = "None" } # dropped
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
    # In acr/ so that destroying or re-creating the registry does the same to
    # the role that applies to it.
    kubelet-acr-pull = {
      identity    = "aks-kubelet"
      role        = "AcrPull"
      scope       = "acr/registry"
      description = "AKS machines download images from this registry, and nothing more."
    }
    aks-identity-operator-kubelet = {
      identity    = "aks-control-plane"
      role        = "Managed Identity Operator"
      scope       = "identities/aks-kubelet"
      description = "AKS assigns the kubelet identity to the cluster's machines."
    }
  }

  # Container registry. Basic: about $5/month, billed per day while it exists.
  acr_sku = "Basic"

  # AKS is only created when "Deploy AKS" is ticked (see _envcommon/aks.hcl).
  # Billed every hour it exists, so destroy it when done.
  aks = {
    kubernetes_version = "1.36"              # minor version; AKS applies patches
    sku_tier           = "Standard"          # uptime SLA, about $73/month extra
    node_vm_size       = "Standard_D2als_v7" # 2 vCPU, 4 GB; quota allows 10 vCPUs
    node_min_count     = 2                   # two machines, in different zones
    node_max_count     = 3                   # 2 vCPUs each: dev 2 + prod 6 = 8 of the 10 vCPU quota
    zones              = ["2", "3"]          # zones where Standard_D2als_v7 is offered
  }
}
