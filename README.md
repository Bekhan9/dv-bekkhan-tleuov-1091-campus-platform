# Q&A forum — DevOps 2 Final Project

## Project demonstration

[Watch the Q&A Forum demo video](https://drive.google.com/file/d/1w5hY6YM7E1ONKayMS7D8XGQoTUWC0xhI/view?usp=drive_link)

The demonstration covers the deployed application, CI/CD, Kubernetes, monitoring and cloud logging.


CSS4003 DevOps 2 final project. A FastAPI forum stores questions in PostgreSQL,
records write events in ClickHouse and stores attachments in Amazon S3.

```mermaid
flowchart LR
    User --> Traefik
    Traefik --> App["FastAPI pods"]
    App --> PostgreSQL["Private PostgreSQL"]
    App --> ClickHouse["Private ClickHouse"]
    App --> S3["S3 attachments"]
```

## Cloud deployment

1. Configure your AWS operator profile and SSH key. Follow [Terraform setup](terraform/README.md) to provision the VPC, k3s nodes, S3, ECR and CloudWatch.
2. Build the application for linux/amd64, sign in to ECR using the AWS CLI and push the image using its full Git SHA as the tag.
3. Run `bash ops/deploy.sh <sha>` from the repository root with the operator AWS profile selected.
4. Run `bash ops/healthcheck.sh`, `bash ops/backup.sh` and `bash ops/restore.sh`.
5. Run `bash ops/install-monitoring.sh` and open Grafana at [localhost:13001](http://127.0.0.1:13001) via `bash ops/monitoring-tunnel.sh`. See [CloudWatch logging](logging/README.md) for the Fluent Bit installation.
6. For rollback, on the k3s server run `sudo k3s kubectl -n dv-bekkhan-tleuov-1091 rollout undo deployment/dv-bekkhan-tleuov-1091-app` and check rollout status and `/info`.

GitHub Actions checks pull requests and main. See [architecture decisions](docs/adr),
[dashboard JSON](monitoring/red-dashboard.json) and [Changelog](CHANGELOG.md).

## What the app does

The Q&A forum stores questions. Each item contains a question title and its details. Attachments and analytics are supported.

- Stores **items** (title, description) in a relational database:
  **PostgreSQL** or **MySQL**.
- Stores **attachments** in object storage: a local folder, **Amazon S3** or
  **Google Cloud Storage**.
- Optionally records every write as an event in **ClickHouse** (analytics).
- Exposes **health checks**, **Prometheus metrics** and **JSON logs**.
- Has a **password policy checker** you can use in your security checks.

## Run it locally (5 minutes)

You need Docker with Compose.

```bash
test -f .env || cp .env.example .env            # edit the values; never commit .env
docker compose up --build       # app + PostgreSQL
curl localhost:8000/readyz      # {"ready":true,...}
curl -X POST localhost:8000/api/items -H 'content-type: application/json' -d '{"title":"hello"}'
```

Other local setups:

```bash
# MySQL instead of PostgreSQL: switch DB_URL in .env to the mysql line, then
docker compose --profile mysql up --build
# ClickHouse analytics: uncomment CLICKHOUSE_URL in .env, then
docker compose --profile clickhouse up --build
# Prometheus (:9090) + Grafana (:3000, admin / GRAFANA_ADMIN_PASSWORD) with a ready dashboard
docker compose --profile monitoring up --build
# Port already taken on your machine? APP_PORT=8080 GRAFANA_PORT=3300 docker compose ...
```

Run the tests and the linter without Docker:

```bash
make venv && make test && make lint
```

## Configuration (environment variables)

Every setting is an environment variable. **Any secret can instead be read from
a file**: set `NAME_FILE=/path/to/file` (this is how Kubernetes and Docker
secrets are mounted).

| Variable | Required | Example / default | Meaning |
|---|---|---|---|
| `SECRET_KEY` | **yes** | 48 random chars | App secret. The app refuses to start if it's missing or shorter than 32 characters. |
| `DB_URL` | **yes** | `postgresql+psycopg://app_rw:${DB_PASSWORD}@db:5432/campus` | Database. Use `mysql+pymysql://...` for MySQL. |
| `DB_PASSWORD` | if `DB_URL` has `${DB_PASSWORD}` | from your secret manager | Filled into `DB_URL` and URL-encoded by the app. |
| `CLICKHOUSE_URL` | no | `clickhouse://analytics:PW@clickhouse:8123/campus` | Enables the ClickHouse events table. |
| `STORAGE_BACKEND` | no | `local` · `s3` · `gcs` | Where attachments go. |
| `BUCKET` | for s3/gcs | `dv-bekkhan-tleuov-1091-uploads-<account-id>` | Bucket name (or a folder for `local`). |
| `APP_NAME` | no | `Q&A forum` | Shown on the home page. |
| `APP_OWNER` | no | `Tleuov Bekhan` | Project owner. Shown on `/` and `/info`. |
| `APP_VERSION`, `GIT_SHA` | no | set by your CI | Shown on `/info`; useful to prove which release is running. |
| `LOG_LEVEL`, `LOG_FORMAT` | no | `INFO`, `json` | Logging. Keep JSON in production. |
| `PASSWORD_MIN_LENGTH` | no | `13` | Used by the password checker. |

Cloud credentials are **not** configured here. boto3 (AWS) and
google-cloud-storage (GCP) use their default credential chains: an instance
role or service account in the cloud, `AWS_ENDPOINT_URL` for local emulators.
Never put access keys in the image, the repo or `.env` files you commit.

## Endpoints

| Method & path | What it does |
|---|---|
| `GET /` | HTML page with app name, owner, version and the host that served it |
| `GET /info` | JSON: version, git sha, hostname, db engine, storage backend |
| `GET /healthz` | Liveness: the process is up (no dependencies checked) |
| `GET /readyz` | Readiness: database and storage reachable, else **503** |
| `GET /metrics` | Prometheus: `http_requests_total`, `http_request_duration_seconds`, `items_total`, `db_up` |
| `GET/POST /api/items` | List (with `limit`, `offset`) / create items |
| `GET/PUT/DELETE /api/items/{id}` | Read / update / delete one item |
| `POST/GET /api/items/{id}/attachment` | Upload / download a file (multipart field `file`, max 10 MB) |
| `POST /api/admin/check-password` | `{"password": "..."}` → which policy rules pass |

Interactive API docs: `http://localhost:8000/docs`.

## Project layout

| Path | Purpose |
|---|---|
| `app/` | FastAPI service and database access |
| `terraform/` | AWS infrastructure and k3s bootstrap |
| `k8s/` | App, databases, HPA and backup CronJob |
| `ops/` | Deployment, backup, restore and health checks |
| `monitoring/` | Prometheus, Grafana and alerts |
| `logging/` | Fluent Bit to CloudWatch |
| `.github/workflows/` | GitHub Actions CI and CD |


## Production environment

| Component | Configuration |
|---|---|
| Application | Q&A forum |
| Owner | Tleuov Bekhan |
| Cloud | AWS us-east-1 |
| Infrastructure | Terraform |
| Cluster | Two-node k3s |
| Database | Self-hosted PostgreSQL 17 |
| Analytics | ClickHouse |
| Object storage | Amazon S3 |
| Container registry | Amazon ECR |
| Monitoring | Prometheus and Grafana |
| Logging | Fluent Bit and CloudWatch |
| Secrets | AWS Systems Manager Parameter Store |
| Delivery | GitHub Actions, OIDC and Systems Manager |

## Network architecture

The public EC2 instance runs the k3s control plane and forwards
outbound traffic for the private subnet. The private EC2 instance
runs PostgreSQL and ClickHouse.

Both nodes are in the same availability zone.
The databases use local persistent volumes.
The cluster has a single control plane.

## Monitoring and dashboards

Start the monitoring tunnel from the project root.

    bash ops/monitoring-tunnel.sh

- Grafana: http://127.0.0.1:13001
- Prometheus: http://127.0.0.1:19091
- Prometheus targets: http://127.0.0.1:19091/targets
- Prometheus alerts: http://127.0.0.1:19091/alerts

The dashboard includes request rate, HTTP error rate, p95 latency,
database availability, node CPU, memory usage, pod phases and restarts.

## Alert rules

| Alert | Condition |
|---|---|
| HighErrorRate | HTTP error rate above 3% |
| HighP95Latency | p95 latency above 300 ms |
| DatabaseDown | PostgreSQL unavailable |
| PodMetricsUnavailable | Pod metrics unavailable |

## Backup and recovery

PostgreSQL backups are scheduled daily at 05:12 UTC.
Amazon S3 lifecycle rules provide 30-day backup retention.

Run the isolated recovery test with the following command.

    bash ops/restore-drill.sh

The recovery test verifies restored data integrity.

## Operational scripts

| Script | Purpose |
|---|---|
| ops/healthcheck.sh | Check application and cluster health |
| ops/hpa-drill.sh | Test horizontal autoscaling |
| ops/node-drill.sh | Test application pod rescheduling |
| ops/rolling-rollback.sh | Test rolling updates and rollback |
| ops/restore-drill.sh | Verify database recovery |
| ops/database-checks.sh | Verify analytics and database roles |
| ops/rotate-db.sh | Rotate database credentials |
| ops/private-db-check.sh | Check private database connectivity |
| ops/final-verification.sh | Check alerts and scheduled backups |
| ops/monitoring-tunnel.sh | Access monitoring services |

Run operational scripts from the repository root.
Review scripts that modify infrastructure or credentials before execution.

## Troubleshooting

Check application health and Kubernetes resources.

    bash ops/healthcheck.sh
    source ops/cluster-env.sh
    "${SSH[@]}" "sudo k3s kubectl get nodes -o wide"
    "${SSH[@]}" "sudo k3s kubectl -n $NS get pods -o wide"
    "${SSH[@]}" "sudo k3s kubectl -n $NS get svc,ingress,hpa,pvc"
    "${SSH[@]}" "sudo k3s kubectl -n $NS get events --sort-by=.metadata.creationTimestamp"
    "${SSH[@]}" "sudo k3s kubectl -n $NS logs deployment/$NS-app --tail=50"
    "${SSH[@]}" "sudo systemctl status k3s --no-pager"
    "${SSH[@]}" "sudo journalctl -u k3s -n 30 --no-pager"

## Deployment and rollback

GitHub Actions runs automated checks before deployment.
Release deployments require production environment approval.

Inspect deployment history before performing a rollback.

    source ops/cluster-env.sh
    "${SSH[@]}" "sudo k3s kubectl -n $NS rollout history deployment/$NS-app"

Run the controlled rollback test when required.

    bash ops/rolling-rollback.sh

## Reliability test results

| Test | Observed result |
|---|---|
| Horizontal autoscaling | 2 to 4 to 2 replicas |
| Load test | 8268 successful requests, 0 failures |
| Pod rescheduling | 17 successful checks, 0 failures |
| Rolling update and rollback retest | 239 successful requests, 0 failures |
| PostgreSQL recovery | 10 seconds |
| Data integrity | Verified |
| Secret rotation | SSM version 1 to 2 |
| Automatic backup test | Completed successfully |

## Architecture decisions

- Two-node k3s keeps the cluster lightweight.
- Private database placement limits external access.
- S3 stores backups independently of the database node.
- GitHub OIDC provides temporary AWS credentials for deployment.
- Prometheus collects metrics and Grafana displays dashboards.
- Fluent Bit sends container logs to Amazon CloudWatch.
- Local persistent volumes reduce complexity but depend on node availability.

## Manifest checks

Run `bash ops/check-manifests.sh` before opening a pull request.

See the [security review](docs/security-review.md) and
[SSM bootstrap instructions](terraform/README.md#ssm-on-a-fresh-installation).
