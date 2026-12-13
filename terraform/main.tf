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
  region = var.region
  default_tags {
    tags = { Project = local.prefix, ManagedBy = "Terraform" }
  }
}

variable "region" {
  type    = string
  default = "us-east-1"
}
variable "availability_zone" { type = string }
variable "ssh_cidr" { type = string }
variable "ssh_public_key_path" { type = string }
variable "instance_type" {
  type    = string
  default = "m7i-flex.large"
}

locals {
  prefix       = "dv-bekkhan-tleuov-1091"
  vpc_cidr     = "10.178.0.0/16"
  public_cidr  = "10.178.1.0/24"
  private_cidr = "10.178.2.0/24"
  server_ip    = "10.178.1.10"
  agent_ip     = "10.178.2.10"
  nodes        = toset(["server", "agent"])
}

data "aws_caller_identity" "current" {}
data "aws_partition" "current" {}
data "aws_ami" "ubuntu" {
  most_recent = true
  owners      = ["099720109477"]
  filter {
    name   = "name"
    values = ["ubuntu/images/hvm-ssd-gp3/ubuntu-noble-24.04-amd64-server-*"]
  }
  filter {
    name   = "architecture"
    values = ["x86_64"]
  }
}

resource "aws_vpc" "main" {
  cidr_block           = local.vpc_cidr
  enable_dns_support   = true
  enable_dns_hostnames = true
  tags                 = { Name = "${local.prefix}-vpc" }
}
resource "aws_internet_gateway" "main" {
  vpc_id = aws_vpc.main.id
  tags   = { Name = "${local.prefix}-igw" }
}
resource "aws_subnet" "public" {
  vpc_id                  = aws_vpc.main.id
  cidr_block              = local.public_cidr
  availability_zone       = var.availability_zone
  map_public_ip_on_launch = false
  tags                    = { Name = "${local.prefix}-public" }
}
resource "aws_subnet" "private" {
  vpc_id                  = aws_vpc.main.id
  cidr_block              = local.private_cidr
  availability_zone       = var.availability_zone
  map_public_ip_on_launch = false
  tags                    = { Name = "${local.prefix}-private" }
}
resource "aws_route_table" "public" {
  vpc_id = aws_vpc.main.id
  tags   = { Name = "${local.prefix}-public-rt" }
}
resource "aws_route" "public" {
  route_table_id         = aws_route_table.public.id
  destination_cidr_block = "0.0.0.0/0"
  gateway_id             = aws_internet_gateway.main.id
}
resource "aws_route_table_association" "public" {
  subnet_id      = aws_subnet.public.id
  route_table_id = aws_route_table.public.id
}
resource "aws_route_table" "private" {
  vpc_id = aws_vpc.main.id
  tags   = { Name = "${local.prefix}-private-rt" }
}
resource "aws_route" "private" {
  route_table_id         = aws_route_table.private.id
  destination_cidr_block = "0.0.0.0/0"
  network_interface_id   = aws_instance.server.primary_network_interface_id
}
resource "aws_route_table_association" "private" {
  subnet_id      = aws_subnet.private.id
  route_table_id = aws_route_table.private.id
}

resource "aws_security_group" "server" {
  name        = "${local.prefix}-server-sg"
  description = "Public ingress, restricted SSH, private node and NAT traffic"
  vpc_id      = aws_vpc.main.id
  tags        = { Name = "${local.prefix}-server-sg" }
  ingress {
    description = "HTTP ingress"
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }
  ingress {
    description = "HTTPS ingress"
    from_port   = 443
    to_port     = 443
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }
  ingress {
    description = "SSH from operator IP"
    from_port   = 22
    to_port     = 22
    protocol    = "tcp"
    cidr_blocks = [var.ssh_cidr]
  }
  ingress {
    description = "Private node and forwarded egress (NAT)"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["${local.agent_ip}/32"]
  }
  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["${local.agent_ip}/32"]
  }
  # Web mirrors and registry IPs change. Limit this exception to one outbound TCP port.
  #trivy:ignore:AWS-0104
  egress {
    description = "Ubuntu package mirrors"
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }
  # Web mirrors and registry IPs change. Limit this exception to one outbound TCP port.
  #trivy:ignore:AWS-0104
  egress {
    description = "AWS APIs and container registries"
    from_port   = 443
    to_port     = 443
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }
}
resource "aws_security_group" "agent" {
  name        = "${local.prefix}-agent-sg"
  description = "Private Kubernetes node; traffic only from the server"
  vpc_id      = aws_vpc.main.id
  tags        = { Name = "${local.prefix}-agent-sg" }
  ingress {
    description = "Inter-node Kubernetes and SSH via server"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["${local.server_ip}/32"]
  }
  egress {
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["${local.server_ip}/32"]
  }
  # Web mirrors and registry IPs change. Limit this exception to one outbound TCP port.
  #trivy:ignore:AWS-0104
  egress {
    description = "Ubuntu package mirrors"
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }
  # Web mirrors and registry IPs change. Limit this exception to one outbound TCP port.
  #trivy:ignore:AWS-0104
  egress {
    description = "AWS APIs and container registries"
    from_port   = 443
    to_port     = 443
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }
}
resource "aws_key_pair" "operator" {
  key_name   = "${local.prefix}-ssh"
  public_key = file(pathexpand(var.ssh_public_key_path))
  tags       = { Name = "${local.prefix}-ssh" }
}

