#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."

export AWS_PAGER=""

[[ "${AWS_REGION:?}" == us-east-1 ]] || {
  echo "This installation uses us-east-1" >&2
  exit 1
}

[[ "$(aws sts get-caller-identity --query Account --output text)" == "${EXPECTED_ACCOUNT:?}" ]] || {
  echo "Terraform and CLI accounts differ" >&2
  exit 1
}

python3 ops/seed-secrets.py
bash ops/seed-grafana.sh
