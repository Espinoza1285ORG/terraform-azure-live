# terraform-azure-live

The real Azure environments, built with Terragrunt from the versioned modules in
[terraform-azure-modules](https://github.com/Espinoza1285ORG/terraform-azure-modules).

See [docs/architecture.md](docs/architecture.md) for a diagram of all four
repositories and how the resources fit together.

## Technologies and prerequisites

Terraform, Terragrunt, GitHub Actions with OIDC, and Azure (AKS, ACR, networking,
managed identities, Blob Storage for state).

To run the workflows you need only:

- write access to this repository, and a reviewer for `prod` runs
- the one-time [bootstrap](#bootstrap-one-time-by-hand): state storage, pipeline
  identities and the GitHub environments with their `AZURE_*` secrets
- GitHub environment variables `INFRA_PRINCIPAL_ID` and `STUDENT_PRINCIPAL_ID`
  (set by the bootstrap script): the object IDs that get Cluster Admin, kept out
  of this repo
- enough vCPU quota in East US 2: dev uses 4 and prod 6. Upgrades need 2 spare
  vCPUs per node pool being upgraded

Nothing needs to be installed on a laptop, and nobody signs in to Azure to
deploy. See [Bootstrap](#bootstrap-one-time-by-hand) for how the pipeline signs in.

## Layout

| Path | Purpose |
|---|---|
| `common.hcl` | Project-wide values: project name, region, module version |
| `root.hcl` | State storage and Azure provider, shared by every unit |
| `_envcommon/` | One recipe per component type |
| `dev/env.hcl` | Values that belong to dev only |
| `dev/<unit>/` | One component with its own state file |
| `dev/network/` | The 15 network units. The folder name picks the values from `env.hcl` |
| `dev/identities/` | Identities with no passwords: two for AKS, and `app-deployer`, which only python-demo-app's `dev` GitHub environment can sign in as (OIDC) |
| `dev/role-assignments/` | The roles those identities get, each on the smallest scope that works |
| `dev/acr/` | Container registry and the roles on it (AKS AcrPull, app pipeline AcrPush), kept together so they are created and destroyed together |
| `dev/aks/` | AKS cluster and its system-only node pool. Only created when **Deploy AKS** is ticked |
| `dev/aks-node-pools/apppool/` | The node pool that runs the app. Only created when **Deploy AKS** is ticked |
| `dev/aks-node-pools/obspool/` | A node pool only for the monitoring tools: label `workload=observability` and taint `workload=observability:NoSchedule`. Only with **Deploy AKS** |
| `dev/app-namespace/` | The app's AKS managed namespace, the app pipeline's two roles on it (sign in, deploy), and the student's role to use `kubectl` there. Only created when **Deploy AKS** is ticked |
| `dev/role-assignments/*-aks-cluster-admin` | Cluster Admin on the dev cluster for the student and for this pipeline (Helm needs it). Only with **Deploy AKS** |
| `dev/platform/` | Tools installed with Helm: `argocd` and `argocd-apps` (the root Application). Only with **Deploy AKS** |
| `gitops/dev/` | What ArgoCD installs from Git: kube-prometheus-stack (Prometheus, Alertmanager, Grafana), Loki, Alloy, and a view-only python-demo-app. See [its README](gitops/dev/README.md) |

`prod/` has the same units and recipes, with its own `env.hcl`: VNet
`10.20.0.0/16`, a route that drops traffic to dev, and AKS with 1 system
and 2 app machines in zones 1 and 2 on the Standard tier. Prod runs only from `main`, and every run waits for a
required reviewer. Prod's `app-deployer` also gets AcrPull on the **dev**
registry (`acr/app-deployer-acr-pull-dev`), so it can promote tested images; the
dev registry must exist first.

## Deploying

Azure resources are created only by GitHub Actions, never from a laptop. In the
**Actions** tab there are three workflows, each with its own **Run workflow** button:

| Workflow | Does |
|---|---|
| **Terragrunt plan** | Shows the changes |
| **Terragrunt apply** | Makes the changes |
| **Terragrunt destroy** | Deletes the chosen target, after you type it exactly, e.g. `dev/acr` |

| Choice | Meaning |
|---|---|
| Use workflow from | Branch to run. Any branch for dev, `main` only for prod |
| Environment | `dev` or `prod` |
| Directory | Folder inside the environment, e.g. `resource-group`, or `.` for all of it |

**Deploy AKS** (apply only) is off by default, and apply then skips AKS. Tick
it only when you need the cluster, and [destroy it](#destroying-safely) when you
are done: AKS is billed every hour it exists.

Run plan and read it before running apply: apply makes a fresh plan and carries
it out without stopping for confirmation. Both call
[github-reusable-workflows](https://github.com/Espinoza1285ORG/github-reusable-workflows),
which rejects invalid choices before anything signs in to Azure.

## Destroying safely

1. In python-demo-app, set the repository variable `DEPLOY_TO_AKS` to `false`, so
   a merge doesn't try to deploy to a cluster that is gone.
2. Run **Terragrunt destroy** once per directory, waiting for each to finish, in
   this order: `platform` (dev only), `role-assignments/student-aks-cluster-admin`
   and `role-assignments/pipeline-aks-cluster-admin` (dev only), then
   `app-namespace`, `aks-node-pools`, `aks`. Type the target exactly to confirm,
   e.g. `dev/aks`. Helm needs the pipeline's Cluster Admin role to uninstall, so
   `platform` goes first.
3. Check in the Azure portal that the cluster and its `MC_...` resource group are gone.

Deleting the namespace also deletes the app and its public IP. This stops almost
all of the cost. The registry (`acr`, about $0.17 a day) can go the same way, but
**its images are deleted with it**. Networks, identities and roles are free and
can stay. Never delete `rg-tfstate-eus2`: without the state, Terraform no longer
knows what it created.

## Troubleshooting

Start with the failed run: Actions > the run > the red step, and look for the
first `Error:`. Fix the cause with a pull request, then run plan again. Units that
already succeeded are kept, so apply continues where it stopped.

| Problem | Cause | Fix |
|---|---|---|
| A VM size isn't available, or its quota is 0 (`Standard_D2pls_v5` here) | Not every size is offered to every subscription | Check with `az vm list-skus --location eastus2 --size Standard_D2pls --all -o table`. We use the same shape in v7 |
| Not enough vCPU quota | Both clusters together use all 10 vCPUs of the default limit | Portal > Quotas > Compute: raise Total Regional vCPUs **and** the VM family |
| `LocationRequired` on the managed namespace | The module didn't send a location | Modules v0.2.1 |
| The namespace's CPU limit is rejected | Azure only accepts millicores | `cpu_limit = "1000m"` in `env.hcl`, not `"1"` |
| `AnotherOperationInProgress` (409) | Azure is still changing the same network | Nothing: Terragrunt waits 20 seconds and tries again, up to 5 times |
| A rerun fails with an error you already fixed | The pull request was approved but not merged, so `main` still has the old code | Merge it, then check the commit shown in the run |
| Azure sign-in fails | The job's OIDC subject doesn't match the federated credential | These repositories use GitHub's immutable subject format, which includes ID numbers. Run `./bootstrap/oidc-setup.sh --check` |
| `kubectl get nodes` is `Forbidden` | The student-aks-cluster-admin role doesn't exist yet, or your kubeconfig is old | Apply with **Deploy AKS**, then run `az aks get-credentials` again (see [Platform tools](#platform-tools-dev)) |
| Helm says `Forbidden` on the first apply | Azure takes a few minutes to pass a new role on to the cluster | Wait 5 minutes and run apply again |
| Plan fails in `platform/` with the cluster not found | The Helm units read the cluster to sign in, so they can't plan while AKS doesn't exist | Expected after AKS is destroyed |

## Platform tools (dev)

Terraform installs only ArgoCD. ArgoCD then installs everything in
[`gitops/dev`](gitops/dev/README.md) from Git, so its screen shows every app in
the cluster. No public IPs are added: open the screens with a tunnel from your
laptop.

```bash
az aks get-credentials -g rg-espinoza-dev-eus2 -n aks-espinoza-dev-eus2 --overwrite-existing
kubelogin convert-kubeconfig -l azurecli

kubectl get nodes
kubectl get applications -n argocd
kubectl get pods -n monitoring

# ArgoCD: https://localhost:8080 (self-signed certificate), user admin
kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d; echo
kubectl port-forward -n argocd svc/argocd-server 8080:443

# Grafana: http://localhost:3000, user admin
kubectl -n monitoring get secret kps-grafana -o jsonpath='{.data.admin-password}' | base64 -d; echo
kubectl port-forward -n monitoring svc/kps-grafana 3000:80
```

The passwords are generated inside the cluster and never stored in Git. In
Grafana, **Explore → Loki** with `{namespace="python-demo-app"}` shows the app's
logs, **Explore → Prometheus** shows metrics, and **Dashboards** has the
chart's ready-made Kubernetes dashboards. The **Watchdog** alert is always
firing on purpose: it proves the alert pipeline works.

The monitoring pods run only on `obspool` (nodeSelector + toleration);
`kubectl get pods -n monitoring -o wide` shows the node of each.

**First apply:** the pipeline's Cluster Admin role must exist before Helm can
install, so apply `role-assignments` first (with Deploy AKS), then `.`.

## Governance

Every change reaches `main` through a reviewed pull request.

| Control | How |
|---|---|
| No direct pushes to `main` | Ruleset on `main`: changes only through pull requests |
| At least one approval | Ruleset: 1 approval, from a code owner. Authors can't approve their own pull request |
| Required CI checks | Ruleset: the `ci / lint` check must pass on the latest commit |
| No force pushes or deletion of `main` | Ruleset: both blocked |
| Code owners | [`.github/CODEOWNERS`](.github/CODEOWNERS): `@espinoza1285` and `@Jlopez0114` review each other's changes |
| One merge strategy | Squash merge only, so each pull request is one commit on `main` |
| Tidy branches | Branches are deleted automatically after merging |
| Production deployments | The `prod` environment accepts only `main` |
| Manual approval for production | `prod` needs a required reviewer to approve each run, and admins can't bypass it |

Environment secrets hold the Azure IDs. Each workflow job can read only the
secrets of the environment it runs in, and only after any approval.

### Restrictions of the GitHub Free plan

The organization uses GitHub Free. Everything above works because the
repositories are **public**. On GitHub Free, these features are not available
for private repositories:

- Branch protection, rulesets and code owners
- Environments, environment secrets and deployment branches
- Required reviewers on environments

Making this repository private would remove every control in this section.
The upgrade needed would be GitHub Team, or GitHub Pro for a personal account.
A public repository is safe here because it contains no secrets: the Azure IDs
are environment secrets, and sign-in uses OIDC with no client secret.

Other limits:

- Nobody can approve their own pull request, so the approval rule needs at
  least two people with write access.
- An environment can have at most six required reviewers.

## Bootstrap (one time, by hand)

The pipeline can't create the storage it keeps its state in, or the identity it
signs in with. A person sets these up once:

1. **State storage (Azure portal):** resource group `rg-tfstate-eus2` (delete lock), storage
   account `sttfstate7quzmeus2` (access keys disabled, versioning, 30-day soft
   delete), containers `tfstate-dev` and `tfstate-prod`.
2. **Pipeline identities (`./bootstrap/oidc-setup.sh`):** app registrations `gh-terraform-live-dev` and
   `gh-terraform-live-prod`. Neither has a client secret.

| Each identity has | Scope |
|---|---|
| Federated credential | Only jobs of this repo in its own GitHub environment |
| Contributor | Subscription |
| Role Based Access Control Administrator | Subscription, limited by a condition to assigning Network Contributor, AcrPull, Managed Identity Operator (for AKS), and AcrPush, AKS Namespace User, AKS RBAC Writer (for the app pipeline), and AKS RBAC Cluster Admin (for the student and this pipeline) |
| Storage Blob Data Contributor | Its own state container only |

GitHub environments `dev` and `prod` hold `AZURE_CLIENT_ID`, `AZURE_TENANT_ID`
and `AZURE_SUBSCRIPTION_ID` as secrets, and `INFRA_PRINCIPAL_ID` (the
pipeline identity) and `STUDENT_PRINCIPAL_ID` (the person who ran the script) as
variables, so no object ID is written in this public repo. `prod` allows only
`main` and requires approval.

**Known limit:** dev and prod share one subscription, so each identity's
Contributor role also covers the other environment's resources. Separate
subscriptions would isolate them fully.
