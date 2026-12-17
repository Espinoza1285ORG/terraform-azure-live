# terraform-azure-live

The real Azure environments, built with Terragrunt from the versioned modules in
[terraform-azure-modules](https://github.com/Espinoza1285ORG/terraform-azure-modules).

## Layout

| Path | Purpose |
|---|---|
| `common.hcl` | Project-wide values: project name, region, module version |
| `root.hcl` | State storage and Azure provider, shared by every unit |
| `_envcommon/` | One recipe per component type |
| `dev/env.hcl` | Values that belong to dev only |
| `dev/<unit>/` | One component with its own state file |
| `dev/network/` | The 15 network units. The folder name picks the values from `env.hcl` |
| `dev/identities/` | AKS identities, with no passwords |
| `dev/role-assignments/` | The roles those identities get, each on the smallest scope that works |

`prod/` will use the same recipes with its own `env.hcl`.

## Deploying

Azure resources are created only by GitHub Actions, never from a laptop. In the
**Actions** tab there are two workflows, each with its own **Run workflow** button:

| Workflow | Does |
|---|---|
| **Terragrunt plan** | Shows the changes |
| **Terragrunt apply** | Makes the changes |

| Choice | Meaning |
|---|---|
| Use workflow from | Branch to run. Any branch for dev, `main` only for prod |
| Environment | `dev` or `prod` |
| Directory | Folder inside the environment, e.g. `resource-group`, or `.` for all of it |

Run plan and read it before running apply: apply makes a fresh plan and carries
it out without stopping for confirmation. Both call
[github-reusable-workflows](https://github.com/Espinoza1285ORG/github-reusable-workflows),
which rejects invalid choices before anything signs in to Azure.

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
| Role Based Access Control Administrator | Subscription, limited by a condition to assigning Network Contributor, AcrPull and Managed Identity Operator |
| Storage Blob Data Contributor | Its own state container only |

GitHub environments `dev` and `prod` hold `AZURE_CLIENT_ID`, `AZURE_TENANT_ID`
and `AZURE_SUBSCRIPTION_ID`. `prod` allows only `main` and requires approval.

**Known limit:** dev and prod share one subscription, so each identity's
Contributor role also covers the other environment's resources. Separate
subscriptions would isolate them fully.
