#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/cluster-env.sh"
echo 'Prometheus: http://127.0.0.1:19091 | Grafana: http://127.0.0.1:13001'
ssh -o StrictHostKeyChecking=accept-new -i "$HOME/.ssh/devops-final-1091" -o ExitOnForwardFailure=yes -L 19091:127.0.0.1:19091 -L 13001:127.0.0.1:13001 "ubuntu@$SERVER_IP" "sudo bash -c 'k3s kubectl -n $NS port-forward svc/$NS-prometheus 19091:9090 >/dev/null 2>&1 & p=\$!; trap \"kill \$p 2>/dev/null || true\" EXIT; k3s kubectl -n $NS port-forward svc/$NS-grafana 13001:3000'"
