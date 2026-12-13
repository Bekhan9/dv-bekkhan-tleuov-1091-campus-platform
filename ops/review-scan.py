"""Fail on new findings. See docs/security-review.md for reviewed exceptions."""

import json
import re
import sys
from pathlib import Path

prefix = "dv-bekkhan-tleuov-1091"
db = "k8s/databases.yaml"
expected = {
    db,
    "k8s/backup.yaml",
    "k8s/namespace.yaml",
    "k8s/workloads.yaml",
    "logging/fluent-bit.yaml",
    "monitoring/stack.yaml",
}
exceptions = {}
for name in ("postgres", "clickhouse"):
    resource = f"{prefix}-{name}"
    exceptions[db, "KSV-0014", f"Container '{name}' of StatefulSet '{resource}' "] = "DB entrypoint writes"
    for kind in ("container", "statefulset"):
        exceptions[db, "KSV-0118", f"{kind} {resource} in {prefix} namespace "] = "DB volume initialization"
exceptions["logging/fluent-bit.yaml", "KSV-0118", f"daemonset {prefix}-fluent-bit in {prefix} namespace "] = "Host logs"
exceptions["monitoring/stack.yaml", "KSV-0121", f"daemonset {prefix}-node-exporter in {prefix} namespace "] = "proc"
exceptions[db, "KSV-0109", f"ConfigMap '{prefix}-pg-init' in '{prefix}' namespace "] = "SQL references"

seen = set()
failed = 0
reviewed = 0
for result in json.loads(Path(sys.argv[1]).read_text())["Results"]:
    target = result["Target"].removeprefix("/scan/")
    if result.get("Type") == "kubernetes":
        seen.add(target)
    elif target in expected:
        sys.exit(f"Unexpected scanner type: {target}")
    for item in result.get("Misconfigurations") or []:
        rule = item.get("AVDID") or item["ID"]
        match = re.fullmatch(r"(?:AVD-)?KSV-?([0-9]+)", rule)
        if match:
            rule = f"KSV-{int(match[1]):04d}"
        message = item["Message"]
        reason = None
        for key in list(exceptions):
            path, code, start = key
            if (target, rule) != (path, code) or not message.startswith(start) or item["Severity"] != "HIGH":
                continue
            if code == "KSV-0109":
                roles = {f"CREATE ROLE {role} LOGIN PASSWORD " for role in ("admin", "app_rw", "app_ro")}
                if set(message.split('"')[1::2]) != roles:
                    continue
            if code == "KSV-0121" and message.split('"')[1::2] != ["/proc"]:
                continue
            reason = exceptions.pop(key)
            break
        if reason:
            reviewed += 1
            print("REVIEWED", target, rule, reason)
        else:
            failed += 1
            line = (item.get("CauseMetadata") or {}).get("StartLine")
            print("BLOCKED", target, rule, item["Severity"], item.get("Title", ""), line)
if expected - seen:
    sys.exit(f"Missing Kubernetes results: {sorted(expected - seen)}")
print(f"Kubernetes files: {len(seen)}, reviewed: {reviewed}, blocked: {failed}")
sys.exit(int(failed > 0))
