# Kubernetes security review

Run `bash ops/check-manifests.sh` from the repository root with Docker running.

CI scans Kubernetes application, database, backup, monitoring and logging
manifests. New HIGH and CRITICAL findings block the pipeline.

A scanner failure also fails CI. Each reviewed exception can match once.

## Reviewed exceptions

| Scope | Rule | Reason and residual risk |
|---|---|---|
| PostgreSQL and ClickHouse | KSV-0014, KSV-0118 | Entrypoints initialize persistent volume ownership and write configuration files. Initial root privileges and writable filesystems remain risks. RuntimeDefault seccomp is enabled and privilege escalation is disabled. |
| PostgreSQL initialization | KSV-0109 | SQL role definitions use psql variables supplied through Kubernetes Secrets. No actual password literals are stored in the ConfigMap. |
| Fluent Bit | KSV-0118 | The collector reads node-owned logs and stores offsets in a dedicated directory. Capabilities are dropped and access to logs is read-only. |
| Node exporter | KSV-0121 | A read-only /proc mount supplies node CPU and memory metrics. Host PID and the host root filesystem are not mounted. |

Review these exceptions whenever images, permissions, SQL or storage change.

## Database security

The PostgreSQL initialization script checks the password length,
uppercase letters, lowercase letters and digits.

Minimum length is 13 characters.
Special symbols are optional.

PostgreSQL uses SCRAM-SHA-256.

The rotation script validates new credentials before writing to SSM.

Manual SQL password changes outside these scripts bypass this policy.

## Deployment

Manifest changes require a separate controlled deployment and runtime test.
The application image deployment workflow does not automatically apply
all infrastructure manifests.
