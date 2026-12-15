#!/usr/bin/env bash
# Tests for validate-target.sh. Run from anywhere; needs no Azure access.
set -uo pipefail

script="$(cd "$(dirname "$0")" && pwd)/validate-target.sh"
workspace=$(mktemp -d)
trap 'rm -rf "$workspace"' EXIT

# A small stand-in for the repository: one unit per environment, plus a folder
# that exists but contains no unit.
mkdir -p "$workspace"/{dev,prod}/resource-group "$workspace/dev/empty"
touch "$workspace"/{dev,prod}/resource-group/terragrunt.hcl
cd "$workspace" || exit 1

main=refs/heads/main
feature=refs/heads/feature/x
passed=0
failed=0

report() { # report <true|false> <description> <output>
  if [[ "$1" == "true" ]]; then
    passed=$((passed + 1))
    echo "PASS  $2"
  else
    failed=$((failed + 1))
    echo "FAIL  $2 (got: $3)"
  fi
}

# accepts <description> <environment> <operation> <directory> <ref> <expected target>
accepts() {
  local out ok=false
  if out=$(ENVIRONMENT=$2 OPERATION=$3 DIRECTORY=$4 GIT_REF=$5 "$script" 2>&1) && [[ "$out" == "$6" ]]; then ok=true; fi
  report "$ok" "accepts $1" "$out"
}

# rejects <description> <environment> <operation> <directory> <ref> <expected message part>
# Checking the message proves it was rejected for the right reason.
rejects() {
  local out ok=true
  if out=$(ENVIRONMENT=$2 OPERATION=$3 DIRECTORY=$4 GIT_REF=$5 "$script" 2>&1); then ok=false; fi
  [[ "$out" == *"$6"* ]] || ok=false
  report "$ok" "rejects $1" "$out"
}

accepts "one dev unit from a feature branch" dev plan resource-group "$feature" dev/resource-group
accepts "a trailing slash" dev apply resource-group/ "$main" dev/resource-group
accepts "the whole dev environment" dev plan . "$feature" dev
accepts "prod from main" prod plan resource-group "$main" prod/resource-group

rejects "prod plan from a feature branch" prod plan resource-group "$feature" "only be deployed from the main branch"
rejects "prod apply from a tag called main" prod apply resource-group refs/tags/main "only be deployed from the main branch"
rejects "an unknown environment" staging plan resource-group "$main" "Environment must be"
rejects "an unknown operation" dev destroy resource-group "$main" "Operation must be"
rejects "the environment inside the directory" dev plan dev/resource-group "$main" "Leave the environment out"
rejects "the other environment's directory" dev plan prod/resource-group "$main" "Leave the environment out"
rejects "a path that climbs out" dev plan ../prod/resource-group "$main" "Directory must look like"
rejects "an absolute path" dev plan /etc "$main" "Directory must look like"
rejects "an empty directory value" dev plan "" "$main" "Directory must look like"
rejects "a second shell command" dev plan "resource-group; id" "$main" "Directory must look like"
# shellcheck disable=SC2016 # the literal text is the point: it must not run
rejects "a command substitution" dev plan '$(id)' "$main" "Directory must look like"
rejects "a folder that does not exist" dev plan network/vnet "$main" "does not exist"
rejects "a folder without units" dev plan empty "$main" "contains no Terragrunt units"

echo
echo "$passed passed, $failed failed"
[[ "$failed" == "0" ]]
