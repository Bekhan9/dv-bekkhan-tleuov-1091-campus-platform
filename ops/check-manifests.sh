#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/.."

tmp=$(mktemp -d)

trap 'rm -rf "$tmp"' EXIT

mkdir "$tmp/input"

cp -R k8s monitoring logging "$tmp/input/"

docker run --rm \
  -v "$tmp/input:/scan:ro" \
  aquasec/trivy:0.69.3 \
  config \
  --severity HIGH,CRITICAL \
  --format json \
  /scan </dev/null > "$tmp/report.json"

python3 ops/review-scan.py "$tmp/report.json"
