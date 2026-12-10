#!/usr/bin/env python3
"""Run on the control-plane EC2 with its instance role. No local credentials."""

import base64
import json
import subprocess
import sys

prefix = "dv-bekkhan-tleuov-1091"
registry = sys.argv[1]
region = "us-east-1"


def aws(*args):
    return subprocess.check_output(["aws", "--region", region, *args], text=True).strip()


def apply(obj):
    subprocess.run(
        ["k3s", "kubectl", "apply", "--server-side", "-f", "-"], input=json.dumps(obj), text=True, check=True
    )


values = json.loads(
    aws(
        "ssm",
        "get-parameter",
        "--name",
        f"/{prefix}/app/runtime",
        "--with-decryption",
        "--query",
        "Parameter.Value",
        "--output",
        "text",
    )
)
password = aws("ecr", "get-login-password")
auth = base64.b64encode(("AWS:" + password).encode()).decode()
for name, typ, data in [
    ("runtime", "Opaque", values),
    ("ecr", "kubernetes.io/dockerconfigjson", {".dockerconfigjson": json.dumps({"auths": {registry: {"auth": auth}}})}),
]:
    apply(
        {
            "apiVersion": "v1",
            "kind": "Secret",
            "metadata": {"name": f"{prefix}-{name}", "namespace": prefix},
            "type": typ,
            "data": {k: base64.b64encode(v.encode()).decode() for k, v in data.items()},
        }
    )
