# One customer-managed key for the platform: EKS Secrets, Secrets Manager, ECR,
# CloudTrail log files, CloudWatch log groups and the alert SNS topic.

data "aws_iam_policy_document" "kms" {
  #checkov:skip=CKV_AWS_109:standard key-policy root statement; "*" in a key policy means this key only
  #checkov:skip=CKV_AWS_111:standard key-policy root statement; "*" in a key policy means this key only
  #checkov:skip=CKV_AWS_356:standard key-policy root statement; "*" in a key policy means this key only
  statement {
    sid       = "AccountRootFullAccess" # enables IAM policies to grant use of the key
    actions   = ["kms:*"]
    resources = ["*"]
    principals {
      type        = "AWS"
      identifiers = ["arn:aws:iam::${local.account_id}:root"]
    }
  }

  statement {
    sid       = "CloudWatchLogs"
    actions   = ["kms:Encrypt*", "kms:Decrypt*", "kms:ReEncrypt*", "kms:GenerateDataKey*", "kms:Describe*"]
    resources = ["*"]
    principals {
      type        = "Service"
      identifiers = ["logs.${var.region}.amazonaws.com"]
    }
    condition {
      test     = "ArnLike"
      variable = "kms:EncryptionContext:aws:logs:arn"
      values   = ["arn:aws:logs:${var.region}:${local.account_id}:log-group:*"]
    }
  }

  statement {
    sid       = "CloudTrailEncryptLogs"
    actions   = ["kms:GenerateDataKey*"]
    resources = ["*"]
    principals {
      type        = "Service"
      identifiers = ["cloudtrail.amazonaws.com"]
    }
    condition {
      test     = "StringLike"
      variable = "kms:EncryptionContext:aws:cloudtrail:arn"
      values   = ["arn:aws:cloudtrail:*:${local.account_id}:trail/*"]
    }
    condition {
      test     = "StringEquals"
      variable = "aws:SourceArn"
      values   = [local.trail_arn]
    }
  }

  statement {
    sid       = "CloudTrailDescribeKey"
    actions   = ["kms:DescribeKey"]
    resources = ["*"]
    principals {
      type        = "Service"
      identifiers = ["cloudtrail.amazonaws.com"]
    }
  }

  # Log delivery into the KMS-encrypted log groups also calls kms:GenerateDataKey with the
  # delivering role's own credentials (VPC flow logs role, CloudTrail -> CloudWatch Logs role,
  # EKS service-linked role for control-plane logs). Without this, each delivery left an
  # AccessDenied in CloudTrail every few minutes and kept the UnauthorizedAPICalls alarm red.
  # Matched by aws:PrincipalArn (not as principals) so the policy stays valid in a fresh
  # account where the EKS service-linked role doesn't exist yet.
  statement {
    sid       = "LogDeliveryRoles"
    actions   = ["kms:GenerateDataKey*"]
    resources = ["*"]
    principals {
      type        = "AWS"
      identifiers = ["*"]
    }
    condition {
      test     = "StringEquals"
      variable = "aws:PrincipalAccount"
      values   = [local.account_id]
    }
    condition {
      test     = "ArnEquals"
      variable = "aws:PrincipalArn"
      values = [
        "arn:aws:iam::${local.account_id}:role/${var.name}-vpc-flow-logs",
        "arn:aws:iam::${local.account_id}:role/${var.name}-cloudtrail-to-cwl",
        "arn:aws:iam::${local.account_id}:role/aws-service-role/eks.amazonaws.com/AWSServiceRoleForAmazonEKS",
      ]
    }
  }

  statement {
    sid       = "CloudWatchAlarmsToEncryptedSNS"
    actions   = ["kms:Decrypt", "kms:GenerateDataKey*"]
    resources = ["*"]
    principals {
      type        = "Service"
      identifiers = ["cloudwatch.amazonaws.com"]
    }
  }
}

resource "aws_kms_key" "platform" {
  description             = "${var.name} platform key"
  enable_key_rotation     = true
  deletion_window_in_days = 7
  policy                  = data.aws_iam_policy_document.kms.json
}

resource "aws_kms_alias" "platform" {
  name          = "alias/${var.name}"
  target_key_id = aws_kms_key.platform.key_id
}
