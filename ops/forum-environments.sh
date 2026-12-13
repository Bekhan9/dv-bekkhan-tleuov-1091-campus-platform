#!/usr/bin/env bash
set -euo pipefail
repo=Bekhan9/dv-bekkhan-tleuov-1091-campus-platform
api="repos/$repo/environments"
for env in main prod; do
  existing=$(gh api "$api" --jq ".environments[] | select(.name == \"$env\") | .name")
  if [[ -z "$existing" ]]; then
    if [[ "$env" == prod ]]; then
      config='{"reviewers":[{"type":"User","id":233698482}],"deployment_branch_policy":{"protected_branches":false,"custom_branch_policies":true}}'
    else
      config='{"deployment_branch_policy":{"protected_branches":false,"custom_branch_policies":true}}'
    fi
    gh api --method PUT "$api/$env" --input - --silent <<<"$config"
  fi
  [[ "$(gh api "$api/$env" --jq '.deployment_branch_policy.custom_branch_policies')" == true ]] || {
    echo "Check selected branches in GitHub Settings > Environments > $env"
    exit 1
  }
  if [[ "$env" == prod ]]; then
    gh api "$api/prod" --jq '.protection_rules[].type' | grep -qx required_reviewers || {
      echo "Configure required reviewers for prod first"; exit 1
    }
  fi
  policies=$(gh api "$api/$env/deployment-branch-policies" --jq '.branch_policies[] | .type + ":" + .name')
  while IFS= read -r rule; do
    [[ -z "$rule" || "$rule" == branch:main || ( "$env" == prod && "$rule" == 'tag:v*' ) ]] || {
      echo "Review existing rule $rule on $env"; exit 1
    }
  done <<<"$policies"
  if ! grep -Fxq 'branch:main' <<<"$policies"; then
    gh api --method POST "$api/$env/deployment-branch-policies" -f name=main -f type=branch --silent
  fi
  if [[ "$env" == prod ]] && ! grep -Fxq 'tag:v*' <<<"$policies"; then
    gh api --method POST "$api/$env/deployment-branch-policies" -f 'name=v*' -f type=tag --silent
  fi
  echo "Configured $env"
done
