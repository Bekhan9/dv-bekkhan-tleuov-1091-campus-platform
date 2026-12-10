#!/usr/bin/env bash
set -euo pipefail
[[ $# -eq 0 ]] || { echo 'Usage: bash ops/install-monitoring.sh' >&2; exit 2; }
source "$(dirname "$0")/cluster-env.sh"
# Create a separate cloud-managed Grafana password without printing it or storing it in Git.
python3 - <<'PY'
import json, secrets, subprocess, tempfile
from pathlib import Path
name = '/dv-bekkhan-tleuov-1091/monitoring/grafana'
with tempfile.TemporaryDirectory() as tmp:
    path = Path(tmp) / 'input.json'
    path.touch(mode=0o600)
    path.write_text(json.dumps({'Name': name, 'Type': 'SecureString', 'Value': secrets.token_hex(24), 'Overwrite': False}))
    result = subprocess.run(['aws', 'ssm', 'put-parameter', '--cli-input-json', f'file://{path}'], capture_output=True, text=True)
    if result.returncode and 'ParameterAlreadyExists' not in result.stderr:
        raise SystemExit('Could not create Grafana SSM parameter; check authorization.')
print('Grafana SSM parameter available (value hidden).')
PY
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
