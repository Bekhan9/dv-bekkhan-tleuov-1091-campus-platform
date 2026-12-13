#!/usr/bin/env bash
set -euo pipefail

source "$(dirname "$0")/cluster-env.sh"

mkdir -p "$HOME/Desktop/forum-evidence"

LOG="$HOME/Desktop/forum-evidence/node-drill-$(date +%Y%m%d-%H%M%S).txt"

"${SSH[@]}" "bash -s -- '$NS'" <<'REMOTE' | tee "$LOG"
set -euo pipefail

NS="$1"
AGENT="$NS-agent"
SERVER="$NS-server"
APP="$NS-app"

k() {
  sudo k3s kubectl -n "$NS" "$@"
}

echo "========== BEFORE NODE DRILL =========="

k get nodes
k get pods -l "app=$APP" -o wide

k wait --for=condition=Ready node/"$SERVER" --timeout=30s
k wait --for=condition=Ready node/"$AGENT" --timeout=30s

if [[ "$(k get node "$AGENT" -o jsonpath='{.spec.unschedulable}')" == "true" ]]; then
  echo "Agent already cordoned. Stopping."
  exit 1
fi

READY=$(k get deployment "$APP" -o jsonpath='{.status.readyReplicas}')

if [[ "$READY" != "2" ]]; then
  echo "Expected two ready replicas."
  exit 1
fi

for NODE in "$AGENT" "$SERVER"; do
  COUNT=$(k get pods -l "app=$APP" --field-selector "spec.nodeName=$NODE" -o name | wc -l)
  if [[ "$COUNT" -ne 1 ]]; then
    echo "Expected one application pod per node."
    exit 1
  fi
done

URL="http://10.178.1.10/readyz"

curl -fsS --max-time 5 "$URL"
echo

RESULT=$(mktemp)

cleanup() {
  echo "========== RESTORING AGENT =========="
  k uncordon "$AGENT" || echo "Check agent status manually"
  if [[ -n "${PROBE_PID:-}" ]]; then
    kill "$PROBE_PID" 2>/dev/null || true
    wait "$PROBE_PID" 2>/dev/null || true
  fi
  echo "Successful checks: $(grep -c '^OK' "$RESULT" || true)"
  echo "Failed checks: $(grep -c '^FAIL' "$RESULT" || true)"
  rm -f "$RESULT"
  k get nodes
}

trap cleanup EXIT
trap 'exit 130' INT TERM

(
  for i in $(seq 1 180); do
    if curl -fsS --max-time 2 "$URL" >/dev/null; then
      echo "OK" >> "$RESULT"
    else
      echo "FAIL" >> "$RESULT"
    fi
    sleep 1
  done
) &

PROBE_PID=$!

echo "========== CORDON AGENT =========="

k cordon "$AGENT"
k get nodes

echo "========== DRAIN APPLICATION POD =========="

k drain "$AGENT" \
  --pod-selector="app=$APP" \
  --ignore-daemonsets \
  --timeout=90s

echo "========== WAITING FOR RECOVERY =========="

for i in $(seq 1 40); do
  COUNT=$(k get pods -l "app=$APP" \
    --field-selector "spec.nodeName=$SERVER" \
    -o jsonpath='{range .items[*]}{.status.conditions[?(@.type=="Ready")].status}{"\n"}{end}' \
    | grep -c '^True$' || true)

  if [[ "$COUNT" -ge 2 ]]; then
    break
  fi

  sleep 2
done

echo "========== AFTER RESCHEDULING =========="

k get nodes
k get pods -l "app=$APP" -o wide

if [[ "$COUNT" -lt 2 ]]; then
  echo "Two ready replicas on server not confirmed."
  exit 1
fi

echo "========== APPLICATION HEALTH =========="

curl -fsS --max-time 5 "$URL"
echo

echo "APPLICATION PODS RESCHEDULED SUCCESSFULLY"

sleep 10
REMOTE

echo "Evidence saved to $LOG"
