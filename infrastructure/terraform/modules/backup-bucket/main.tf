# S3 bucket for MongoDB backups.
#
# INTENTIONAL WEAKNESS [W5] (required by the exercise): public READ and public LIST.
# Anyone on the internet can enumerate and download every database dump, which includes
# user records (emails + bcrypt hashes) and all todo data.
#
# Kept: SSE-S3 encryption at rest (SSE-KMS would break anonymous reads), versioning,
# TLS-only access, lifecycle expiry, and CloudTrail data events for access forensics.

resource "aws_s3_bucket" "this" {
  #checkov:skip=CKV2_AWS_6:INTENTIONAL [W5] BPA is present but relaxed for the required public policy
  #checkov:skip=CKV_AWS_145:SSE-KMS would block the anonymous reads the exercise requires; SSE-S3 used
  #checkov:skip=CKV_AWS_18:object access is captured by CloudTrail S3 data events (security module) instead
  bucket        = var.bucket_name
  force_destroy = var.force_destroy
  tags          = { Purpose = "mongodb-backups" }
}

resource "aws_s3_bucket_ownership_controls" "this" {
  bucket = aws_s3_bucket.this.id
  rule {
    object_ownership = "BucketOwnerEnforced" # ACLs disabled; access is policy-only
  }
}

# Block Public Access must be relaxed for the bucket policy below to take effect.
resource "aws_s3_bucket_public_access_block" "this" {
  #checkov:skip=CKV_AWS_54:INTENTIONAL [W5] exercise requires public read/list on the backup bucket
  #checkov:skip=CKV_AWS_56:INTENTIONAL [W5] exercise requires public read/list on the backup bucket
  bucket                  = aws_s3_bucket.this.id
  block_public_acls       = true # ACLs are disabled anyway
  ignore_public_acls      = true
  block_public_policy     = !var.public_read # INTENTIONAL when public_read = true
  restrict_public_buckets = !var.public_read # INTENTIONAL when public_read = true
}

resource "aws_s3_bucket_server_side_encryption_configuration" "this" {
  bucket = aws_s3_bucket.this.id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_s3_bucket_versioning" "this" {
  bucket = aws_s3_bucket.this.id
  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "this" {
  bucket = aws_s3_bucket.this.id
  rule {
    id     = "expire-old-backups"
    status = "Enabled"
    filter {
      prefix = "backups/"
    }
    expiration {
      days = var.retention_days
    }
    noncurrent_version_expiration {
      noncurrent_days = 7
    }
  }
  rule {
    id     = "abort-incomplete-uploads"
    status = "Enabled"
    filter {}
    abort_incomplete_multipart_upload {
      days_after_initiation = 1
    }
  }
}

data "aws_iam_policy_document" "this" {
  dynamic "statement" {
    for_each = var.public_read ? [1] : []
    content {
      sid       = "IntentionalWeaknessPublicRead"
      actions   = ["s3:GetObject"]
      resources = ["${aws_s3_bucket.this.arn}/*"]
      principals {
        type        = "*"
        identifiers = ["*"]
      }
    }
  }

  dynamic "statement" {
    for_each = var.public_read ? [1] : []
    content {
      sid       = "IntentionalWeaknessPublicList"
      actions   = ["s3:ListBucket"]
      resources = [aws_s3_bucket.this.arn]
      principals {
        type        = "*"
        identifiers = ["*"]
      }
    }
  }

  statement {
    sid       = "DenyInsecureTransport"
    effect    = "Deny"
    actions   = ["s3:*"]
    resources = [aws_s3_bucket.this.arn, "${aws_s3_bucket.this.arn}/*"]
    principals {
      type        = "*"
      identifiers = ["*"]
    }
    condition {
      test     = "Bool"
      variable = "aws:SecureTransport"
      values   = ["false"]
    }
  }
}

resource "aws_s3_bucket_policy" "this" {
  bucket     = aws_s3_bucket.this.id
  policy     = data.aws_iam_policy_document.this.json
  depends_on = [aws_s3_bucket_public_access_block.this, aws_s3_bucket_ownership_controls.this]
}
