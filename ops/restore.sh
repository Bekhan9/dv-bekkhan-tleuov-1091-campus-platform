#!/usr/bin/env bash
set -euo pipefail
[[ $# -le 1 ]] || { echo 'Usage: bash ops/restore.sh [postgresql/object.dump]' >&2; exit 2; }
source "$(dirname "$0")/cluster-env.sh"
BUCKET=$(terraform -chdir=terraform output -raw backups_bucket)
KEY=${1:-$(aws s3api list-objects-v2 --bucket "$BUCKET" --prefix postgresql/ --query 'sort_by(Contents,&LastModified)[-1].Key' --output text)}
[[ "$KEY" == postgresql/*.dump ]] || { echo 'No valid PostgreSQL backup found' >&2; exit 1; }
TMP=$(mktemp -d); chmod 700 "$TMP"; trap 'rm -rf "$TMP"' EXIT
aws s3 cp "s3://$BUCKET/$KEY" "$TMP/restore.dump" --only-show-errors
DB="campus_restore_$(date +%s)"
"${SSH[@]}" "sudo k3s kubectl -n $NS exec $NS-postgres-0 -- createdb -U postgres $DB"
trap '"${SSH[@]}" "sudo k3s kubectl -n $NS exec $NS-postgres-0 -- dropdb -U postgres $DB" || true; rm -rf "$TMP"' EXIT
"${SSH[@]}" "sudo k3s kubectl -n $NS exec -i $NS-postgres-0 -- pg_restore -U postgres --no-owner --no-privileges --exit-on-error -d $DB" < "$TMP/restore.dump"
echo '=== Original ==='
"${SSH[@]}" "sudo k3s kubectl -n $NS exec $NS-postgres-0 -- psql -U postgres -d campus -c 'SELECT COUNT(*) FROM items;'"
echo '=== Restored ==='
"${SSH[@]}" "sudo k3s kubectl -n $NS exec $NS-postgres-0 -- psql -U postgres -d $DB -c 'SELECT COUNT(*) FROM items;' -c 'SELECT id,title FROM items ORDER BY id;'"
echo 'Restore verified in a separate database.'
