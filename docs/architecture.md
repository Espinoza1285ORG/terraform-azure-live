# Architecture

How the Azure platform is built, why each resource exists, how the resources
talk to each other, and what each one depends on.

Dev and prod are built from the same code with different values
([`dev/env.hcl`](../dev/env.hcl), [`prod/env.hcl`](../prod/env.hcl)). Both are
defined in code; only what is needed is kept running, to keep costs low.

## The four repositories

```mermaid
flowchart TB
    modules["terraform-azure-modules<br/>Terraform blueprints"]
    live["terraform-azure-live<br/>dev and prod settings"]
    shared["github-reusable-workflows<br/>shared pipeline steps"]
    app["python-demo-app<br/>app code and Kubernetes files"]

    modules -->|"pinned release"| live
    shared -->|"pinned release"| live
    shared -->|"pinned release"| app

    live --> infra["GitHub Actions<br/>plan / apply / destroy"]
    app --> cd["GitHub Actions<br/>test, build, scan, push, deploy"]
    app --> promote["GitHub Actions<br/>Promote to prod (approval)"]

    subgraph azure["Azure (sign-in with OIDC, no passwords)"]
        state[("Terraform state")]
        subgraph devenv["dev"]
            devacr["ACR dev"] -->|"pull image"| devaks["AKS dev"]
        end
        subgraph prodenv["prod"]
            prodacr["ACR prod"] -->|"pull image"| prodaks["AKS prod"]
        end
    end

    infra -->|"read and write"| state
    infra -->|"create"| devenv
    infra -->|"create, after approval"| prodenv
    cd -->|"push image"| devacr
    cd -->|"deploy and check"| devaks
    devacr -->|"same image, same digest"| prodacr
    promote -->|"copy image"| prodacr
    promote -->|"deploy and check"| prodaks
```

An infrastructure change goes through terraform-azure-live; an app change goes
through python-demo-app. They meet in ACR and AKS: the first creates them, the
second uses them.

## 1. The big picture: infrastructure

```mermaid
flowchart LR
    dev["Developer"] -->|pull request| gh["GitHub<br/>terraform-azure-live"]
    rev["Code owner"] -->|approves| gh
    gh -->|Terragrunt plan / apply / destroy| gha["GitHub Actions"]
    gha -->|OIDC token, no password| entra["Microsoft Entra ID"]
    entra -->|short-lived Azure token| arm["Azure Resource Manager"]
    gha -->|read / write state| state[("State storage<br/>sttfstate7quzmeus2")]
    arm --> env["Resources in<br/>rg-espinoza-dev-eus2<br/>or rg-espinoza-prod-eus2"]
    user["App users"] -->|HTTP / HTTPS| env
```

## 2. Inside one environment

Dev values are shown. Prod uses `10.20.x.x` and blocks `10.10.0.0/16` instead.

```mermaid
flowchart TB
    internet(("Internet"))
    subgraph rg["Resource group rg-espinoza-dev-eus2"]
        subgraph vnet["VNet vnet-espinoza-dev-eus2 · 10.10.0.0/16"]
            subgraph snetaks["snet-aks · 10.10.1.0/24"]
                nodes["AKS nodes<br/>pods use overlay 192.168.0.0/16"]
            end
            subgraph snetep["snet-endpoints · 10.10.2.0/24"]
                ep["reserved for private endpoints"]
            end
        end
        nsgaks["nsg-aks<br/>allow 80, 443 from Internet"] -.attached to.-> snetaks
        nsgep["nsg-endpoints<br/>allow 443 from the VNet<br/>deny everything else"] -.attached to.-> snetep
        rt["rt-espinoza-dev-eus2<br/>local-vnet: VNet stays local<br/>block-prod: 10.20.0.0/16 dropped"] -.attached to.-> snetaks
        rt -.attached to.-> snetep
        aks["AKS aks-espinoza-dev-eus2<br/>(only when Deploy AKS is ticked)"] --> nodes
        idcp["id-aks-control-plane"] -->|identity of| aks
        idk["id-aks-kubelet"] -->|identity of| nodes
        acr["ACR acrespinozadeveus2"]
    end
    lb["Standard load balancer + public IP<br/>(created by AKS)"]
    internet --> lb --> nodes
    nodes -->|pull images as id-aks-kubelet| acr
```

