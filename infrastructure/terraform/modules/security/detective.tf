# DETECTIVE CONTROLS
#   AWS Config      : continuous configuration recording + managed rules that flag each
#                     intentional weakness (public bucket, open SSH, ec2:* policy, public IP...)
#   GuardDuty       : threat detection incl. EKS audit-log analysis (e.g. anonymous / admin access)
#   Inspector v2    : CVEs in the outdated OS + MongoDB on EC2, and in ECR images
#   Security Hub    : aggregates all of the above + AWS Foundational Security Best Practices

# ---------------------------------------------------------------- AWS Config
data "aws_iam_policy_document" "config_assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["config.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "config" {
  count              = local.create_recorder ? 1 : 0
  name               = "${var.name}-aws-config"
  assume_role_policy = data.aws_iam_policy_document.config_assume.json
}

resource "aws_iam_role_policy_attachment" "config" {
  count      = local.create_recorder ? 1 : 0
  role       = aws_iam_role.config[0].name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWS_ConfigRole"
}

resource "aws_config_configuration_recorder" "this" {
  count    = local.create_recorder ? 1 : 0
  name     = "${var.name}-recorder"
  role_arn = aws_iam_role.config[0].arn

  # Record only the resource types our rules evaluate (keeps Config cost predictable).
  recording_group {
    all_supported                 = false
    include_global_resource_types = false
    resource_types = [
      "AWS::S3::Bucket",
      "AWS::S3::AccountPublicAccessBlock",
      "AWS::EC2::Instance",
      "AWS::EC2::SecurityGroup",
      "AWS::EC2::VPC",
      "AWS::IAM::Policy",
      "AWS::IAM::Role",
      "AWS::EKS::Cluster",
      "AWS::ECR::Repository",
      "AWS::CloudTrail::Trail",
    ]
  }
}

resource "aws_config_delivery_channel" "this" {
  count          = local.create_recorder ? 1 : 0
  name           = "${var.name}-delivery"
  s3_bucket_name = aws_s3_bucket.audit.id
  s3_key_prefix  = "config"
  depends_on     = [aws_config_configuration_recorder.this, aws_s3_bucket_policy.audit]
}

resource "aws_config_configuration_recorder_status" "this" {
  count      = local.create_recorder ? 1 : 0
  name       = aws_config_configuration_recorder.this[0].name
  is_enabled = true
  depends_on = [aws_config_delivery_channel.this]
}

locals {
  # An account can have only one Config recorder per region. If one already exists (common in
  # managed lab accounts), keep using it and only add our rules on top.
  create_recorder = var.enable_config && var.manage_config_recorder

  # rule name => [AWS managed rule identifier, what it catches in this environment]
  config_rules = {
    "s3-bucket-public-read-prohibited"           = ["S3_BUCKET_PUBLIC_READ_PROHIBITED", "public MongoDB backup bucket [W5]"]
    "s3-bucket-level-public-access-prohibited"   = ["S3_BUCKET_LEVEL_PUBLIC_ACCESS_PROHIBITED", "BPA disabled on backup bucket [W5]"]
    "restricted-ssh"                             = ["INCOMING_SSH_DISABLED", "SSH 0.0.0.0/0 on MongoDB SG [W3]"]
    "iam-policy-no-statements-with-full-access"  = ["IAM_POLICY_NO_STATEMENTS_WITH_FULL_ACCESS", "ec2:* policy on MongoDB role [W4]"]
    "iam-policy-no-statements-with-admin-access" = ["IAM_POLICY_NO_STATEMENTS_WITH_ADMIN_ACCESS", "any *:* customer policy"]
    "ec2-instance-no-public-ip"                  = ["EC2_INSTANCE_NO_PUBLIC_IP", "MongoDB VM has a public IP"]
    "eks-endpoint-no-public-access"              = ["EKS_ENDPOINT_NO_PUBLIC_ACCESS", "public EKS API endpoint (accepted risk)"]
    "eks-secrets-encrypted"                      = ["EKS_SECRETS_ENCRYPTED", "should be COMPLIANT (KMS envelope encryption)"]
    "ec2-imdsv2-check"                           = ["EC2_IMDSV2_CHECK", "should be COMPLIANT (IMDSv2 enforced)"]
    "cloudtrail-enabled"                         = ["CLOUD_TRAIL_ENABLED", "should be COMPLIANT"]
  }
}

resource "aws_config_config_rule" "this" {
  for_each    = var.enable_config ? local.config_rules : {}
  name        = each.key
  description = "Flags: ${each.value[1]}"
  source {
    owner             = "AWS"
    source_identifier = each.value[0]
  }
  depends_on = [aws_config_configuration_recorder.this]
}

# ---------------------------------------------------------------- GuardDuty
resource "aws_guardduty_detector" "this" {
  count                        = var.enable_guardduty ? 1 : 0
  enable                       = true
  finding_publishing_frequency = "FIFTEEN_MINUTES"
}

resource "aws_guardduty_detector_feature" "eks_audit_logs" {
  count       = var.enable_guardduty ? 1 : 0
  detector_id = aws_guardduty_detector.this[0].id
  name        = "EKS_AUDIT_LOGS"
  status      = "ENABLED"
}

resource "aws_guardduty_detector_feature" "runtime" {
  count       = var.enable_guardduty && var.enable_guardduty_runtime ? 1 : 0
  detector_id = aws_guardduty_detector.this[0].id
  name        = "RUNTIME_MONITORING"
  status      = "ENABLED"
  additional_configuration {
    name   = "EKS_ADDON_MANAGEMENT"
    status = "ENABLED"
  }
}

# ---------------------------------------------------------------- Inspector v2
resource "aws_inspector2_enabler" "this" {
  count          = var.enable_inspector ? 1 : 0
  account_ids    = [local.account_id]
  resource_types = ["EC2", "ECR"]

  # Disabling Inspector takes longer than the provider's 5-minute default (it timed out in a
  # real teardown with EC2 still DISABLING), so allow more time in both directions.
  timeouts {
    create = "15m"
    delete = "20m"
  }
}

# ---------------------------------------------------------------- Security Hub (CSPM)
resource "aws_securityhub_account" "this" {
  count                     = var.enable_securityhub ? 1 : 0
  enable_default_standards  = false
  control_finding_generator = "SECURITY_CONTROL"
  auto_enable_controls      = true
}

resource "aws_securityhub_standards_subscription" "fsbp" {
  count         = var.enable_securityhub ? 1 : 0
  standards_arn = "arn:aws:securityhub:${var.region}::standards/aws-foundational-security-best-practices/v/1.0.0"
  depends_on    = [aws_securityhub_account.this]
}
