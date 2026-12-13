# For a fresh installation only. Keep existing parameters under their current owner.
variable "bootstrap_parameters" {
  description = "Create missing runtime and Grafana SecureStrings once, via the operator AWS CLI."
  type        = bool
  default     = false
}

resource "terraform_data" "parameters" {
  count = var.bootstrap_parameters ? 1 : 0
  input = ["/${local.prefix}/app/runtime", "/${local.prefix}/monitoring/grafana"]

  provisioner "local-exec" {
    working_dir = "${path.module}/.."
    command     = "bash ops/bootstrap-parameters.sh"
    environment = {
      EXPECTED_ACCOUNT = data.aws_caller_identity.current.account_id
      AWS_REGION       = var.region
    }
  }
}
