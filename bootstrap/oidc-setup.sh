#!/usr/bin/env bash
# One-time setup that lets GitHub Actions sign in to Azure without a password.
# The pipeline can't create the identity it signs in with, so a person runs this
# once. Safe to run again: anything that already exists is kept.
#
#   ./bootstrap/oidc-setup.sh --check   show what exists; changes nothing
#   ./bootstrap/oidc-setup.sh           show the plan, ask, then create
#
# For each environment (dev and prod) it creates:
#   - an app registration with a service principal and NO client secret
#   - a federated credential that trusts only this repo's jobs in that GitHub
#     environment
#   - Contributor on the subscription (create resources; can't grant access or
#     remove locks)
#   - Role Based Access Control Administrator on the subscription, limited by a
#     condition to the roles in ASSIGNABLE_ROLES (re-running updates the condition
#     when that list changes)
#   - Storage Blob Data Contributor on that environment's state container only
#   - the AZURE_* secrets in the GitHub environment
#   - two GitHub environment variables, so no object ID is written in the repo:
#     INFRA_PRINCIPAL_ID (this identity) and STUDENT_PRINCIPAL_ID (the person
#     running this script). Terraform uses them to grant AKS Cluster Admin.
set -euo pipefail

SUBSCRIPTION_NAME="Espinoza-test"
GITHUB_REPO="Espinoza1285ORG/terraform-azure-live"
STATE_RESOURCE_GROUP="rg-tfstate-eus2"
STATE_ACCOUNT="sttfstate7quzmeus2"
ENVIRONMENTS=(dev prod)
# The only roles the pipeline may hand out:
#   - AKS needs: Network Contributor, AcrPull, Managed Identity Operator
#   - the python-demo-app pipeline needs: AcrPush (push images), and on the app's
#     managed namespace only: AKS Namespace User (sign in) + AKS RBAC Writer (deploy)
#   - Phase 2: AKS RBAC Cluster Admin on the cluster, for the student and for this
#     pipeline (Helm needs cluster-wide rights to install ArgoCD)
ASSIGNABLE_ROLES=(
  "Network Contributor"
  "AcrPull"
  "Managed Identity Operator"
  "AcrPush"
  "Azure Kubernetes Service Namespace User"
  "Azure Kubernetes Service RBAC Writer"
  "Azure Kubernetes Service RBAC Cluster Admin"
)
ISSUER="https://token.actions.githubusercontent.com"
AUDIENCE="api://AzureADTokenExchange"

CHECK_ONLY=false
case "${1:-}" in
  "") ;;
  --check) CHECK_ONLY=true ;;
  *) echo "Usage: $0 [--check]" >&2; exit 2 ;;
esac

die() { echo "ERROR: $1" >&2; exit 1; }

# New identities take a little while to appear everywhere in Azure.
retry() {
  local n=1
  until "$@"; do
    if (( n >= 8 )); then die "still failing after $n tries: $1 $2 $3"; fi
    echo "   not ready yet, trying again in 15s ($n/8)" >&2
    sleep 15
    n=$((n + 1))
  done
}

# --- Checks (read-only) ---------------------------------------------------------
for tool in az gh jq; do
  command -v "$tool" >/dev/null || die "$tool is not installed."
done
SUBSCRIPTION_ID=$(az account show --subscription "$SUBSCRIPTION_NAME" --query id -o tsv)
TENANT_ID=$(az account show --subscription "$SUBSCRIPTION_NAME" --query tenantId -o tsv)
[[ "$(az account show --query id -o tsv)" == "$SUBSCRIPTION_ID" ]] \
  || die "the active subscription is not $SUBSCRIPTION_NAME. Run: az account set --subscription $SUBSCRIPTION_NAME"
SUB_SCOPE="/subscriptions/$SUBSCRIPTION_ID"
# The person running this script is the student who gets AKS Cluster Admin.
STUDENT_OID=$(az ad signed-in-user show --query id -o tsv 2>/dev/null) \
  || die "sign in with your own user account (az login), not a service principal."

