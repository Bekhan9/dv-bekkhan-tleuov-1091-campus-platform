#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
P=dv-bekkhan-tleuov-1091
REGISTRY=$(terraform -chdir=terraform output -raw registry)
BUCKET=$(terraform -chdir=terraform output -raw uploads_bucket)
SERVER_ID=$(terraform -chdir=terraform output -json instance_ids | python3 -c 'import json,sys; print(json.load(sys.stdin)[0])')
SERVER_IP=$(aws ec2 describe-instances --instance-ids "$SERVER_ID" --query 'Reservations[0].Instances[0].PublicIpAddress' --output text)
SHA=${1:-$(git rev-parse HEAD)}
[[ "$SHA" =~ ^[a-f0-9]{40}$ ]] || { echo 'Use a full git SHA'; exit 1; }
[[ "$SERVER_IP" != None ]] || { echo 'Start the EC2 instances first'; exit 1; }
SSH=(ssh -o StrictHostKeyChecking=accept-new -i "$HOME/.ssh/devops-final-1091" "ubuntu@$SERVER_IP")
# Namespace, then cloud-managed credentials, then workloads.
"${SSH[@]}" 'sudo k3s kubectl apply -f -' < k8s/namespace.yaml
python3 ops/seed-secrets.py
"${SSH[@]}" "sudo python3 - '${REGISTRY%%/*}'" < ops/sync-secrets.py
"${SSH[@]}" 'sudo k3s kubectl apply -f -' < k8s/databases.yaml
"${SSH[@]}" "sudo k3s kubectl -n $P rollout status statefulset/$P-postgres --timeout=300s && sudo k3s kubectl -n $P rollout status statefulset/$P-clickhouse --timeout=300s"
sed -e "s|__APP_IMAGE__|$REGISTRY:$SHA|g" -e "s|__UPLOAD_BUCKET__|$BUCKET|g" -e "s|__GIT_SHA__|$SHA|g" k8s/workloads.yaml | "${SSH[@]}" 'sudo k3s kubectl apply -f -'
"${SSH[@]}" "sudo k3s kubectl -n $P rollout status deployment/$P-app --timeout=300s"
"${SSH[@]}" "sudo k3s kubectl -n $P get pods,svc,ingress,hpa,pvc -o wide"
echo "App URL: http://$SERVER_IP"
