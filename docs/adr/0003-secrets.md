# 0003 - Synchronize secrets from SSM

Store runtime credentials in SSM SecureString parameters. Read them through an
EC2 instance role and update Kubernetes Secrets using an operator script.
This reduces the number of components compared with running External Secrets
Operator. Changes to env-backed credentials require workload reload and
verification.
