#!/usr/bin/env bash
set -euo pipefail

source "$(dirname "$0")/cluster-env.sh"
repo=Bekhan9/dv-bekkhan-tleuov-1091-campus-platform
gh auth status
account=$(aws sts get-caller-identity --query Account --output text)
[[ "$account" == "816079798533" ]] || { echo "Unexpected AWS account"; exit 1; }
terraform -chdir=terraform/cd init
terraform -chdir=terraform/cd validate
oidc="arn:aws:iam::$account:oidc-provider/token.actions.githubusercontent.com"
args=(-var="server_instance_id=$SERVER_ID")
if terraform -chdir=terraform/cd state show 'aws_iam_openid_connect_provider.github[0]' >/dev/null 2>&1; then
  : # This state already owns the provider.
elif error=$(aws iam get-open-id-connect-provider --open-id-connect-provider-arn "$oidc" 2>&1); then
  args+=(-var="existing_oidc_provider_arn=$oidc")
elif [[ "$error" != *NoSuchEntity* ]]; then
  printf '%s\n' "$error" >&2
  exit 1
fi

terraform -chdir=terraform/cd plan "${args[@]}" -out=cd.tfplan
terraform -chdir=terraform/cd show -json cd.tfplan | python3 -c '
import json,sys
if any("delete" in r["change"]["actions"] for r in json.load(sys.stdin).get("resource_changes", [])):
    sys.exit("Destructive change detected. Review the plan first.")
'
terraform -chdir=terraform/cd apply cd.tfplan

"${SSH[@]}" 'set -e
if ! snap list amazon-ssm-agent >/dev/null 2>&1; then
  sudo snap install amazon-ssm-agent --classic
else
  sudo snap refresh amazon-ssm-agent
fi
sudo snap start --enable amazon-ssm-agent
'
for attempt in $(seq 1 24); do
  status=$(aws ssm describe-instance-information \
    --filters "Key=InstanceIds,Values=$SERVER_ID" \
    --query 'InstanceInformationList[0].PingStatus' --output text)
  [[ "$status" != Online ]] || break
  sleep 5
done
[[ "$status" == Online ]] || { echo "SSM agent status: $status" >&2; exit 1; }
gh variable set FORUM_SERVER_ID --repo "$repo" --body "$SERVER_ID"
gh variable set FORUM_MAIN_ROLE_ARN --repo "$repo" --body "$(terraform -chdir=terraform/cd output -raw main_role_arn)"
gh variable set FORUM_PROD_ROLE_ARN --repo "$repo" --body "$(terraform -chdir=terraform/cd output -raw prod_role_arn)"
