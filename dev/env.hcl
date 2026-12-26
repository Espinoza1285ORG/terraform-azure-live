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
  identities = ["aks-control-plane", "aks-kubelet", "app-deployer"]

  # Identities that a GitHub repo may sign in as (OIDC, no password): only that
  # repo's jobs running in the named GitHub environment.
  # app-deployer: python-demo-app's pipeline pushes images and deploys the app.
  github_trust = {
    app-deployer = { repo = "python-demo-app", environment = "dev" }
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
    # A person: lets the student run kubectl on the app's namespace (Azure's
    # Owner role gives no access inside Kubernetes). principal_env names the
    # GitHub environment variable that holds the object ID, so it isn't in Git.
    student-rbac-writer = {
      principal_env  = "STUDENT_PRINCIPAL_ID"
      principal_type = "User"
      role           = "Azure Kubernetes Service RBAC Writer"
      scope          = "app-namespace/namespace"
      requires_aks   = true
      description    = "The student views and manages the app's objects in its namespace only."
    }
    # Phase 2: admin inside the whole cluster, for the student (kubectl get
    # nodes, secrets, port-forward to the dashboards) and for this pipeline
    # (Helm installs ArgoCD, which needs cluster-wide objects).
    student-aks-cluster-admin = {
      principal_env  = "STUDENT_PRINCIPAL_ID"
      principal_type = "User"
      role           = "Azure Kubernetes Service RBAC Cluster Admin"
      scope          = "aks"
      requires_aks   = true
      description    = "The student administers everything inside the dev cluster."
    }
    pipeline-aks-cluster-admin = {
      principal_env  = "INFRA_PRINCIPAL_ID"
      principal_type = "ServicePrincipal"
      role           = "Azure Kubernetes Service RBAC Cluster Admin"
      scope          = "aks"
      requires_aks   = true
      description    = "The infrastructure pipeline installs cluster tools with Helm."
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

  # Phase 2 tools, installed with Helm only while AKS exists ("Deploy AKS").
  # The folder name under platform/ picks the entry. Every chart version is
  # exact, and each unit's settings are in its values.yaml.
  #   argocd       ArgoCD itself, small: one copy of each part, no Dex or
  #                notifications
  #   argocd-apps  one "root" Application that tells ArgoCD to install
  #                everything in gitops/dev of this repo (GitOps)
  platform = {
    argocd = {
      repository    = "https://argoproj.github.io/argo-helm"
      chart         = "argo-cd"
      chart_version = "10.20.12" # ArgoCD v3.6.6
      namespace     = "argocd"
      after         = []
    }
    argocd-apps = {
      repository    = "https://argoproj.github.io/argo-helm"
      chart         = "argocd-apps"
      chart_version = "2.0.10"
      namespace     = "argocd"
      after         = ["platform/argocd"] # needs ArgoCD's Application type
    }
  }

  # Container registry. Basic: about $5/month, billed per day while it exists.
  acr_sku = "Basic"

  # AKS is only created when "Deploy AKS" is ticked (see _envcommon/aks.hcl).
  # Billed every hour it exists, so destroy it when done.
  aks = {
    kubernetes_version = "1.36" # minor version; AKS applies patches
    sku_tier           = "Free" # no uptime SLA, fine for dev

    # SYSTEM pool: Kubernetes' own pods only. Arm64, 2 vCPU, 4 GB, about $0.087
    # an hour. (The spec's Standard_D2pls_v5 isn't offered to this subscription;
    # v7 is the same shape, with a quota of 10 vCPUs.)
    node_vm_size    = "Standard_D2pls_v7"
    node_count      = 1 # fixed, no autoscaler: caps the cost
    os_disk_size_gb = 30
    zones           = [] # one machine per pool: zones would add nothing

    # USER pools for the app. The key is the pool's name and its folder name in
    # aks-node-pools/. Regular VMs, not Spot, so Azure never takes them back.
    node_pools = {
      apppool = {
        vm_size         = "Standard_D2pls_v7" # Arm64: images must be linux/arm64
        node_count      = 1
        os_disk_size_gb = 30
      }
      # Only the monitoring tools (Phase 2b). Pods need BOTH the nodeSelector
      # workload=observability (go only here) and a toleration for the taint
      # (allowed in). DaemonSets like node-exporter tolerate it and run here too.
      obspool = {
        vm_size         = "Standard_D2pls_v7" # Arm64
        node_count      = 1
        os_disk_size_gb = 30
        node_labels     = { workload = "observability" }
        node_taints     = ["workload=observability:NoSchedule"]
      }
    }
  }
}