## 3. Every resource

| Resource | What it is | Why it exists | Talks to | Depends on |
|---|---|---|---|---|
| **Resource group** `rg-espinoza-<env>-eus2` | A folder for Azure resources | Keeps one environment together, so its cost and access are easy to see and it can be removed as a whole | Holds everything below | Nothing |
| **VNet** `vnet-espinoza-<env>-eus2` | A private network, `10.10.0.0/16` (dev) or `10.20.0.0/16` (prod) | Gives the cluster private addresses. The ranges don't overlap, so the environments could be connected later | Its subnets | Resource group |
| **Subnet** `snet-aks` | `x.x.1.0/24` | The AKS machines get their IPs here. With overlay networking, pods don't use subnet IPs, so 251 addresses is plenty | AKS nodes, load balancer | VNet |
| **Subnet** `snet-endpoints` | `x.x.2.0/24` | Reserved for private endpoints, so services such as the registry can later be reached privately. Empty for now | Nothing yet | VNet |
| **NSG** `nsg-aks` and its rule | A firewall on `snet-aks` | Lets users reach the app on 80 and 443. The rule's destination is any, because traffic arrives addressed to the load balancer's public IP | Inbound traffic to `snet-aks` | Resource group |
| **NSG** `nsg-endpoints` and its 2 rules | A firewall on `snet-endpoints` | Only HTTPS from inside the VNet; everything else is denied | Inbound traffic to `snet-endpoints` | Resource group |
| **Route table** `rt-espinoza-<env>-eus2` with 2 routes | Custom routes for both subnets | `local-vnet` keeps VNet traffic local; `block-<other env>` drops traffic to the other environment, so dev can never reach prod | Outgoing traffic of both subnets | Resource group |
| **Associations** (4) | Links between subnets and NSGs or the route table | Attaching is a separate step in Azure. The route table is attached after the NSG, because both change the same subnet | | Subnet and NSG or route table |
| **Identity** `id-aks-control-plane` | A managed identity: an Azure account with no password | AKS uses it to manage its own Azure resources, such as load balancer IPs in our subnet | Azure Resource Manager | Resource group |
| **Identity** `id-aks-kubelet` | A managed identity used by the AKS machines | The machines sign in to ACR with it to download images | ACR | Resource group |
| **Role** Network Contributor on `snet-aks` | Permission for the control plane identity | AKS must manage networking in its own subnet | | Control plane identity, subnet |
| **Role** Network Contributor on the route table | Permission for the control plane identity | AKS must read and update the route table attached to its subnet | | Control plane identity, route table |
| **Role** Managed Identity Operator on `id-aks-kubelet` | Permission for the control plane identity | AKS must hand the kubelet identity to the machines it creates | | Both identities |
| **ACR** `acrespinoza<env>eus2` | Private Docker image registry, Basic tier | Stores the app's images. No admin account and no anonymous pulls: access only through identities and roles | AKS machines, app pipeline | Resource group |
| **Role** AcrPull on the ACR | Permission for the kubelet identity | Lets AKS download images, and nothing more. This is how AKS pulls **without registry admin credentials** | | Kubelet identity, ACR |
| **AKS** `aks-espinoza-<env>-eus2` | Managed Kubernetes, with a `system` node pool | Runs Kubernetes' own pods and manages the app's | Load balancer, ACR, Entra ID | Subnet, both identities, all four roles |
| **Node pool** `apppool` | A separate group of AKS machines | Runs the app's containers | Load balancer, ACR | AKS, subnet |
| **Node pool** `obspool` (dev) | One more AKS machine, labeled and tainted `workload=observability` | Runs only the monitoring tools, so they can't crowd out the app | Nothing new | AKS, subnet |
| **Identity** `id-app-deployer-espinoza-<env>-eus2` | Identity for python-demo-app's pipeline, no password | Pushes images and deploys the app. Only python-demo-app jobs in the matching GitHub environment can sign in as it (federated credential) | GitHub Actions (OIDC), ACR, AKS | Resource group |
| **Role** AcrPush on the registry (prod also AcrPull on the dev registry) | Permission for `app-deployer` | Push images; prod copies tested images from dev without rebuilding | | ACR, identity |
| **Managed namespace** `python-demo-app` | Kubernetes namespace created as an Azure resource, only with Deploy AKS | Where the app runs. Restricted Pod Security, CPU/memory quota. Lets the pipeline deploy without cluster-wide rights | AKS | AKS |
| **Roles** AKS Namespace User + AKS RBAC Writer on the namespace | Permission for `app-deployer`, only with Deploy AKS | Sign in to and deploy into that one namespace, nothing else in the cluster | | Namespace, identity |

