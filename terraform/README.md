# AWS infrastructure — Q&A forum

Two Ubuntu EC2 nodes, one public and one private, in `10.178.0.0/16`. The public k3s server also forwards private subnet outbound traffic as a NAT instance. No managed NAT gateway or managed DB. This is a low-cost teaching design, not a highly available control plane or NAT design. Both nodes are in the same AZ; the database will be scheduled on the private node. Only HTTP/HTTPS and operator SSH are internet-facing. Inter-node traffic is restricted to the two fixed private IPs. Cloud roles are scoped to project resources; the cluster bootstrap token is stored as SSM SecureString and not in Terraform state. Instance metadata requires IMDSv2; hop limit 2 supports workloads using the scoped instance role (not per-pod isolation). No long-lived access keys on EC2.

## Run

Use a configured AWS profile with temporary credentials. Set `availability_zone`, `ssh_cidr` (operator IPv4/32) and `ssh_public_key_path` in an ignored `terraform.tfvars`. Run `terraform init`, `terraform fmt -check`, `terraform validate`, `terraform plan -out=infrastructure.tfplan` and inspect the plan before `terraform apply infrastructure.tfplan`. Keep state and plan local; never commit them. If the public IP changes after a stop/start, query it from EC2 before SSH. If your own IP changes, update the SSH CIDR and apply after reviewing the plan.

SSH as `ubuntu` using the local private key. On the server, use `sudo k3s kubectl get nodes -o wide`. `sudo cloud-init status --long` and `sudo journalctl -u k3s` diagnose bootstrap failures. On the agent use `sudo journalctl -u k3s-agent`; access via SSH ProxyJump through the server. Do not display bootstrap tokens or decrypted parameters in screenshots.

Stop EC2 between work sessions. Start the server first and then the agent. EBS persists; the public IPv4 address may change. For final teardown, export evidence, empty project S3 buckets and ECR images as needed, remove project SSM bootstrap/application parameters, and run `terraform destroy` after reviewing the destroy plan. Never delete state as a substitute for destroy.

### SSM on a fresh installation

Set `bootstrap_parameters = true` in the private tfvars file
before the first apply.

The optional terraform_data resource runs ops/bootstrap-parameters.sh
using the operator AWS CLI profile.

The script verifies the account and region and creates missing runtime
and Grafana parameters with generated SecureString values.

Existing parameters are protected by Overwrite=false.

Existing installations use bootstrap_parameters=false.

Terraform records parameter paths and leaves existing secret values
outside Terraform state. The bootstrap operation does not manage
subsequent rotation or automatically remove parameters on destroy.

Never reseed credentials for an existing database containing data.
