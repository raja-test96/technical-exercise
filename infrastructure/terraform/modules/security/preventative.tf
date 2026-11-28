# PREVENTATIVE CONTROLS
#
# 1) Permissions boundary for workload roles (attached to the MongoDB VM role).
#    The exercise REQUIRES the VM to have ec2:* ("able to create VMs"). The boundary keeps
#    that capability but caps the blast radius if the VM is compromised:
#      - no large/GPU instance types (crypto-mining), only in our region, IMDSv2 mandatory
#      - no IAM writes (cannot mint a new admin role/user, cannot remove its own boundary)
#      - cannot disable or tamper with audit/detection (CloudTrail, Config, GuardDuty, ...)
#    Effective permissions = identity policy ∩ boundary, so an explicit Deny here always wins.
#
# 2) EBS encryption by default (account/region setting): every new volume is encrypted,
#    including volumes an attacker might create from the VM.
#
# Other preventative controls live elsewhere: ECR immutable tags (ecr module), S3 TLS-only
# policies, Pod Security Admission on the app namespace (kubernetes/), and the CI/CD gates
# (Checkov / Trivy / govulncheck block deployment).

data "aws_iam_policy_document" "workload_boundary" {
  #checkov:skip=CKV_AWS_1:permissions BOUNDARY - grants nothing; Allow * is the ceiling, explicit Denies are the control
  #checkov:skip=CKV_AWS_49:permissions BOUNDARY - grants nothing
  #checkov:skip=CKV_AWS_107:permissions BOUNDARY - grants nothing
  #checkov:skip=CKV_AWS_108:permissions BOUNDARY - grants nothing
  #checkov:skip=CKV_AWS_109:permissions BOUNDARY - grants nothing
  #checkov:skip=CKV_AWS_110:permissions BOUNDARY - grants nothing
  #checkov:skip=CKV_AWS_111:permissions BOUNDARY - grants nothing
  #checkov:skip=CKV_AWS_356:permissions BOUNDARY - grants nothing
  statement {
    sid       = "AllowWithinBoundary"
    actions   = ["*"]
    resources = ["*"]
  }

  statement {
    sid       = "DenyAuditAndDetectionTampering"
    effect    = "Deny"
    resources = ["*"]
    actions = [
      "cloudtrail:StopLogging", "cloudtrail:DeleteTrail", "cloudtrail:UpdateTrail",
      "cloudtrail:PutEventSelectors", "cloudtrail:PutInsightSelectors",
      "config:StopConfigurationRecorder", "config:DeleteConfigurationRecorder",
      "config:DeleteDeliveryChannel", "config:PutConfigurationRecorder", "config:DeleteConfigRule",
      "guardduty:DeleteDetector", "guardduty:UpdateDetector", "guardduty:UpdateDetectorFeature",
      "guardduty:CreateIPSet", "guardduty:UpdateIPSet",
      "securityhub:DisableSecurityHub", "securityhub:BatchDisableStandards",
      "inspector2:Disable",
      "ec2:DeleteFlowLogs",
      "logs:DeleteLogGroup", "logs:DeleteLogStream", "logs:PutRetentionPolicy",
    ]
  }

  statement {
    sid       = "DenyIamPrivilegeEscalation"
    effect    = "Deny"
    resources = ["*"]
    actions = [
      "iam:Create*", "iam:Delete*", "iam:Attach*", "iam:Detach*", "iam:Put*", "iam:Update*",
      "iam:AddUserToGroup", "iam:AddRoleToInstanceProfile", "iam:RemoveRoleFromInstanceProfile",
      "iam:SetDefaultPolicyVersion", "iam:Tag*", "iam:Untag*",
      "sts:AssumeRole",
    ]
  }

  statement {
    sid       = "DenyLargeInstanceTypes"
    effect    = "Deny"
    actions   = ["ec2:RunInstances", "ec2:StartInstances", "ec2:ModifyInstanceAttribute"]
    resources = ["arn:aws:ec2:*:*:instance/*"]
    condition {
      test     = "StringNotLike"
      variable = "ec2:InstanceType"
      values   = var.boundary_allowed_instance_types
    }
  }

  statement {
    sid       = "DenyInstancesWithoutIMDSv2"
    effect    = "Deny"
    actions   = ["ec2:RunInstances"]
    resources = ["arn:aws:ec2:*:*:instance/*"]
    condition {
      test     = "StringNotEquals"
      variable = "ec2:MetadataHttpTokens"
      values   = ["required"]
    }
  }

  statement {
    sid         = "DenyOutsideHomeRegion"
    effect      = "Deny"
    not_actions = ["iam:*", "sts:*", "s3:*", "cloudfront:*", "route53:*", "support:*"]
    resources   = ["*"]
    condition {
      test     = "StringNotEquals"
      variable = "aws:RequestedRegion"
      values   = [var.region]
    }
  }
}

resource "aws_iam_policy" "workload_boundary" {
  name        = "${var.name}-workload-boundary"
  description = "Permissions boundary (preventative guardrail) for workload roles"
  policy      = data.aws_iam_policy_document.workload_boundary.json
}

resource "aws_ebs_encryption_by_default" "this" {
  count   = var.enable_ebs_default_encryption ? 1 : 0
  enabled = true
}
