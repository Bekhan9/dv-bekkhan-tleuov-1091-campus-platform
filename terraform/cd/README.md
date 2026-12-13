# GitHub Actions deployment

Configure GitHub **Settings > Environments** before merging the deployment
workflow. For **main**, restrict deployments to the branch `main`. For **prod**,
allow the branch `main` for approved manual rollback and tags `v*` for releases.
Add a required reviewer to prod who can approve during the demo. For a solo
repository, GitHub's Prevent self-review option requires another reviewer.
Restrict who can push or modify release tags.

From the project root run `bash ops/setup-cd-aws.sh` with your existing AWS
operator profile, Terraform >= 1.11, the existing root Terraform state, the
operator SSH key and an authenticated GitHub CLI. This applies a separate
Terraform state scoped to delivery permissions. The script waits for the SSM
agent and sets three repository variables containing an instance ID and role
ARNs. GitHub gets short-lived AWS credentials using OIDC.

The same k3s instance serves main and approved releases. Main pushes deploy the
SHA image. A tag additionally creates a semver alias and deploys after approval.
Both use one deployment concurrency group. A manual deployment with a previously
pushed SHA rolls back the running image through the prod environment. Existing
PostgreSQL volumes and data are outside the scope of that rollback.
