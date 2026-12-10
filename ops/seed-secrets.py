#!/usr/bin/env python3
"""Create runtime credentials in AWS SSM Parameter Store."""

import json
import secrets
import subprocess
import tempfile
from pathlib import Path

PREFIX = "dv-bekkhan-tleuov-1091"
NAME = f"/{PREFIX}/app/runtime"

keys = [
    "POSTGRES_PASSWORD",
    "ADMIN_PASSWORD",
    "DB_PASSWORD",
    "RO_PASSWORD",
    "CLICKHOUSE_PASSWORD",
    "SECRET_KEY",
]

values = {k: "Aa9" + secrets.token_hex(24) for k in keys}

request = {
    "Name": NAME,
    "Type": "SecureString",
    "Value": json.dumps(values),
    "Overwrite": False,
}

with tempfile.TemporaryDirectory() as tmp:
    path = Path(tmp) / "parameter.json"
    path.touch(mode=0o600)
    path.write_text(json.dumps(request), encoding="utf-8")

    result = subprocess.run(
        [
            "aws",
            "ssm",
            "put-parameter",
            "--region",
            "us-east-1",
            "--cli-input-json",
            f"file://{path}",
        ],
        text=True,
        capture_output=True,
    )

    if result.returncode:
        if "ParameterAlreadyExists" not in result.stderr:
            raise SystemExit("SSM creation failed. Check AWS permissions and CLI authentication.")

print("SSM runtime parameter exists (values hidden).")
