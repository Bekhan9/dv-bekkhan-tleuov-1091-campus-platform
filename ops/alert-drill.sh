#!/usr/bin/env bash
set -euo pipefail
source "$(dirname "$0")/cluster-env.sh"
remote="sudo k3s kubectl -n $NS"
target="deployment/$NS-pod-metrics"
restore_exporter() {
  "${SSH[@]}" -n "$remote scale $target --replicas=1 && $remote rollout status $target --timeout=120s"
}
"${SSH[@]}" -n "$remote rollout status $target --timeout=60s"
trap restore_exporter EXIT
trap 'exit 130' INT TERM
"${SSH[@]}" -n "$remote scale $target --replicas=0"
echo 'Watch PodMetricsUnavailable on http://127.0.0.1:19091/alerts. Restoring in 100 seconds.'
sleep 100