The student also gets AKS RBAC Writer on dev's `python-demo-app` namespace
(`student-rbac-writer`, only with Deploy AKS), because Azure's Owner role gives
no access to what runs inside Kubernetes.

### AKS settings that matter

| Setting | Value | Why |
|---|---|---|
| Network plugin | Azure CNI **overlay**, Cilium | Pods use `192.168.0.0/16` and services `172.16.0.0/16`, so the subnet only holds the machines. Cilium also enforces Kubernetes network policies |
| Outbound traffic | Through the standard load balancer | Simple and cheap. There is no `0.0.0.0/0` route, because Azure already sends internet traffic out |
| Sign-in | Entra ID with Azure RBAC; local admin account off | Cluster access is managed with Azure roles, and there is no shared admin certificate |
| Workload identity | On | Lets app pods use managed identities later, again without passwords |
| Upgrades | Patches and node images weekly, Sunday 03:00 (UTC−8) | Security fixes without manual work |
| Node pools | `system` (tainted `CriticalAddonsOnly`) and `apppool`, both `Standard_D2pls_v7`, 30 GB managed disk, no autoscaler | Kubernetes' own pods and the app don't compete for the same machine, and the cost can't grow by itself |
| CPU type | Arm64 | Low-cost spec. The app image must be built for `linux/arm64` |
| VM size | v7, not the spec's `Standard_D2pls_v5` | v5 isn't offered to this subscription (quota 0). v7 is the same shape: 2 vCPU, 4 GB |
| Price model | Regular, not Spot | Azure can take Spot machines back at any time, which would stop the app |
| Dev | 1 system + 1 app + 1 observability machine, Free tier, no zones | Low-cost working cluster |
| Prod | 1 system + 2 app machines, Standard tier, zones 1 and 2 | The app survives one app machine failing, with an uptime SLA |

## 4. How the pieces communicate

**A user opens the app:** Internet → public IP of the load balancer AKS
creates → `nsg-aks` allows 80/443 → an AKS machine in `snet-aks` → the pod.

**AKS starts a pod:** the machine signs in to Entra ID as `id-aks-kubelet` →
AcrPull lets it download the image from the ACR → the pod starts. No password is
stored anywhere.

**The pipeline changes infrastructure:**

```mermaid
sequenceDiagram
    participant P as GitHub Actions job (environment dev or prod)
    participant E as Microsoft Entra ID
    participant S as State storage
    participant A as Azure Resource Manager
    P->>P: validate choices (no Azure access)
    P->>E: GitHub OIDC token for repo + environment
    E->>E: match federated credential of gh-terraform-live-<env>
    E-->>P: short-lived Azure token
    P->>S: lock and read tfstate-<env>/<unit>/terraform.tfstate
    P->>A: create / change / delete resources
    P->>S: write new state, release lock
```