STATE_ACCOUNT_ID=$(az storage account show --name "$STATE_ACCOUNT" --resource-group "$STATE_RESOURCE_GROUP" --query id -o tsv)

# Ask GitHub for the exact identity format it sends for this repo. Newer repos
# include ID numbers (repo:org@123/name@456), and Azure needs an exact match.
[[ "$(gh api "repos/$GITHUB_REPO/actions/oidc/customization/sub" --jq .use_default)" == "true" ]] \
  || die "$GITHUB_REPO uses a custom OIDC subject; this script expects the default one."
SUBJECT_PREFIX=$(gh api "repos/$GITHUB_REPO/actions/oidc/customization/sub" --jq '.sub_claim_prefix // empty')
[[ "$SUBJECT_PREFIX" == repo:* ]] || die "GitHub did not return the OIDC subject prefix."

for env in "${ENVIRONMENTS[@]}"; do
  gh api "repos/$GITHUB_REPO/environments/$env" --silent || die "GitHub environment $env does not exist."
  [[ "$(az storage container-rm exists --storage-account "$STATE_ACCOUNT" --resource-group "$STATE_RESOURCE_GROUP" --name "tfstate-$env" --query exists -o tsv)" == "true" ]] \
    || die "container tfstate-$env does not exist."
done

# prod must keep its two protections before it is given a working identity.
[[ "$(gh api "repos/$GITHUB_REPO/environments/prod" --jq '[.protection_rules[] | select(.type=="required_reviewers")] | length')" != "0" ]] \
  || die "the prod environment has no required reviewer."
[[ "$(gh api "repos/$GITHUB_REPO/environments/prod/deployment-branch-policies" --jq '[.branch_policies[].name] | join(",")')" == "main" ]] \
  || die "the prod environment must allow only the main branch."

ROLE_IDS=()
for role in "${ASSIGNABLE_ROLES[@]}"; do
  id=$(az role definition list --name "$role" --query "[0].name" -o tsv)
  [[ "$id" =~ ^[0-9a-f-]{36}$ ]] || die "could not find the role $role."
  ROLE_IDS+=("$id")
done
ALLOWED=$(IFS=,; echo "{${ROLE_IDS[*]}}")
# Creating or deleting role assignments works only for the roles listed above.
CONDITION="((!(ActionMatches{'Microsoft.Authorization/roleAssignments/write'})) OR (@Request[Microsoft.Authorization/roleAssignments:RoleDefinitionId] ForAnyOfAnyValues:GuidEquals $ALLOWED)) AND ((!(ActionMatches{'Microsoft.Authorization/roleAssignments/delete'})) OR (@Resource[Microsoft.Authorization/roleAssignments:RoleDefinitionId] ForAnyOfAnyValues:GuidEquals $ALLOWED))"

echo "Azure subscription: $SUBSCRIPTION_NAME"
echo "GitHub repo:        $GITHUB_REPO"
for env in "${ENVIRONMENTS[@]}"; do
  name="gh-terraform-live-$env"
  count=$(az ad app list --filter "displayName eq '$name'" --query "length(@)" -o tsv)
  (( count <= 1 )) || die "there are $count app registrations called $name; remove the extras first."
  echo
  echo "[$env] $name ($([[ "$count" == "1" ]] && echo "already exists, kept" || echo "will be created"))"
  echo "   trusts        $SUBJECT_PREFIX:environment:$env"
  echo "   Contributor   whole subscription"
  echo "   RBAC Admin    whole subscription, only for: $(IFS=,; echo "${ASSIGNABLE_ROLES[*]}")"
  echo "   Blob Data     container tfstate-$env only"
  echo "   GitHub        AZURE_CLIENT_ID, AZURE_TENANT_ID, AZURE_SUBSCRIPTION_ID secrets;"
  echo "                 INFRA_PRINCIPAL_ID and STUDENT_PRINCIPAL_ID variables"
done
echo
echo "Student (you): $(az ad signed-in-user show --query displayName -o tsv)"
echo
echo "Cost: free. No client secret is created."

if [[ "$CHECK_ONLY" == "true" ]]; then
  echo "Check only: nothing was changed."
  exit 0
