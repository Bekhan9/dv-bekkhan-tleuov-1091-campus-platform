#!/usr/bin/env bash
set -euo pipefail
export AWS_REGION=us-east-1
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
