#!/usr/bin/env bash
set -euo pipefail

source "$(dirname "$0")/cluster-env.sh"

mkdir -p "$HOME/Desktop/forum-evidence"

LOG="$HOME/Desktop/forum-evidence/restore-$(date +%Y%m%d-%H%M%S).txt"

exec > >(tee "$LOG") 2>&1

BUCKET=$(terraform -chdir=terraform output -raw backups_bucket)

KEY=$(aws s3api list-objects-v2 \
  --bucket "$BUCKET" \
  --prefix postgresql/ \
  --query 'sort_by(Contents[?ends_with(Key, `.dump`)], &LastModified)[-1].Key' \
  --output text)

[[ "$KEY" == postgresql/*.dump ]] || {
  echo "Backup not found"
  exit 1
}

DB="campus_restore_test_$(date +%s)"

TMP=$(mktemp -d)
chmod 700 "$TMP"

PG="sudo k3s kubectl -n $NS exec $NS-postgres-0 --"
PGIN="sudo k3s kubectl -n $NS exec -i $NS-postgres-0 --"

CREATED=0

cleanup() {
  if [[ "$CREATED" == "1" && "$DB" =~ ^campus_restore_test_[0-9]+$ ]]; then
    "${SSH[@]}" "$PG dropdb -U postgres $DB" || true
  fi
  rm -rf "$TMP"
}

trap cleanup EXIT

echo "========== LATEST S3 BACKUP =========="

echo "Bucket: $BUCKET"
echo "Backup: $KEY"

aws s3 cp "s3://$BUCKET/$KEY" "$TMP/backup.dump" \
  --only-show-errors

ls -lh "$TMP/backup.dump"

echo "========== CREATE TEST DATABASE =========="

echo "Production database: campus"
echo "Test database: $DB"

"${SSH[@]}" "$PG createdb -U postgres $DB"

CREATED=1

"${SSH[@]}" "$PGIN pg_restore -U postgres --no-owner --no-privileges --exit-on-error -d $DB" < "$TMP/backup.dump"

query() {
  "${SSH[@]}" "$PG psql -X -U postgres -d $DB -v ON_ERROR_STOP=1 -Atc \"$1\""
}

checksum() {
  query "SELECT ROW_TO_JSON(i) FROM public.items i ORDER BY id;" |
    shasum -a 256 | awk '{print $1}'
}

echo "========== BEFORE DATA LOSS =========="

BEFORE=$(query "SELECT COUNT(*) FROM public.items;")

HASH_BEFORE=$(checksum)

echo "Rows before deletion: $BEFORE"
echo "SHA256: $HASH_BEFORE"

if [[ "$BEFORE" -eq 0 ]]; then
  echo "Backup contains no forum items."
  echo "Create a forum item and make a new backup."
  exit 1
fi

echo "========== SIMULATED DATA LOSS =========="

[[ "$DB" =~ ^campus_restore_test_[0-9]+$ ]] || exit 1

query "TRUNCATE TABLE public.items;"

EMPTY=$(query "SELECT COUNT(*) FROM public.items;")

echo "Rows after deletion: $EMPTY"

[[ "$EMPTY" == "0" ]] || exit 1

echo "========== RESTORE FROM S3 BACKUP =========="

START=$(date +%s)

aws s3 cp "s3://$BUCKET/$KEY" "$TMP/recovery.dump" \
  --only-show-errors

"${SSH[@]}" "$PGIN pg_restore -U postgres --data-only --table=items --no-owner --no-privileges --exit-on-error -d $DB" < "$TMP/recovery.dump"

AFTER=$(query "SELECT COUNT(*) FROM public.items;")

HASH_AFTER=$(checksum)

END=$(date +%s)

echo "========== RECOVERY RESULTS =========="

echo "Rows before deletion: $BEFORE"
echo "Rows after deletion: $EMPTY"
echo "Rows after restore: $AFTER"
echo "Original SHA256: $HASH_BEFORE"
echo "Restored SHA256: $HASH_AFTER"
echo "Recovery time: $((END-START)) seconds"

if [[ "$BEFORE" == "$AFTER" && "$HASH_BEFORE" == "$HASH_AFTER" ]]; then
  echo "DATA INTEGRITY VERIFIED"
  echo "RESTORE SUCCESSFUL"
else
  echo "RESTORE VERIFICATION FAILED"
  exit 1
fi

echo "========== PRODUCTION HEALTH =========="

curl -fsS --max-time 10 "http://$SERVER_IP/readyz"

echo
echo "Evidence saved to $LOG"
