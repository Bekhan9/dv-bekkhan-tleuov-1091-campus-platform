#!/usr/bin/env bash
set -euo pipefail

source ops/cluster-env.sh

mkdir -p "$HOME/Desktop/forum-evidence"

python3 -u - "$NS" "$SERVER_IP" <<'PY' | tee "$HOME/Desktop/forum-evidence/rotation-$(date +%s).txt"
import base64
import json
import os
import secrets
import subprocess
import sys
import time

from app.security import check_password

ns, ip = sys.argv[1:]
name = f"/{ns}/app/runtime"
app = ns + "-app"
secret = ns + "-runtime"

ssh = [
    "ssh", "-T",
    "-o", "ConnectTimeout=10",
    "-i", os.path.expanduser("~/.ssh/devops-final-1091"),
    "ubuntu@" + ip
]

def run(cmd, data=""):
    p = subprocess.run(
        cmd, input=data, text=True,
        capture_output=True, timeout=220
    )
    if p.returncode:
        raise RuntimeError("Command failed")
    return p.stdout.strip()

def k(cmd, data=""):
    return run(
        ssh + [f"sudo -n k3s kubectl -n {ns} " + cmd],
        data
    )

def aws(*args, data=""):
    return json.loads(
        run(["aws", "ssm", *args, "--output", "json"], data)
    )

def read():
    p = aws(
        "get-parameter",
        "--name", name,
        "--with-decryption"
    )["Parameter"]
    if p["Type"] != "SecureString":
        raise RuntimeError("Unexpected parameter type")
    return p["Version"], json.loads(p["Value"])

def put(obj):
    import tempfile
    import re

    body = dict(
        Name=name,
        Type="SecureString",
        Overwrite=True,
        Value=json.dumps(obj)
    )

    with tempfile.NamedTemporaryFile(mode="w", suffix=".json") as f:
        json.dump(body, f)
        f.flush()

        r = subprocess.run(
            [
                "aws", "ssm", "put-parameter",
                "--cli-input-json", "file://" + f.name,
                "--output", "json"
            ],
            capture_output=True,
            text=True,
            timeout=90
        )

    if r.returncode:
        m = re.search(r"[(]([A-Za-z0-9.]+)[)] when calling", r.stderr)
        print("SSM PutParameter:", m[1] if m else "AWS CLI exit " + str(r.returncode))
        raise RuntimeError("SSM write failed")

    return json.loads(r.stdout)["Version"]


def encode(pw):
    return base64.b64encode(pw.encode()).decode()

def current():
    return json.loads(
        k("get secret " + secret + " -o json")
    )["data"]["DB_PASSWORD"]

def patch(pw):
    k(
        "patch secret " + secret +
        " --type=merge --patch-file=/dev/stdin",
        json.dumps({"data": {"DB_PASSWORD": encode(pw)}})
    )
    if current() != encode(pw):
        raise RuntimeError("Secret mismatch")

def change(pw):
    k(
        f"exec -i {ns}-postgres-0 -- psql -X -U postgres "
        "-d campus -v ON_ERROR_STOP=1 -c '\\password app_rw'",
        (pw + "\n") * 2
    )

def restart():
    k("rollout restart deployment/" + app)
    print(k("rollout status deployment/" + app + " --timeout=180s"))

def verify(pw):
    pods = json.loads(
        k("get pods -l app=" + app + " -o json")
    )["items"]

    names = [
        p["metadata"]["name"]
        for p in pods
        if not p["metadata"].get("deletionTimestamp")
    ]

    if len(names) < 2:
        raise RuntimeError("Not enough pods")

    for pod in names:
        code = (
            'import os,sys,psycopg;'
            'from app.config import load_settings;'
            'd=load_settings().db_url.replace('
            '"postgresql+psycopg://","postgresql://");'
            'c=psycopg.connect(d,connect_timeout=5);'
            'print(os.environ["DB_PASSWORD"]==sys.stdin.read(),'
            'c.execute("select current_user").fetchone()[0])'
        )

        result = k(
            "exec -i " + pod + " -- python -c '" + code + "'",
            pw
        )

        if result != "True app_rw":
            raise RuntimeError("Database login failed")

        print(pod, "DB login OK as app_rw")

    health = json.loads(
        run(["curl", "-fsS", "--max-time", "10",
             "http://" + ip + "/readyz"])
    )

    print("Application health:", health)

    if not health.get("ready"):
        raise RuntimeError("Application not ready")

print("========== BEFORE ROTATION ==========")

v, old = read()
pw = old["DB_PASSWORD"]

print("Parameter:", name)
print("Parameter type: SecureString")
print("SSM version:", v)

if current() != encode(pw) or not pw.isalnum():
    sys.exit("Existing credentials require verification")

verify(pw)

if v != 1:
    sys.exit("Version already changed. No extra rotation.")

new = dict(old, DB_PASSWORD="Aa9" + secrets.token_hex(24))

if not check_password(new["DB_PASSWORD"], 13, False)["ok"]:
    sys.exit("Password rejected before writing to SSM")

if read() != (v, old):
    sys.exit("SSM parameter changed externally")

stage = "SSM"
nv = None

try:
    print("========== ROTATING PASSWORD ==========")

    nv = put(new)

    if read() != (nv, new):
        raise RuntimeError("SSM verification failed")

    print("New SSM version:", nv)

    stage = "Kubernetes Secret"
    patch(new["DB_PASSWORD"])
    print("Kubernetes Secret updated")

    stage = "PostgreSQL"
    change(new["DB_PASSWORD"])
    print("PostgreSQL password change submitted")

    stage = "Application rollout"
    print("Restarting application pods...")
    restart()

    stage = "Verification"

    print("========== AFTER ROTATION ==========")

    verify(new["DB_PASSWORD"])

    print("Previous SSM version:", v)
    print("Current SSM version:", nv)
    print("Database access: VERIFIED")
    print("Application status: READY")
    print("SECRET ROTATION SUCCESSFUL")

except (Exception, KeyboardInterrupt):
    print("Failed at:", stage)
    print("Checking previous credentials...")

    try:
        cv, data = read()

        if data == new:
            print("Attempting rollback...")
            change(pw)
            patch(pw)
            put(old)
            time.sleep(2)
            restart()
            verify(pw)
            print("OLD PASSWORD RESTORED")
        elif data == old:
            print("Original SSM parameter unchanged")
        else:
            print("Unexpected parameter change. Manual check required.")

    except Exception:
        print("ROLLBACK INCOMPLETE. Check SSM and cluster.")

    sys.exit(1)
PY
