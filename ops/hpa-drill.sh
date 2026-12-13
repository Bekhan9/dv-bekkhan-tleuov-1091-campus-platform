#!/usr/bin/env bash
set -euo pipefail

source "$(dirname "$0")/cluster-env.sh"

mkdir -p "$HOME/Desktop/forum-evidence"

log="$HOME/Desktop/forum-evidence/hpa-$(date +%Y%m%d-%H%M%S).txt"

echo "Evidence: $log"

"${SSH[@]}" "python3 -u - '$NS'" <<'PY' | tee "$log"
import concurrent.futures
import http.client
import ipaddress
import json
import subprocess
import sys
import threading
import time

ns = sys.argv[1]
app = ns + "-app"

def kubectl(*args):
    return subprocess.check_output(
        ["sudo", "-n", "k3s", "kubectl",
         "--request-timeout=8s", "-n", ns, *args],
        text=True
    )

def get(kind):
    return json.loads(kubectl("get", kind, app, "-o", "json"))

def show():
    print("\n", time.strftime("%H:%M:%S UTC", time.gmtime()))
    print(kubectl("get", "hpa", app))
    print(kubectl("get", "pods", "-l", "app="+app, "-o", "wide"))

print("========== BEFORE LOAD ==========")
show()

h = get("hpa")
spec = h["spec"]

if (spec["minReplicas"], spec["maxReplicas"]) != (2, 4):
    sys.exit("Unexpected HPA replica configuration.")

if not any(
    m.get("resource", {}).get("name") == "cpu"
    and m["resource"]["target"].get("averageUtilization") == 50
    for m in spec["metrics"]
):
    sys.exit("Expected CPU target of 50 percent.")

if not any(
    m.get("resource", {}).get("name") == "cpu"
    and "averageUtilization" in m["resource"]["current"]
    for m in h["status"].get("currentMetrics", [])
):
    sys.exit("CPU metrics unavailable.")

def ready():
    return get("deployment")["status"].get("readyReplicas", 0)

if ready() != 2 or h["status"].get("currentReplicas") != 2:
    sys.exit("Wait for two ready replicas and retry.")

ip = get("service")["spec"]["clusterIP"]

if not ipaddress.ip_address(ip).is_private:
    sys.exit("Expected internal ClusterIP.")

def probe():
    c = http.client.HTTPConnection(ip, 80, timeout=2)
    try:
        c.request("GET", "/healthz", headers={"Connection": "close"})
        r = c.getresponse()
        r.read()
        return r.status == 200
    finally:
        c.close()

if not probe():
    sys.exit("Health check failed before load.")

stop = threading.Event()
start = time.monotonic()

def worker():
    ok = bad = consecutive = 0
    while not stop.is_set() and time.monotonic() - start < 120:
        tick = time.monotonic()
        try:
            good = probe()
        except (OSError, http.client.HTTPException):
            good = False
        if good:
            ok += 1
            consecutive = 0
        else:
            bad += 1
            consecutive += 1
            if consecutive >= 3:
                stop.set()
        stop.wait(max(0, 0.025 - (time.monotonic() - tick)))
    return ok, bad

print("========== LOAD STARTED ==========")
print("CPU target: 50%")
print("Minimum replicas: 2")
print("Maximum replicas: 4")
print("Maximum duration: 120 seconds")

peak = 2

with concurrent.futures.ThreadPoolExecutor(4) as pool:
    jobs = [pool.submit(worker) for _ in range(4)]
    try:
        for _ in range(12):
            if stop.wait(10):
                break
            show()
            count = ready()
            peak = max(peak, count)
            if count >= 4 or count < 2:
                break
    finally:
        stop.set()

totals = [j.result() for j in jobs]

print("\n========== LOAD STOPPED ==========")
print("Successful requests:", sum(n for n, _ in totals))
print("Failed requests:", sum(n for _, n in totals))
print("Initial replicas: 2")
print("Peak ready replicas:", peak)

show()

print("========== HPA EVENTS ==========")
print(kubectl("describe", "hpa", app).split("Events:")[-1])

if not probe():
    sys.exit("Health check failed after load.")

if peak <= 2:
    sys.exit("No scale-up observed. Check HPA events.")

print("AUTOSCALING SUCCESSFUL")
print("Check scale-down in 5-8 minutes.")
PY
