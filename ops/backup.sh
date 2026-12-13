#!/usr/bin/env bash
set -euo pipefail
[[ $# -eq 0 ]] || { echo 'Usage: bash ops/backup.sh' >&2; exit 2; }
source "$(dirname "$0")/cluster-env.sh"
BUCKET=$(terraform -chdir=terraform output -raw backups_bucket)
IMAGE=$("${SSH[@]}" "sudo k3s kubectl -n $NS get deployment $NS-app -o jsonpath='{.spec.template.spec.containers[0].image}'")
REGISTRY=$(terraform -chdir=terraform output -raw registry)
"${SSH[@]}" "sudo python3 - '${REGISTRY%%/*}'" < ops/sync-secrets.py
sed -e "s|__APP_IMAGE__|$IMAGE|g" -e "s|__BACKUP_BUCKET__|$BUCKET|g" k8s/backup.yaml | "${SSH[@]}" 'sudo k3s kubectl apply -f -'
JOB="$NS-backup-$(date +%s)"
"${SSH[@]}" "sudo k3s kubectl -n $NS create job --from=cronjob/$NS-backup $JOB"
if ! "${SSH[@]}" "sudo k3s kubectl -n $NS wait --for=condition=complete job/$JOB --timeout=360s"; then
  "${SSH[@]}" "sudo k3s kubectl -n $NS describe job/$JOB; sudo k3s kubectl -n $NS logs job/$JOB --all-containers=true" || true
  exit 1
fi
"${SSH[@]}" "sudo k3s kubectl -n $NS logs job/$JOB --all-containers=true; sudo k3s kubectl -n $NS get cronjob,job"
aws s3 ls "s3://$BUCKET/postgresql/"
