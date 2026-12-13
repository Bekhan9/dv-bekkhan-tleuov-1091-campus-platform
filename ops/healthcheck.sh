#!/usr/bin/env bash
set -euo pipefail
[[ $# -le 1 ]] || { echo 'Usage: bash ops/healthcheck.sh [URL]' >&2; exit 2; }
source "$(dirname "$0")/cluster-env.sh"
URL=${1:-http://$SERVER_IP}
for path in healthz readyz info; do
  echo "=== $path ==="
  curl --fail --silent --show-error --max-time 10 "$URL/$path" | python3 -m json.tool
done
"${SSH[@]}" "sudo k3s kubectl get nodes; sudo k3s kubectl -n $NS get pods,hpa,pvc,cronjob"
