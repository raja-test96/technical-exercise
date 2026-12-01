# One-time bootstrap (run locally by an account admin; local state, git-ignored):
#   1. S3 bucket for Terraform remote state (versioned, encrypted, TLS-only, private)
#   2. GitHub Actions OIDC identity provider (no long-lived AWS keys in GitHub)
#   3. Three roles, each trusted only for a specific repo + trigger:
#        gha-infra-plan   : PRs and main   -> read-only (terraform plan)
#        gha-infra-apply  : environment `infra-production` (required reviewer) -> admin
#        gha-app-deploy   : environment `app-production` -> push to ECR + deploy to EKS

terraform {
  required_version = ">= 1.10.0"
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
    tags = {
      Project   = var.project
      ManagedBy = "terraform-bootstrap"
    }
  }
}

data "aws_caller_identity" "current" {}

locals {
  account_id = data.aws_caller_identity.current.account_id
  # GitHub "immutable subject" claims embed the numeric owner/repo IDs
  # (repo:<owner>@<owner_id>/<repo>@<repo_id>:...), so a deleted-and-recreated or renamed
  # repo with the same name cannot assume these roles. Check the repo's format with:
  #   gh api repos/<owner>/<repo>/actions/oidc/customization/sub
  repo = (var.github_owner_id != "" && var.github_repo_id != ""
    ? "${var.github_org}@${var.github_owner_id}/${var.github_repo}@${var.github_repo_id}"
  : "${var.github_org}/${var.github_repo}")
  state_bucket = "${var.project}-tfstate-${local.account_id}-${var.region}"
  oidc_url     = "token.actions.githubusercontent.com"
  oidc_arn     = var.create_github_oidc_provider ? aws_iam_openid_connect_provider.github[0].arn : "arn:aws:iam::${local.account_id}:oidc-provider/${local.oidc_url}"
}

# ---------------------------------------------------------------- state bucket
resource "aws_s3_bucket" "state" {
  #checkov:skip=CKV_AWS_18:state bucket access is recorded by CloudTrail; separate access-log bucket not justified for a lab
  bucket = local.state_bucket
  lifecycle {
    prevent_destroy = true
  }
}

resource "aws_s3_bucket_public_access_block" "state" {
  bucket                  = aws_s3_bucket.state.id
  block_public_acls       = true
  ignore_public_acls      = true
  block_public_policy     = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_ownership_controls" "state" {
  bucket = aws_s3_bucket.state.id
  rule {
    object_ownership = "BucketOwnerEnforced"
  }
}

