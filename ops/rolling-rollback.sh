#!/usr/bin/env bash
set -euo pipefail

source "$(dirname "$0")/cluster-env.sh"

mkdir -p "$HOME/Desktop/forum-evidence"

LOG="$HOME/Desktop/forum-evidence/rollback-$(date +%Y%m%d-%H%M%S).txt"

"${SSH[@]}" "bash -s -- '$NS'" <<'REMOTE' | tee "$LOG"
set -euo pipefail

NS="$1"
APP="$NS-app"
URL="http://10.178.1.10"
TEST_VERSION="rolling-test-$(date +%s)"
RESULT=$(mktemp)
CHANGED=0
PROBE_PID=""

k() {
  sudo k3s kubectl -n "$NS" "$@"
}

version() {
  curl -fsS --max-time 5 "$URL/info" |
    python3 -c 'import json,sys; print(json.load(sys.stdin)["version"])'
}

current_env() {
  k get deployment "$APP" \
    -o jsonpath='{.spec.template.spec.containers[?(@.name=="app")].env[?(@.name=="APP_VERSION")].value}'
}

cleanup() {
  if [[ "$CHANGED" == "1" ]] &&
     [[ "$(current_env)" == "$TEST_VERSION" ]]; then
    echo "Restoring original revision..."
    k rollout undo deployment/"$APP" --to-revision="$OLD_REV" || true
    k rollout status deployment/"$APP" --timeout=180s || true
  fi

  if [[ -n "$PROBE_PID" ]]; then
    kill "$PROBE_PID" 2>/dev/null || true
    wait "$PROBE_PID" 2>/dev/null || true
  fi

  echo "========== REQUEST RESULTS =========="
  echo "Successful requests: $(grep -c '^OK' "$RESULT" || true)"
  echo "Failed requests: $(grep -c '^FAIL' "$RESULT" || true)"

  rm -f "$RESULT"
}

trap cleanup EXIT
trap 'exit 130' INT TERM

echo "========== BEFORE UPDATE =========="

k rollout status deployment/"$APP" --timeout=60s
k get pods -l "app=$APP" -o wide

OLD_REV=$(k get deployment "$APP" \
  -o jsonpath='{.metadata.annotations.deployment\.kubernetes\.io/revision}')

OLD_VERSION=$(version)

echo "Original version: $OLD_VERSION"
echo "Original revision: $OLD_REV"

[[ "$OLD_REV" =~ ^[0-9]+$ ]]

curl -fsS --max-time 5 "$URL/info"
echo

k rollout history deployment/"$APP"

(
  while true; do
    if curl -fsS --max-time 2 "$URL/readyz" >/dev/null; then
      echo "OK" >> "$RESULT"
    else
      echo "FAIL" >> "$RESULT"
    fi
    sleep 0.3
  done
) &

PROBE_PID=$!

sleep 3

echo "========== ROLLING UPDATE =========="

CHANGED=1

k set env deployment/"$APP" \
  --containers=app \
  APP_VERSION="$TEST_VERSION"

k rollout status deployment/"$APP" --timeout=180s

echo "========== AFTER UPDATE =========="

k get pods -l "app=$APP" -o wide

curl -fsS --max-time 5 "$URL/info"
echo

k rollout history deployment/"$APP"

echo "Updated version: $(version)"

sleep 8

if [[ "$(current_env)" != "$TEST_VERSION" ]]; then
  echo "Deployment changed externally. Stopping."
  exit 1
fi

echo "========== ROLLBACK STARTED =========="

k rollout undo deployment/"$APP" --to-revision="$OLD_REV"

k rollout status deployment/"$APP" --timeout=180s

echo "========== AFTER ROLLBACK =========="

k get pods -l "app=$APP" -o wide

curl -fsS --max-time 5 "$URL/info"
echo

curl -fsS --max-time 5 "$URL/readyz"
echo

k rollout history deployment/"$APP"

sleep 5

FINAL_VERSION=$(version)

echo "Original version: $OLD_VERSION"
echo "Test version: $TEST_VERSION"
echo "Restored version: $FINAL_VERSION"

if [[ "$FINAL_VERSION" == "$OLD_VERSION" ]]; then
  CHANGED=0
  echo "ROLLBACK SUCCESSFUL"
else
  echo "ROLLBACK VERIFICATION FAILED"
  exit 1
fi

REMOTE

echo "Evidence saved to $LOG"
