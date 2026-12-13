#!/usr/bin/env bash
set -euo pipefail

source ops/cluster-env.sh

mkdir -p "$HOME/Desktop/forum-evidence"

LOG="$HOME/Desktop/forum-evidence/private-db-$(date +%s).txt"

exec > >(tee "$LOG") 2>&1

echo "========== 1. AWS NETWORK =========="

aws ec2 describe-instances \
  --filters "Name=tag:Name,Values=$NS-*" \
  "Name=instance-state-name,Values=running" \
  --query 'Reservations[].Instances[].{Name:Tags[?Key==`Name`].Value|[0],PrivateIP:PrivateIpAddress,PublicIP:PublicIpAddress}' \
  --output table

echo "========== 2. DATABASE SERVICES =========="

"${SSH[@]}" -n "sudo k3s kubectl -n $NS get svc $NS-postgres $NS-clickhouse -o wide"

echo "========== 3. DATABASE LOCATIONS =========="

"${SSH[@]}" -n "sudo k3s kubectl -n $NS get pods $NS-postgres-0 $NS-clickhouse-0 -o wide"

echo "========== 4. AWS SECURITY GROUPS =========="

VPC_ID=$(terraform -chdir=terraform output -raw vpc_id)

aws ec2 describe-security-groups \
  --filters "Name=vpc-id,Values=$VPC_ID" \
  --query 'SecurityGroups[].{Group:GroupName,Inbound:IpPermissions[].{Protocol:IpProtocol,From:FromPort,To:ToPort,Source:IpRanges[].CidrIp}}' \
  --output json

echo "========== 5. INTERNAL DATABASE ACCESS =========="

"${SSH[@]}" "sudo k3s kubectl -n $NS exec -i deployment/$NS-app -- python -" <<'PY'
import os
import psycopg
import clickhouse_connect
from app.config import load_settings

settings = load_settings()

url = settings.db_url.replace(
    "postgresql+psycopg://",
    "postgresql://"
)

with psycopg.connect(url, connect_timeout=5) as conn:
    result = conn.execute(
        "SELECT current_database(), current_user"
    ).fetchone()

    print("PostgreSQL internal connection: SUCCESS")
    print("Database:", result[0])
    print("Database user:", result[1])

client = clickhouse_connect.get_client(
    dsn=os.environ["CLICKHOUSE_URL"]
)

result = client.query(
    "SELECT count() FROM campus.events"
)

print("ClickHouse internal connection: SUCCESS")
print("Analytics events:", result.result_rows[0][0])
PY

echo "========== 6. APPLICATION HEALTH =========="

curl -fsS --max-time 10 "http://$SERVER_IP/readyz" |
python3 -m json.tool

echo "========== VERIFICATION COMPLETE =========="

echo "Evidence saved to $LOG"