resource "aws_s3_bucket" "storage" {
  for_each = toset(["uploads", "backups"])
  bucket   = "${local.prefix}-${each.key}-${data.aws_caller_identity.current.account_id}"
  tags     = { Name = "${local.prefix}-${each.key}" }
}
resource "aws_s3_bucket_public_access_block" "storage" {
  for_each                = aws_s3_bucket.storage
  bucket                  = each.value.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}
resource "aws_kms_key" "storage" {
  description         = "Forum attachments and database backups"
  enable_key_rotation = true
  tags                = { Name = "${local.prefix}-storage" }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "storage" {
  for_each = aws_s3_bucket.storage
  bucket   = each.value.id
  rule {
    bucket_key_enabled = true
    apply_server_side_encryption_by_default {
      sse_algorithm     = "aws:kms"
      kms_master_key_id = aws_kms_key.storage.arn
    }
  }
}
resource "aws_s3_bucket_lifecycle_configuration" "backups" {
  bucket = aws_s3_bucket.storage["backups"].id
  rule {
    id     = "${local.prefix}-retention-30d"
    status = "Enabled"
    filter {}
    expiration { days = 30 }
    abort_incomplete_multipart_upload { days_after_initiation = 1 }
  }
}
resource "aws_ecr_repository" "app" {
  name                 = "${local.prefix}-app"
  image_tag_mutability = "IMMUTABLE"
  image_scanning_configuration { scan_on_push = true }
  encryption_configuration { encryption_type = "AES256" }
  tags = { Name = "${local.prefix}-app" }
}
resource "aws_cloudwatch_log_group" "app" {
  name              = "${local.prefix}-logs"
  retention_in_days = 7
  tags              = { Name = "${local.prefix}-logs" }
}

resource "aws_iam_role" "node" {
  for_each = local.nodes
  name     = "${local.prefix}-${each.key}-role"
  assume_role_policy = jsonencode({
    Version   = "2012-10-17"
    Statement = [{ Effect = "Allow", Action = "sts:AssumeRole", Principal = { Service = "ec2.amazonaws.com" } }]
  })
  tags = { Name = "${local.prefix}-${each.key}-role" }
}
resource "aws_iam_role_policy" "node" {
  for_each = local.nodes
  name     = "${local.prefix}-${each.key}-policy"
  role     = aws_iam_role.node[each.key].id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = concat([
      { Effect = "Allow", Action = ["ecr:GetAuthorizationToken"], Resource = "*" },
      { Effect = "Allow", Action = ["ecr:BatchCheckLayerAvailability", "ecr:GetDownloadUrlForLayer", "ecr:BatchGetImage"], Resource = aws_ecr_repository.app.arn },
      { Effect = "Allow", Action = ["s3:ListBucket", "s3:GetBucketLocation"], Resource = [for b in aws_s3_bucket.storage : b.arn] },
      {
        Effect   = "Allow"
        Action   = ["kms:GenerateDataKey", "kms:Decrypt"]
        Resource = aws_kms_key.storage.arn
        Condition = {
          StringEquals = { "kms:ViaService" = "s3.${var.region}.amazonaws.com" }
        }
      },
      { Effect = "Allow", Action = ["s3:GetObject", "s3:PutObject", "s3:AbortMultipartUpload"], Resource = [for b in aws_s3_bucket.storage : "${b.arn}/*"] },
      { Effect = "Allow", Action = ["ssm:GetParameter", "ssm:GetParameters"], Resource = "arn:${data.aws_partition.current.partition}:ssm:${var.region}:${data.aws_caller_identity.current.account_id}:parameter/${local.prefix}/*" },
      { Effect = "Allow", Action = ["logs:DescribeLogStreams"], Resource = [aws_cloudwatch_log_group.app.arn, "${aws_cloudwatch_log_group.app.arn}:*"] },
      { Effect = "Allow", Action = ["logs:CreateLogStream", "logs:PutLogEvents"], Resource = "${aws_cloudwatch_log_group.app.arn}:*" }
      ], each.key == "server" ? [
      { Effect = "Allow", Action = ["ssm:PutParameter"], Resource = "arn:${data.aws_partition.current.partition}:ssm:${var.region}:${data.aws_caller_identity.current.account_id}:parameter/${local.prefix}/bootstrap/*" }
    ] : [])
  })
}
resource "aws_iam_instance_profile" "node" {
  for_each = local.nodes
  name     = "${local.prefix}-${each.key}-profile"
  role     = aws_iam_role.node[each.key].name
  tags     = { Name = "${local.prefix}-${each.key}-profile" }
}

