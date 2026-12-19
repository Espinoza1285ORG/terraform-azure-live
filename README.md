# terraform-azure-live

The real Azure environments, built with Terragrunt from the versioned modules in
[terraform-azure-modules](https://github.com/Espinoza1285ORG/terraform-azure-modules).

See [docs/architecture.md](docs/architecture.md) for how the resources fit together.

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
| `dev/app-namespace/` | The app's AKS managed namespace, the app pipeline's two roles on it (sign in, deploy), and the student's role to use `kubectl` there. Only created when **Deploy AKS** is ticked |

`prod/` has the same units and recipes, with its own `env.hcl`: VNet
`10.20.0.0/16`, a route that drops traffic to dev, and AKS with 1 system
and 2 app machines in zones 1 and 2 on the Standard tier. Prod is defined in code and planned, but
only created when needed. It runs only from `main`, and every run waits for a
required reviewer. Prod's `app-deployer` also gets AcrPull on the **dev**
registry (`acr/app-deployer-acr-pull-dev`), so it can promote tested images; the
dev registry must exist first.

## Deploying

Azure resources are created only by GitHub Actions, never from a laptop. In the
**Actions** tab there are two workflows, each with its own **Run workflow** button:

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
it only when you need the cluster, and destroy `aks` when you are done:
AKS is billed every hour it exists. To remove only the cluster, run destroy
three times, in this order: `app-namespace`, `aks-node-pools`, `aks`. The registry
can be handled the same way with directory `acr`.

Run plan and read it before running apply: apply makes a fresh plan and carries
it out without stopping for confirmation. Both call
[github-reusable-workflows](https://github.com/Espinoza1285ORG/github-reusable-workflows),
which rejects invalid choices before anything signs in to Azure.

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
| Role Based Access Control Administrator | Subscription, limited by a condition to assigning Network Contributor, AcrPull, Managed Identity Operator (for AKS), and AcrPush, AKS Namespace User, AKS RBAC Writer (for the app pipeline) |
| Storage Blob Data Contributor | Its own state container only |

GitHub environments `dev` and `prod` hold `AZURE_CLIENT_ID`, `AZURE_TENANT_ID`
and `AZURE_SUBSCRIPTION_ID`. `prod` allows only `main` and requires approval.

**Known limit:** dev and prod share one subscription, so each identity's
Contributor role also covers the other environment's resources. Separate
subscriptions would isolate them fully.
