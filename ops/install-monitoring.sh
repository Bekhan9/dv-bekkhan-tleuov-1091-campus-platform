#!/usr/bin/env bash
set -euo pipefail
[[ $# -eq 0 ]] || { echo 'Usage: bash ops/install-monitoring.sh' >&2; exit 2; }
source "$(dirname "$0")/cluster-env.sh"
bash ops/seed-grafana.sh
"${SSH[@]}" "sudo bash -s" <<'REMOTE'
set -euo pipefail
P=dv-bekkhan-tleuov-1091
aws ssm get-parameter --region us-east-1 --name "/$P/monitoring/grafana" --with-decryption --query Parameter.Value --output json | python3 -c 'import json,sys,base64; p="dv-bekkhan-tleuov-1091"; print(json.dumps({"apiVersion":"v1","kind":"Secret","metadata":{"name":p+"-grafana-auth","namespace":p},"type":"Opaque","data":{"password":base64.b64encode(json.load(sys.stdin).encode()).decode()}}))' | k3s kubectl apply --server-side -f -
REMOTE
"${SSH[@]}" 'sudo k3s kubectl apply -f -' < monitoring/stack.yaml
for service in prometheus postgres-exporter grafana; do
  "${SSH[@]}" "sudo k3s kubectl -n $NS rollout status deployment/$NS-$service --timeout=300s"
done
"${SSH[@]}" "sudo k3s kubectl -n $NS rollout status daemonset/$NS-node-exporter --timeout=300s; sudo k3s kubectl -n $NS get pods,svc,pvc"
