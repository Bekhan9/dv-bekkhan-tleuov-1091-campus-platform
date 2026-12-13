# Changelog

## Unreleased

- Add PostgreSQL password rotation through AWS Parameter Store.
- Add private database connectivity and security checks.
- Pin the Ubuntu AMI for reproducible infrastructure deployment.
- Improve Terraform dependency tracking.

## v1.2.0

- Add Kubernetes HPA load testing.
- Add application pod rescheduling tests.
- Configure graceful shutdown for rolling updates.
- Verify rollback with zero failed requests in the final test.
- Add PostgreSQL recovery and data integrity verification.
- Verify ClickHouse analytics and database privileges.

## v1.1.0

- Configure PostgreSQL backups to Amazon S3.
- Add Prometheus and Grafana dashboards.
- Configure Fluent Bit and CloudWatch logging.
- Add CI security checks.
- Configure GitHub Actions deployment through OIDC, ECR and SSM.
- Enable production approval through GitHub Environments.

## v1.0.0

- Configure the Q&A Forum application.
- Provision AWS infrastructure using Terraform.
- Configure the application password policy.