The dev and prod pipeline identities each have Contributor on the subscription,
access only to their own state container, and permission to assign only seven
roles: Network Contributor, AcrPull and Managed Identity Operator (for AKS),
AcrPush, AKS Namespace User and AKS RBAC Writer (for the app pipeline), and AKS
RBAC Cluster Admin (for the student and the pipeline itself, to install tools
with Helm). Prod runs
only from `main` and needs a reviewer's approval.

## 5. Build order

Terragrunt reads the `dependency` blocks and builds in this order (and destroys
in reverse):

```mermaid
flowchart LR
    rg[resource-group] --> vnet --> subnets
    rg --> nsgs --> rules[nsg-rules]
    rg --> rt[route-table] --> routes
    subnets & nsgs --> nsga[nsg-associations]
    subnets & rt & nsga --> rta[route-table-associations]
    rg --> ids[identities]
    ids & subnets & rt --> ra[role-assignments]
    rg --> acr[acr/registry]
    acr & ids --> acrpull[acr/kubelet-acr-pull]
    subnets & ids & ra & acrpull --> aks
    aks --> pool[aks-node-pools/apppool]
    aks --> ns[app-namespace]
```

Before something exists, plan uses placeholder values (`mock-rg`, all-zero IDs).
Apply never uses them: it waits for the real outputs.

## 6. What runs, and what it costs

List prices in eastus2:

| Resource | Cost while it exists | Kept running? |
|---|---|---|
| Resource group, VNet, subnets, NSGs, routes, identities, roles | Free | Yes |
| ACR Basic | About $0.17 a day per registry | Only while working on the app; destroy it when idle |
| AKS | About $0.087 an hour per machine (dev has 2, prod 3), plus load balancer, public IPs and disks; Standard tier adds about $0.10 an hour | Only for the presentation, then destroyed |
| State storage | Cents per month | Always (created once by hand) |

**Deploy AKS** is off by default, so an apply skips AKS unless someone ticks it.

## 7. Platform tools in dev (Phase 2)

```mermaid
flowchart LR
    tf["Terragrunt apply<br/>(Deploy AKS)"] -->|Helm| argocd["ArgoCD<br/>namespace argocd"]
    tf -->|Helm| root["Root Application"]
    root -->|reads| git["gitops/dev in this repo"]
    argocd -->|installs from Git| mon["monitoring namespace on obspool:<br/>kube-prometheus-stack, Loki, Alloy"]
    argocd -.->|view only| app["python-demo-app"]
    alloy["Alloy"] -->|pod logs| loki["Loki"]
    graf["Grafana"] --> prom["Prometheus"]
    graf --> loki
```

| Piece | Why |
|---|---|
| **Cluster Admin** for the student and the pipeline | The student administers the cluster. Helm needs cluster-wide rights to install ArgoCD, which the app pipeline deliberately doesn't have |
| **ArgoCD** (Helm, from Terraform) | Shows every app in one place, and installs tools from Git (GitOps) |
| **Root Application** (`argocd-apps`) | Points ArgoCD at `gitops/dev`; merging a file there installs it |
| **kube-prometheus-stack, Loki, Alloy** (ArgoCD) | Metrics with alert rules (Prometheus, Alertmanager), dashboards (Grafana), logs (Loki) and log collection (Alloy). One copy each, short retention, no disks |
| **python-demo-app in ArgoCD** | View only: CD keeps deploying it, by digest and with its Secret |

The tools run on their own `obspool` node (Phase 2b): about $2.20 a day more,
no public IPs. Each tool asks for that node with a `nodeSelector` and is let
past its taint with a `toleration`; node-exporter runs on every node. The screens are reached with `kubectl
port-forward`. Destroy `platform` before the cluster.

## 8. Planned changes

- **Private endpoints:** the subnet module doesn't yet let NSGs apply to private
  endpoints (`private_endpoint_network_policies`). A module update is needed
  before adding one.