resource "aws_instance" "server" {
  ami                         = data.aws_ami.ubuntu.id
  instance_type               = var.instance_type
  subnet_id                   = aws_subnet.public.id
  private_ip                  = local.server_ip
  associate_public_ip_address = true
  source_dest_check           = false
  vpc_security_group_ids      = [aws_security_group.server.id]
  key_name                    = aws_key_pair.operator.key_name
  iam_instance_profile        = aws_iam_instance_profile.node["server"].name
  user_data = templatefile("${path.module}/server.sh.tftpl", {
    prefix = local.prefix, region = var.region, server_ip = local.server_ip, private_cidr = local.private_cidr, vpc_cidr = local.vpc_cidr
  })
  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required"
    http_put_response_hop_limit = 2
  }
  root_block_device {
    volume_type           = "gp3"
    volume_size           = 30
    encrypted             = true
    delete_on_termination = true
  }
  tags        = { Name = "${local.prefix}-server" }
  volume_tags = { Name = "${local.prefix}-server-disk" }
  depends_on  = [aws_route.public, aws_route_table_association.public, aws_iam_role_policy.node]
}
resource "aws_instance" "agent" {
  ami                         = data.aws_ami.ubuntu.id
  instance_type               = var.instance_type
  subnet_id                   = aws_subnet.private.id
  private_ip                  = local.agent_ip
  associate_public_ip_address = false
  vpc_security_group_ids      = [aws_security_group.agent.id]
  key_name                    = aws_key_pair.operator.key_name
  iam_instance_profile        = aws_iam_instance_profile.node["agent"].name
  user_data = templatefile("${path.module}/agent.sh.tftpl", {
    prefix = local.prefix, region = var.region, server_ip = local.server_ip, agent_ip = local.agent_ip, server_id = aws_instance.server.id
  })
  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required"
    http_put_response_hop_limit = 2
  }
  root_block_device {
    volume_type           = "gp3"
    volume_size           = 30
    encrypted             = true
    delete_on_termination = true
  }
  tags        = { Name = "${local.prefix}-agent" }
  volume_tags = { Name = "${local.prefix}-agent-disk" }
  depends_on  = [aws_route.private, aws_route_table_association.private, aws_iam_role_policy.node]
}

output "server_public_ip" { value = aws_instance.server.public_ip }
output "server_private_ip" { value = aws_instance.server.private_ip }
output "agent_private_ip" { value = aws_instance.agent.private_ip }
output "instance_ids" { value = [aws_instance.server.id, aws_instance.agent.id] }
output "vpc_id" { value = aws_vpc.main.id }
output "vpc_cidr" { value = aws_vpc.main.cidr_block }
output "subnet_cidrs" { value = [aws_subnet.public.cidr_block, aws_subnet.private.cidr_block] }
output "registry" { value = aws_ecr_repository.app.repository_url }
output "uploads_bucket" { value = aws_s3_bucket.storage["uploads"].bucket }
output "backups_bucket" { value = aws_s3_bucket.storage["backups"].bucket }
output "log_group" { value = aws_cloudwatch_log_group.app.name }
