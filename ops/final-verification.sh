#!/usr/bin/env bash
set -euo pipefail

source ops/cluster-env.sh

mkdir -p "$HOME/Desktop/forum-evidence"

LOG="$HOME/Desktop/forum-evidence/final-check-$(date +%s).txt"

exec > >(tee "$LOG") 2>&1

echo "========== PROMETHEUS ALERT HISTORY =========="

"${SSH[@]}" "python3 -u - '$NS'" <<'PY'
import subprocess
import json
import urllib.request
import urllib.parse
import sys
import time
import datetime

ns = sys.argv[1]

def k(*args):
    return subprocess.check_output(
        ["sudo","k3s","kubectl","-n",ns,*args],
        text=True
    )

ip = k(
    "get","svc",ns+"-prometheus",
    "-o","jsonpath={.spec.clusterIP}"
).strip()

base = "http://" + ip + ":9090/api/v1/"

params = urllib.parse.urlencode({
    "query": 'ALERTS{alertstate="firing"}',
    "start": int(time.time())-86400,
    "end": int(time.time()),
    "step": 15
})

try:
    with urllib.request.urlopen(
        base+"query_range?"+params, timeout=20
    ) as response:
        data = json.load(response)

    results = data["data"]["result"]

    if not results:
        print("No firing alerts found in the last 24 hours")

    for item in results:
        print("Alert:", item["metric"].get("alertname"))
        print("State: FIRING")
        print("Samples:",len(item["values"]))
        print("First detected UTC:",
              datetime.datetime.fromtimestamp(
                  item["values"][0][0],
                  datetime.timezone.utc
              ))
except Exception as e:
    print("Alert history unavailable:", type(e).__name__)

print("\n========== CURRENT ALERT RULES ==========")

try:
    with urllib.request.urlopen(base+"rules",timeout=15) as response:
        rules = json.load(response)

    for group in rules["data"]["groups"]:
        for rule in group["rules"]:
            print(
                rule.get("name"),
                "| State:",rule.get("state"),
                "| Health:",rule.get("health")
            )
except Exception as e:
    print("Rules unavailable:",type(e).__name__)
PY

echo "========== AUTOMATIC BACKUP TEST =========="

"${SSH[@]}" "bash -s -- '$NS'" <<'REMOTE'
set -euo pipefail

NS="$1"
TEST="$NS-test-$(date +%s)"
ORIGINAL="$NS-backup"

k() {
  sudo k3s kubectl -n "$NS" "$@"
}

echo "========== ORIGINAL CRONJOB =========="

k get cronjob "$ORIGINAL"

SCHEDULE=$(date -u -d '+2 minutes' '+%-M %-H %-d %-m *')

echo "Temporary UTC schedule: $SCHEDULE"

k get cronjob "$ORIGINAL" -o json |
python3 -c '
import json,sys

obj=json.load(sys.stdin)

out={
    "apiVersion":"batch/v1",
    "kind":"CronJob",
    "metadata":{
        "name":sys.argv[1],
        "namespace":sys.argv[3]
    },
    "spec":obj["spec"]
}

out["spec"]["schedule"]=sys.argv[2]
out["spec"]["timeZone"]="Etc/UTC"
out["spec"]["suspend"]=False

print(json.dumps(out))
' "$TEST" "$SCHEDULE" "$NS" |
k create -f -

cleanup() {
  k delete cronjob "$TEST" --ignore-not-found \
    --cascade=orphan
}

trap cleanup EXIT

echo "Waiting for automatic Kubernetes scheduling..."

JOB=""

for i in $(seq 1 42); do
  JOB=$(k get jobs -o json |
    python3 -c '
import json,sys
items=json.load(sys.stdin)["items"]
for item in items:
    refs=item["metadata"].get("ownerReferences",[])
    if any(r.get("name")==sys.argv[1] for r in refs):
        print(item["metadata"]["name"])
        break
' "$TEST")

  if [[ -n "$JOB" ]]; then
    break
  fi

  echo "Waiting... $i/42"
  sleep 5
done

if [[ -z "$JOB" ]]; then
  echo "Automatic scheduling not confirmed"
  exit 1
fi

echo "========== AUTOMATIC JOB CREATED =========="

k get cronjob "$TEST"

k wait --for=condition=complete \
  "job/$JOB" --timeout=300s

echo "========== BACKUP JOB COMPLETED =========="

k get job "$JOB"

k logs "job/$JOB" --all-containers=true

echo "========== ORIGINAL SCHEDULE VERIFIED =========="

k get cronjob "$ORIGINAL"

echo "AUTOMATIC BACKUP TEST SUCCESSFUL"
REMOTE

echo "========== S3 BACKUP FILES =========="

BUCKET=$(terraform -chdir=terraform output -raw backups_bucket)

aws s3 ls "s3://$BUCKET/postgresql/" \
  --human-readable --summarize

echo "========== FINAL HEALTH =========="

curl -fsS --max-time 10 "http://$SERVER_IP/readyz" |
python3 -m json.tool

echo "========== VERIFICATION COMPLETE =========="
