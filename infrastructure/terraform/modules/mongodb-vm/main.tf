# MongoDB VM in the PUBLIC subnet.
#
# INTENTIONAL WEAKNESSES (required by the Wiz exercise; isolated lab only):
#   [W1] Outdated OS: Ubuntu 20.04 LTS (standard support ended May 2025)
#   [W2] Outdated database: MongoDB 4.4.x (EOL Feb 2024), version held by apt-mark
#   [W3] SSH (22/tcp) open to 0.0.0.0/0
#   [W4] Over-permissive instance role: ec2:* (can create VMs) + iam:PassRole on *
# Mitigations we keep: MongoDB auth on, 27017 only from the EKS cluster SG, IMDSv2 required,
# encrypted root volume, key-only SSH, and a permissions boundary (preventative control)
# that caps what [W4] can actually do.

data "aws_ami" "ubuntu_focal" {
  most_recent        = true
  owners             = ["099720109477"] # Canonical
  include_deprecated = true             # focal AMIs are past their deprecation date

  filter {
    name   = "name"
    values = ["ubuntu/images/hvm-ssd/ubuntu-focal-20.04-amd64-server-*"]
  }
  filter {
    name   = "virtualization-type"
    values = ["hvm"]
  }
}

# ---------------------------------------------------------------- network
resource "aws_security_group" "mongodb" {
  name        = "${var.name}-sg"
  description = "MongoDB VM: SSH from anywhere (intentional), 27017 from EKS only"
  vpc_id      = var.vpc_id
  tags        = { Name = "${var.name}-sg" }
}

# [W3] INTENTIONAL: SSH exposed to the internet.
resource "aws_vpc_security_group_ingress_rule" "ssh" {
  for_each          = toset(var.ssh_ingress_cidrs)
  security_group_id = aws_security_group.mongodb.id
  description       = "INTENTIONAL WEAKNESS: SSH from the internet"
  ip_protocol       = "tcp"
  from_port         = 22
  to_port           = 22
  cidr_ipv4         = each.value
}

# MongoDB reachable only from the EKS cluster security group (nodes + pods).
resource "aws_vpc_security_group_ingress_rule" "mongodb_from_eks" {
  # count, not for_each: the SG IDs are unknown until apply, but the list length is known.
  count                        = length(var.mongodb_allowed_security_group_ids)
  security_group_id            = aws_security_group.mongodb.id
  description                  = "MongoDB from EKS cluster SG only"
  ip_protocol                  = "tcp"
  from_port                    = 27017
  to_port                      = 27017
  referenced_security_group_id = var.mongodb_allowed_security_group_ids[count.index]
}

resource "aws_vpc_security_group_egress_rule" "all" {
  security_group_id = aws_security_group.mongodb.id
  description       = "Package repos, AWS APIs (Secrets Manager, S3)"
  ip_protocol       = "-1"
  cidr_ipv4         = "0.0.0.0/0"
}

resource "aws_key_pair" "this" {
  key_name   = "${var.name}-ssh"
  public_key = var.ssh_public_key
}

# ---------------------------------------------------------------- IAM
data "aws_iam_policy_document" "assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["ec2.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "mongodb" {
  name                 = "${var.name}-role"
  assume_role_policy   = data.aws_iam_policy_document.assume.json
  permissions_boundary = var.permissions_boundary_arn
}

# [W4] INTENTIONAL: lets anyone on the VM create/modify/terminate VMs and pass roles to them.
data "aws_iam_policy_document" "overly_permissive" {
  #checkov:skip=CKV_AWS_107:INTENTIONAL [W4] exercise requires an over-permissive VM role
  #checkov:skip=CKV_AWS_109:INTENTIONAL [W4] exercise requires an over-permissive VM role
  #checkov:skip=CKV_AWS_110:INTENTIONAL [W4] exercise requires an over-permissive VM role
  #checkov:skip=CKV_AWS_111:INTENTIONAL [W4] exercise requires an over-permissive VM role
  #checkov:skip=CKV_AWS_356:INTENTIONAL [W4] exercise requires an over-permissive VM role
  statement {
    sid       = "IntentionalWeaknessFullEC2"
    actions   = ["ec2:*"]
    resources = ["*"]
  }
  statement {
    sid       = "IntentionalWeaknessPassAnyRole"
    actions   = ["iam:PassRole", "iam:ListInstanceProfiles", "iam:ListRoles"]
    resources = ["*"]
  }
}

