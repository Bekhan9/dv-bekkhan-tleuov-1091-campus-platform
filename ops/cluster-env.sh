#!/usr/bin/env bash
# Source this helper from operations scripts; refresh the live public IP from AWS.
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/.."
export AWS_SHARED_CREDENTIALS_FILE="${AWS_SHARED_CREDENTIALS_FILE:-$HOME/.aws/devops-final/credentials}"
export AWS_CONFIG_FILE="${AWS_CONFIG_FILE:-$HOME/.aws/devops-final/config}"
export AWS_PROFILE="${AWS_PROFILE:-devops-terraform}"
export AWS_REGION=us-east-1 AWS_DEFAULT_REGION=us-east-1 AWS_PAGER=""
NS=dv-bekkhan-tleuov-1091
SERVER_ID=$(terraform -chdir=terraform output -json instance_ids | python3 -c 'import json,sys; print(json.load(sys.stdin)[0])')
SERVER_IP=$(aws ec2 describe-instances --instance-ids "$SERVER_ID" --query 'Reservations[0].Instances[0].PublicIpAddress' --output text)
[[ -n "$SERVER_IP" && "$SERVER_IP" != None ]] || { echo 'Start the EC2 instances first.' >&2; exit 1; }
SSH=(ssh -o StrictHostKeyChecking=accept-new -i "$HOME/.ssh/devops-final-1091" "ubuntu@$SERVER_IP")
