# 0004 - Keep logical PostgreSQL dumps in S3

The daily CronJob produces a PostgreSQL custom-format dump and uploads it to S3
with 30-day expiry. Test the dump by restoring it to an isolated database.
A logical dump is portable and simple to verify. Continuous WAL archiving would
reduce potential data loss but adds operational work. This design depends on the
latest successful scheduled backup.
