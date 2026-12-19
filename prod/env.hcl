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
  identities = ["aks-control-plane", "aks-kubelet", "app-deployer"]

  # Identities that a GitHub repo may sign in as (OIDC, no password): only that
  # repo's jobs running in the named GitHub environment.
  # app-deployer: python-demo-app's pipeline pushes images and deploys the app.
  github_trust = {
    app-deployer = { repo = "python-demo-app", environment = "prod" }
  }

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
    # python-demo-app's pipeline: push images to this environment's registry.
    app-deployer-acr-push = {
      identity    = "app-deployer"
      role        = "AcrPush"
      scope       = "acr/registry"
      description = "The app pipeline pushes images to this registry."
    }
    # Promotion: copy the tested image from the dev registry, no rebuild.
    # Uses _envcommon/role-assignment-external.hcl: prod's pipeline can't read
    # dev's state, so the target is a resource ID. The dev registry must exist.
    app-deployer-acr-pull-dev = {
      identity    = "app-deployer"
      role        = "AcrPull"
      scope_id    = "/subscriptions/{subscription_id}/resourceGroups/rg-espinoza-dev-eus2/providers/Microsoft.ContainerRegistry/registries/acrespinozadeveus2"
      description = "The prod app pipeline copies tested images from the dev registry."
    }
    # Inside AKS: only the app's namespace, and only while AKS exists.
    app-deployer-namespace-user = {
      identity     = "app-deployer"
      role         = "Azure Kubernetes Service Namespace User"
      scope        = "app-namespace/namespace"
      requires_aks = true
      description  = "The app pipeline gets credentials for its own namespace only."
    }
    app-deployer-rbac-writer = {
      identity     = "app-deployer"
      role         = "Azure Kubernetes Service RBAC Writer"
      scope        = "app-namespace/namespace"
      requires_aks = true
      description  = "The app pipeline creates and updates the app's objects in its namespace only."
    }
    aks-identity-operator-kubelet = {
      identity    = "aks-control-plane"
      role        = "Managed Identity Operator"
      scope       = "identities/aks-kubelet"
      description = "AKS assigns the kubelet identity to the cluster's machines."
    }
  }

  # The app's AKS managed namespace (created only with "Deploy AKS"). The
  # quota caps all the app's pods together, including the extra pod during a
  # rolling update.
  app_namespace = {
    name = "python-demo-app"
    resource_quota = {
      cpu_request    = "500m"
      cpu_limit      = "1000m" # one core; Azure only accepts millicores here
      memory_request = "512Mi"
      memory_limit   = "1Gi"
    }
  }

  # Container registry. Basic: about $5/month, billed per day while it exists.
  acr_sku = "Basic"

  # AKS is only created when "Deploy AKS" is ticked (see _envcommon/aks.hcl).
  # Billed every hour it exists, so destroy it when done.
  aks = {
    kubernetes_version = "1.36"     # minor version; AKS applies patches
    sku_tier           = "Standard" # uptime SLA, about $73/month extra

    # SYSTEM pool: Kubernetes' own pods only. Arm64, 2 vCPU, 4 GB, the same CPU
    # type as dev because prod runs the exact image tested there.
    node_vm_size    = "Standard_D2pls_v7"
    node_count      = 1 # fixed, no autoscaler: caps the cost
    os_disk_size_gb = 30
    zones           = ["1", "2"] # zones where Standard_D2pls_v7 is offered

    # USER pools for the app (see dev/env.hcl). Two machines, in different zones.
    # Quota: dev 4 + prod 6 vCPUs = all 10, so node upgrades (which need an extra
    # machine) can't run while both clusters exist.
    node_pools = {
      apppool = {
        vm_size         = "Standard_D2pls_v7"
        node_count      = 2
        os_disk_size_gb = 30
      }
    }
  }
}
