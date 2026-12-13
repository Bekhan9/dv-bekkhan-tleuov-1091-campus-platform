terraform {
  required_version = ">= 1.11"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }
}

provider "aws" {
  region = "us-east-1"
}

variable "server_instance_id" {
  type = string
}

variable "existing_oidc_provider_arn" {
  type    = string
  default = null
}

data "aws_caller_identity" "current" {}

locals {
  prefix       = "dv-bekkhan-tleuov-1091"
  repo         = "Bekhan9@233698482/dv-bekkhan-tleuov-1091-campus-platform@1491160623"
  account      = data.aws_caller_identity.current.account_id
  registry     = "${local.account}.dkr.ecr.us-east-1.amazonaws.com"
  ecr_arn      = "arn:aws:ecr:us-east-1:${local.account}:repository/${local.prefix}-app"
  instance_arn = "arn:aws:ec2:us-east-1:${local.account}:instance/${var.server_instance_id}"
  provider_arn = var.existing_oidc_provider_arn != null ? var.existing_oidc_provider_arn : aws_iam_openid_connect_provider.github[0].arn
  subjects = {
    main = "repo:${local.repo}:environment:main"
    prod = "repo:${local.repo}:environment:prod"
  }
}

resource "aws_iam_openid_connect_provider" "github" {
  count          = var.existing_oidc_provider_arn == null ? 1 : 0
  url            = "https://token.actions.githubusercontent.com"
  client_id_list = ["sts.amazonaws.com"]
}

resource "aws_iam_role_policy_attachment" "server_ssm" {
  role       = "${local.prefix}-server-role"
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_ssm_document" "deploy" {
  name            = "${local.prefix}-deploy-app"
  document_type   = "Command"
  document_format = "JSON"
  content = jsonencode({
    schemaVersion = "2.2"
    description   = "Deploy an immutable Q&A Forum image to k3s."
    parameters = {
      ImageSha = {
        type              = "String"
        allowedPattern    = "^[a-f0-9]{40}$"
        interpolationType = "ENV_VAR"
      }
      Release = {
        type              = "String"
        default           = "main"
        allowedPattern    = "^(main|v[0-9]+\\.[0-9]+\\.[0-9]+)$"
        interpolationType = "ENV_VAR"
      }
    }
    mainSteps = [{
      action = "aws:runShellScript"
      name   = "deployForum"
      inputs = {
        timeoutSeconds = "360"
        runCommand = [
          templatefile("${path.module}/deploy.sh.tftpl", {
            prefix   = local.prefix
            registry = local.registry
          })
        ]
      }
    }]
  })
}

resource "aws_iam_role" "github" {
  for_each = local.subjects
  name     = "${local.prefix}-github-${each.key}"
  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Action    = "sts:AssumeRoleWithWebIdentity"
      Principal = { Federated = local.provider_arn }
      Condition = {
        StringEquals = {
          "token.actions.githubusercontent.com:aud" = "sts.amazonaws.com"
          "token.actions.githubusercontent.com:sub" = each.value
        }
      }
    }]
  })
}

resource "aws_iam_role_policy" "deploy" {
  for_each = aws_iam_role.github
  role     = each.value.name
  name     = "deploy-forum"
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      { Effect = "Allow", Action = ["ecr:GetAuthorizationToken", "ssm:GetCommandInvocation"], Resource = "*" },
      {
        Effect = "Allow"
        Action = [
          "ecr:BatchCheckLayerAvailability", "ecr:BatchGetImage", "ecr:CompleteLayerUpload",
          "ecr:DescribeImages", "ecr:GetDownloadUrlForLayer", "ecr:InitiateLayerUpload",
          "ecr:PutImage", "ecr:UploadLayerPart"
        ]
        Resource = local.ecr_arn
      },
      { Effect = "Allow", Action = "ssm:SendCommand", Resource = [aws_ssm_document.deploy.arn, local.instance_arn] }
    ]
  })
}

output "main_role_arn" {
  value = aws_iam_role.github["main"].arn
}

output "prod_role_arn" {
  value = aws_iam_role.github["prod"].arn
}
