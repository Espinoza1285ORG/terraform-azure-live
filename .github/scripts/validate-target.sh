#!/usr/bin/env bash
# Checks the choices made in "Run workflow" BEFORE anything signs in to Azure.
# Input (environment variables): ENVIRONMENT, OPERATION, DIRECTORY, GIT_REF.
# On success prints the folder to run in, e.g. "dev/resource-group".
# Run from the repository root.
set -euo pipefail

fail() {
  echo "::error::$1" >&2
  exit 1
}

case "$ENVIRONMENT" in
  dev | prod) ;;
  *) fail "Environment must be dev or prod." ;;
esac

case "$OPERATION" in
  plan | apply) ;;
  *) fail "Operation must be plan or apply." ;;
esac

if [[ "$ENVIRONMENT" == "prod" && "$GIT_REF" != "refs/heads/main" ]]; then
  fail "prod can only be deployed from the main branch."
fi

# "resource-group/" and "resource-group" mean the same thing.
directory="${DIRECTORY%/}"

if [[ "$directory" == "." ]]; then
  target="$ENVIRONMENT"
else
  # Only lowercase names separated by single slashes: no "..", spaces, absolute
  # paths or shell characters.
  if [[ ! "$directory" =~ ^[a-z0-9][a-z0-9-]*(/[a-z0-9][a-z0-9-]*)*$ ]]; then
    fail "Directory must look like resource-group or network/vnet, or . for the whole environment."
  fi
  # The environment comes only from its own dropdown, so the two can't disagree.
  case "$directory" in
    dev | dev/* | prod | prod/*)
      fail "Leave the environment out of the directory: use resource-group, not dev/resource-group."
      ;;
  esac
  target="$ENVIRONMENT/$directory"
fi

[[ -d "$target" ]] || fail "Directory $target does not exist on this branch."

if [[ -z "$(find "$target" -name terragrunt.hcl -not -path '*/.terragrunt-cache/*' -print -quit)" ]]; then
  fail "Directory $target contains no Terragrunt units."
fi

echo "$target"