resource "aws_iam_policy" "overly_permissive" {
  name        = "${var.name}-intentionally-overpermissive"
  description = "INTENTIONAL WEAKNESS (Wiz exercise): ec2:* and iam:PassRole on *"
  policy      = data.aws_iam_policy_document.overly_permissive.json
}

resource "aws_iam_role_policy_attachment" "overly_permissive" {
  role       = aws_iam_role.mongodb.name
  policy_arn = aws_iam_policy.overly_permissive.arn
}

# What the VM legitimately needs: read its secret, write backups.
data "aws_iam_policy_document" "workload" {
  statement {
    sid       = "ReadMongoSecret"
    actions   = ["secretsmanager:GetSecretValue"]
    resources = [var.mongo_secret_arn]
  }
  statement {
    sid       = "DecryptSecret"
    actions   = ["kms:Decrypt"]
    resources = [var.kms_key_arn]
    condition {
      test     = "StringEquals"
      variable = "kms:ViaService"
      values   = ["secretsmanager.${var.region}.amazonaws.com"]
    }
  }
  statement {
    sid       = "WriteBackups"
    actions   = ["s3:PutObject"]
    resources = ["${var.backup_bucket_arn}/backups/*"]
  }
  statement {
    sid       = "ListBackups"
    actions   = ["s3:ListBucket"]
    resources = [var.backup_bucket_arn]
  }
}

resource "aws_iam_role_policy" "workload" {
  name   = "mongodb-workload"
  role   = aws_iam_role.mongodb.id
  policy = data.aws_iam_policy_document.workload.json
}

# SSM agent (preinstalled on Ubuntu AMIs): Session Manager access + Amazon Inspector inventory.
resource "aws_iam_role_policy_attachment" "ssm" {
  role       = aws_iam_role.mongodb.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_instance_profile" "mongodb" {
  name = "${var.name}-profile"
  role = aws_iam_role.mongodb.name
}

# ---------------------------------------------------------------- instance
resource "aws_instance" "mongodb" {
  #checkov:skip=CKV_AWS_88:INTENTIONAL exercise places the MongoDB VM in a public subnet with SSH exposed
  #checkov:skip=CKV_AWS_126:lab cost trade-off; basic 5-minute monitoring is sufficient
  ami                         = data.aws_ami.ubuntu_focal.id
  instance_type               = var.instance_type
  subnet_id                   = var.subnet_id
  associate_public_ip_address = true
  vpc_security_group_ids      = [aws_security_group.mongodb.id]
  key_name                    = aws_key_pair.this.key_name
  iam_instance_profile        = aws_iam_instance_profile.mongodb.name
  monitoring                  = false
  ebs_optimized               = true

  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required"
    http_put_response_hop_limit = 1
  }

  root_block_device {
    volume_size           = var.root_volume_size_gb
    volume_type           = "gp3"
    encrypted             = true
    delete_on_termination = true
  }

  # Non-secret config + the two scripts. Passwords are fetched from Secrets Manager at boot.
  user_data = templatefile("${path.module}/user-data.sh.tftpl", {
    region          = var.region
    secret_id       = var.mongo_secret_arn
    bucket          = var.backup_bucket_name
    mongodb_version = var.mongodb_version
    backup_schedule = var.backup_schedule
    install_b64     = base64encode(var.install_script)
    backup_b64      = base64encode(var.backup_script)
  })

  tags = {
    Name = var.name
    Role = "mongodb"
  }

  lifecycle {
    # Don't rebuild the database VM just because Canonical published a newer AMI or the
    # bootstrap script changed; use `terraform apply -replace=...` deliberately instead.
    ignore_changes = [ami, user_data]
  }

  depends_on = [aws_iam_role_policy.workload]
}