resource "aws_s3_bucket_versioning" "state" {
  bucket = aws_s3_bucket.state.id
  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "state" {
  bucket = aws_s3_bucket.state.id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "aws:kms" # AWS-managed key; state contains generated secrets
    }
    bucket_key_enabled = true
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "state" {
  bucket = aws_s3_bucket.state.id
  rule {
    id     = "trim-old-state-versions"
    status = "Enabled"
    filter {}
    noncurrent_version_expiration {
      noncurrent_days           = 90
      newer_noncurrent_versions = 20
    }
    abort_incomplete_multipart_upload {
      days_after_initiation = 1
    }
  }
}

data "aws_iam_policy_document" "state" {
  statement {
    sid       = "DenyInsecureTransport"
    effect    = "Deny"
    actions   = ["s3:*"]
    resources = [aws_s3_bucket.state.arn, "${aws_s3_bucket.state.arn}/*"]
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

resource "aws_s3_bucket_policy" "state" {
  bucket     = aws_s3_bucket.state.id
  policy     = data.aws_iam_policy_document.state.json
  depends_on = [aws_s3_bucket_public_access_block.state]
}

# ---------------------------------------------------------------- GitHub OIDC
resource "aws_iam_openid_connect_provider" "github" {
  count          = var.create_github_oidc_provider ? 1 : 0
  url            = "https://${local.oidc_url}"
  client_id_list = ["sts.amazonaws.com"]
}

data "aws_iam_policy_document" "trust" {
  for_each = {
    infra-plan  = ["repo:${local.repo}:pull_request", "repo:${local.repo}:ref:refs/heads/main"]
    infra-apply = ["repo:${local.repo}:environment:infra-production"]
    app-deploy  = ["repo:${local.repo}:environment:app-production"]
  }
  statement {
    actions = ["sts:AssumeRoleWithWebIdentity"]
    principals {
      type        = "Federated"
      identifiers = [local.oidc_arn]
    }
    condition {
      test     = "StringEquals"
      variable = "${local.oidc_url}:aud"
      values   = ["sts.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "${local.oidc_url}:sub"
      values   = each.value
    }
  }
}

# ---- plan: read-only + state access
resource "aws_iam_role" "infra_plan" {
  name                 = "${var.project}-gha-infra-plan"
  assume_role_policy   = data.aws_iam_policy_document.trust["infra-plan"].json
  max_session_duration = 3600
}

resource "aws_iam_role_policy_attachment" "infra_plan_readonly" {
  role       = aws_iam_role.infra_plan.name
  policy_arn = "arn:aws:iam::aws:policy/ReadOnlyAccess"
}

data "aws_iam_policy_document" "infra_plan_extra" {
  statement {
    sid       = "StateReadWriteLock"
    actions   = ["s3:GetObject", "s3:PutObject", "s3:DeleteObject"]
    resources = ["${aws_s3_bucket.state.arn}/*"]
  }
  statement {
    sid       = "StateList"
    actions   = ["s3:ListBucket"]
    resources = [aws_s3_bucket.state.arn]
  }
  statement {
    sid       = "RefreshProjectSecrets" # terraform refresh reads secret versions
    actions   = ["secretsmanager:GetSecretValue"]
    resources = ["arn:aws:secretsmanager:${var.region}:${local.account_id}:secret:${var.project}/*"]
  }
  statement {
    sid       = "DecryptViaSecretsManager"
    actions   = ["kms:Decrypt"]
    resources = ["*"]
    condition {
      test     = "StringEquals"
      variable = "kms:ViaService"
      values   = ["secretsmanager.${var.region}.amazonaws.com"]
    }
  }
}

resource "aws_iam_role_policy" "infra_plan_extra" {
  name   = "state-and-secret-refresh"
  role   = aws_iam_role.infra_plan.id
  policy = data.aws_iam_policy_document.infra_plan_extra.json
}

# ---- apply: admin, but only reachable from the approval-gated environment
resource "aws_iam_role" "infra_apply" {
  name                 = "${var.project}-gha-infra-apply"
  assume_role_policy   = data.aws_iam_policy_document.trust["infra-apply"].json
  max_session_duration = 7200 # EKS create/destroy can take ~20 min
}

resource "aws_iam_role_policy_attachment" "infra_apply_admin" {
  #checkov:skip=CKV_AWS_274:ACCEPTED RISK Terraform must create IAM/EKS/VPC; role is only assumable from the approval-gated infra-production environment
  role       = aws_iam_role.infra_apply.name
  policy_arn = "arn:aws:iam::aws:policy/AdministratorAccess"
}

# ---- app deploy: push one ECR repo, describe one cluster, read one secret
data "aws_iam_policy_document" "app_deploy" {
  statement {
    sid       = "EcrAuth"
    actions   = ["ecr:GetAuthorizationToken"]
    resources = ["*"]
  }
  statement {
    sid = "EcrPushTasky"
    actions = [
      "ecr:BatchCheckLayerAvailability", "ecr:InitiateLayerUpload", "ecr:UploadLayerPart",
      "ecr:CompleteLayerUpload", "ecr:PutImage", "ecr:BatchGetImage", "ecr:DescribeImages",
      "ecr:DescribeImageScanFindings", "ecr:GetDownloadUrlForLayer",
    ]
    resources = ["arn:aws:ecr:${var.region}:${local.account_id}:repository/tasky"]
  }
  statement {
    sid       = "DescribeCluster"
    actions   = ["eks:DescribeCluster"]
    resources = ["arn:aws:eks:${var.region}:${local.account_id}:cluster/${var.project}-eks"]
  }
  statement {
    sid       = "ReadAppSecret"
    actions   = ["secretsmanager:GetSecretValue", "secretsmanager:DescribeSecret"]
    resources = ["arn:aws:secretsmanager:${var.region}:${local.account_id}:secret:${var.project}/tasky-app-*"]
  }
  statement {
    sid       = "DecryptViaSecretsManager"
    actions   = ["kms:Decrypt"]
    resources = ["*"]
    condition {
      test     = "StringEquals"
      variable = "kms:ViaService"
      values   = ["secretsmanager.${var.region}.amazonaws.com"]
    }
  }
  # TLS (only used when app_domain is set): find the issued certificate and the ALB, then
  # point the domain at the ALB - record changes only inside the app's own hosted zone.
  statement {
    sid = "DiscoverCertZoneAndAlb"
    actions = [
      "acm:ListCertificates", # list-only actions: AWS supports no resource narrowing
      "route53:ListHostedZonesByName", "elasticloadbalancing:DescribeLoadBalancers",
    ]
    resources = ["*"]
  }
  dynamic "statement" {
    for_each = var.app_domain == "" ? [] : [1]
    content {
      sid       = "ManageAppAliasRecord"
      actions   = ["route53:ChangeResourceRecordSets", "route53:ListResourceRecordSets"]
      resources = [aws_route53_zone.app[0].arn]
    }
  }
  statement {
    sid       = "WatchDnsChange"
    actions   = ["route53:GetChange"]
    resources = ["arn:aws:route53:::change/*"]
  }
}

resource "aws_iam_role" "app_deploy" {
  name                 = "${var.project}-gha-app-deploy"
  assume_role_policy   = data.aws_iam_policy_document.trust["app-deploy"].json
  max_session_duration = 3600
}

resource "aws_iam_role_policy" "app_deploy" {
  name   = "ecr-push-eks-deploy"
  role   = aws_iam_role.app_deploy.id
  policy = data.aws_iam_policy_document.app_deploy.json
}

# ---------------------------------------------------------------- application domain (optional, TLS)
# In the bootstrap stack on purpose: the zone, and with it its 4 name servers, survives
# teardown.sh, so the GoDaddy delegation is a one-time step per AWS account. The certificate
# itself is created and destroyed with the environment (environments/dev/tls.tf).
resource "aws_route53_zone" "app" {
  #checkov:skip=CKV2_AWS_38:DNSSEC needs a DS record at the registrar; out of scope for the lab (listed in remediation.md)
  #checkov:skip=CKV2_AWS_39:query logging not needed for a demo zone
  count         = var.app_domain == "" ? 0 : 1
  name          = var.app_domain
  comment       = "${var.project} application domain (delegated from the registrar)"
  force_destroy = true # validation and alias records are managed by the pipelines
}
