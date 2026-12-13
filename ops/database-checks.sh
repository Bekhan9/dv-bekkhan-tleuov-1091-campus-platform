#!/usr/bin/env bash
set -euo pipefail

source "$(dirname "$0")/cluster-env.sh"

mkdir -p "$HOME/Desktop/forum-evidence"

LOG="$HOME/Desktop/forum-evidence/database-$(date +%Y%m%d-%H%M%S).txt"

exec > >(tee "$LOG") 2>&1

echo "========== 1. CLICKHOUSE ANALYTICS =========="

"${SSH[@]}" "sudo k3s kubectl -n $NS exec -i deployment/$NS-app -- python -" <<'PY'
import os
import json
import urllib.request
import clickhouse_connect

url = "http://127.0.0.1:8000/api/items"

def request(method, endpoint, data=None):
    body = json.dumps(data).encode() if data else None
    req = urllib.request.Request(
        endpoint,
        data=body,
        method=method,
        headers={"Content-Type": "application/json"}
    )
    with urllib.request.urlopen(req, timeout=15) as response:
        raw = response.read()
        return json.loads(raw) if raw else None

client = clickhouse_connect.get_client(
    dsn=os.environ["CLICKHOUSE_URL"]
)

item = request("POST", url, {
    "title": "How does Kubernetes autoscaling work?",
    "description": "DevOps analytics verification"
})

item_id = int(item["id"])

print("Created test question ID:", item_id)

try:
    request("PUT", f"{url}/{item_id}", {
        "title": "How does Kubernetes HPA work?",
        "description": "Updated analytics test"
    })
    print("Question updated successfully")
finally:
    request("DELETE", f"{url}/{item_id}")
    print("Test question deleted")

print("\n=== CLICKHOUSE EVENT HISTORY ===")

rows = client.query(
    f"SELECT ts, action, item_id, owner FROM campus.events "
    f"WHERE item_id = {item_id} ORDER BY ts"
).result_rows

for row in rows:
    print(*row, sep=" | ")

print("\n=== ANALYTICS SUMMARY ===")

for row in client.query(
    "SELECT action, count() FROM campus.events "
    "GROUP BY action ORDER BY action"
).result_rows:
    print(row[0], ":", row[1])

actions = {row[1] for row in rows}

if not {"create", "update", "delete"}.issubset(actions):
    raise SystemExit("Missing ClickHouse events")

print("CLICKHOUSE ANALYTICS VERIFIED")
PY

echo
echo "========== 2. POSTGRESQL ROLES =========="

"${SSH[@]}" "sudo k3s kubectl -n $NS exec -i $NS-postgres-0 -- psql -X -U postgres -d campus -v ON_ERROR_STOP=1" <<'SQL'
SELECT rolname, rolsuper, rolcreatedb, rolcreaterole, rolcanlogin
FROM pg_roles
WHERE rolname IN ('admin','app_rw','app_ro')
ORDER BY rolname;

SELECT grantee,
       string_agg(privilege_type, ', ' ORDER BY privilege_type)
       AS privileges
FROM information_schema.role_table_grants
WHERE table_name = 'items'
AND table_schema = 'public'
AND grantee IN ('admin','app_rw','app_ro')
GROUP BY grantee
ORDER BY grantee;

SELECT tableowner
FROM pg_tables
WHERE schemaname='public' AND tablename='items';

SELECT
has_table_privilege('app_ro','public.items','SELECT')
AS readonly_select,
has_table_privilege('app_ro','public.items','INSERT')
AS readonly_insert,
has_table_privilege('app_rw','public.items','INSERT')
AS readwrite_insert;

SHOW password_encryption;

SELECT rolname,
       CASE
         WHEN rolpassword LIKE 'SCRAM-SHA-256$%'
         THEN 'SCRAM-SHA-256'
         ELSE 'CHECK REQUIRED'
       END AS password_storage
FROM pg_authid
WHERE rolname IN ('admin','app_rw','app_ro')
ORDER BY rolname;
SQL

echo
echo "========== 3. LEAST PRIVILEGE TEST =========="

"${SSH[@]}" "sudo k3s kubectl -n $NS exec -i $NS-postgres-0 -- psql -X -U postgres -d campus -v ON_ERROR_STOP=1" <<'SQL'
BEGIN;

SET LOCAL ROLE app_ro;

DO $$
BEGIN
  INSERT INTO public.items(title,description,created_at)
  VALUES ('Permission test','Test',NOW());
  RAISE EXCEPTION 'FAIL: app_ro can INSERT';
EXCEPTION
  WHEN insufficient_privilege THEN
    RAISE NOTICE 'PASS: app_ro INSERT denied';
END
$$;

ROLLBACK;

BEGIN;

SET LOCAL ROLE admin;

CREATE TABLE public.devops_permission_test_1091 (
  id integer
);

GRANT SELECT, INSERT, UPDATE, DELETE
ON public.devops_permission_test_1091 TO app_rw;

RESET ROLE;

SET LOCAL ROLE app_rw;

DO $$
BEGIN
  DROP TABLE public.devops_permission_test_1091;
  RAISE EXCEPTION 'FAIL: app_rw can DROP admin-owned table';
EXCEPTION
  WHEN insufficient_privilege THEN
    RAISE NOTICE 'PASS: app_rw DROP TABLE denied';
END
$$;

ROLLBACK;
SQL

echo
echo "========== 4. PASSWORD POLICY =========="

"${SSH[@]}" "sudo k3s kubectl -n $NS exec -i deployment/$NS-app -- python -" <<'PY'
import json
import urllib.request

url = "http://127.0.0.1:8000/api/admin/check-password"

tests = [
    ("Weak password", "abc123", False),
    ("12 characters", "Abcdefghij12", False),
    ("13 characters without symbol", "Abcdefghijk12", True),
    ("Missing uppercase", "abcdefghijk12", False),
    ("Missing digit", "Abcdefghijklm", False)
]

for label, password, expected in tests:
    req = urllib.request.Request(
        url,
        data=json.dumps({"password": password}).encode(),
        headers={"Content-Type": "application/json"}
    )
    with urllib.request.urlopen(req, timeout=10) as r:
        result = json.load(r)

    print(label, "| Accepted:", result["ok"],
          "| Minimum length:", result["min_length"])

    if result["ok"] != expected or result["min_length"] != 13:
        raise SystemExit("PASSWORD POLICY FAILED")

print("PASSWORD POLICY VERIFIED")
PY

echo
echo "========== 5. AWS PARAMETER STORE =========="

aws ssm describe-parameters \
  --parameter-filters "Key=Name,Option=BeginsWith,Values=/$NS/" \
  --query 'Parameters[].{Parameter:Name,Type:Type,Version:Version}' \
  --output table

echo
echo "========== 6. KUBERNETES SECRETS =========="

"${SSH[@]}" "sudo k3s kubectl -n $NS get secrets"

echo
echo "========== 7. PRIVATE DATABASE SERVICES =========="

"${SSH[@]}" "sudo k3s kubectl -n $NS get svc $NS-postgres $NS-clickhouse -o wide"

echo
echo "========== 8. APPLICATION HEALTH =========="

curl -fsS --max-time 10 "http://$SERVER_IP/readyz"

echo
echo "DATABASE CHECKS COMPLETED"
echo "Evidence saved to $LOG"