fi

read -r -p "Type yes to continue: " answer
[[ "$answer" == "yes" ]] || { echo "Cancelled. Nothing was changed."; exit 0; }

# --- Create ---------------------------------------------------------------------
assign() { # assign <principal-object-id> <role> <scope> [condition]
  local oid=$1 role=$2 scope=$3 condition=${4:-} current
  current=$(az role assignment list --scope "$scope" \
    --query "[?principalId=='$oid' && roleDefinitionName=='$role' && scope=='$scope'] | [0]" -o json)
  if [[ -n "$current" && "$current" != "null" ]]; then
    # Already assigned. If the condition (the list of allowed roles) changed,
    # update it in place instead of creating a second assignment.
    if [[ -n "$condition" && "$(jq -r '.condition // ""' <<<"$current")" != "$condition" ]]; then
      retry az role assignment update --output none --role-assignment \
        "$(jq -c --arg c "$condition" '.condition = $c | .conditionVersion = "2.0"' <<<"$current")"
      echo "   ~ $role (allowed roles updated)"
    else
      echo "   = $role (already assigned)"
    fi
    return
  fi
  local args=(--assignee-object-id "$oid" --assignee-principal-type ServicePrincipal --role "$role" --scope "$scope" --output none)
  if [[ -n "$condition" ]]; then
    args+=(--condition "$condition" --condition-version "2.0")
  fi
  retry az role assignment create "${args[@]}"
  echo "   + $role"
}

for env in "${ENVIRONMENTS[@]}"; do
  name="gh-terraform-live-$env"
  subject="$SUBJECT_PREFIX:environment:$env"
  echo
  echo "[$env] $name"

  app_id=$(az ad app list --filter "displayName eq '$name'" --query "[0].appId" -o tsv)
  if [[ -z "$app_id" ]]; then
    app_id=$(az ad app create --display-name "$name" --sign-in-audience AzureADMyOrg --query appId -o tsv)
    echo "   + app registration"
  fi

  sp_oid=$(az ad sp list --filter "appId eq '$app_id'" --query "[0].id" -o tsv)
  if [[ -z "$sp_oid" ]]; then
    sp_oid=$(retry az ad sp create --id "$app_id" --query id -o tsv)
    echo "   + service principal"
  fi

  trusted=$(retry az ad app federated-credential list --id "$app_id" --query "[?subject=='$subject'] | length(@)" -o tsv)
  if [[ "$trusted" == "0" ]]; then
    params=$(printf '{"name":"github-live-%s","issuer":"%s","subject":"%s","audiences":["%s"]}' "$env" "$ISSUER" "$subject" "$AUDIENCE")
    retry az ad app federated-credential create --id "$app_id" --parameters "$params" --output none
    echo "   + federated credential"
  fi

  assign "$sp_oid" "Contributor" "$SUB_SCOPE"
  assign "$sp_oid" "Role Based Access Control Administrator" "$SUB_SCOPE" "$CONDITION"
  assign "$sp_oid" "Storage Blob Data Contributor" "$STATE_ACCOUNT_ID/blobServices/default/containers/tfstate-$env"

  # IDs, not passwords. Stored as secrets so they are masked in public logs.
  printf '%s' "$app_id" | gh secret set AZURE_CLIENT_ID --env "$env" --repo "$GITHUB_REPO"
  printf '%s' "$TENANT_ID" | gh secret set AZURE_TENANT_ID --env "$env" --repo "$GITHUB_REPO"
  printf '%s' "$SUBSCRIPTION_ID" | gh secret set AZURE_SUBSCRIPTION_ID --env "$env" --repo "$GITHUB_REPO"
  # Object IDs for role assignments. Not secret, but kept out of the public repo.
  gh variable set INFRA_PRINCIPAL_ID --env "$env" --repo "$GITHUB_REPO" --body "$sp_oid"
  gh variable set STUDENT_PRINCIPAL_ID --env "$env" --repo "$GITHUB_REPO" --body "$STUDENT_OID"
done

echo
echo "Done. GitHub Actions can sign in to Azure from the dev and prod environments."
