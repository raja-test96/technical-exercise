data "aws_caller_identity" "current" {}

data "aws_availability_zones" "available" {
  #checkov:skip=CKV_AWS_394:first two AZs of the region are used deliberately; subnets pin the AZ at creation
  state = "available"
}

locals {
  name         = var.project
  cluster_name = "${var.project}-eks"
  account_id   = data.aws_caller_identity.current.account_id
  azs          = slice(data.aws_availability_zones.available.names, 0, 2)
  repo_root    = "${path.root}/../../../.."

  # GitHub Actions roles (created by ../../bootstrap) always get cluster-admin access entries,
  # plus any human principals passed in. Principals from another AWS account are dropped (with
  # a warning, see the check below), so a stale CLUSTER_ADMIN_PRINCIPALS_JSON left over from a
  # previous account cannot break a deploy into a new one.
  human_admins = {
    for k, arn in var.cluster_admin_principal_arns : k => arn
    if try(split(":", arn)[4], "") == local.account_id
  }
  cluster_admins = merge(
    {
      gha-infra-apply = "arn:aws:iam::${local.account_id}:role/${var.project}-gha-infra-apply"
      gha-app-deploy  = "arn:aws:iam::${local.account_id}:role/${var.project}-gha-app-deploy"
    },
    local.human_admins,
  )
}

check "cluster_admins_in_this_account" {
  assert {
    condition     = length(local.human_admins) == length(var.cluster_admin_principal_arns)
    error_message = "Ignored cluster_admin_principal_arns from another AWS account: ${join(", ", [for k, v in var.cluster_admin_principal_arns : k if !contains(keys(local.human_admins), k)])}. Re-run scripts/configure-github.sh --variables with this account's credentials."
  }
}

# ---------------------------------------------------------------- security baseline
module "security" {
  source = "../../modules/security"

  name                   = local.name
  region                 = var.region
  backup_bucket_arn      = "arn:aws:s3:::${local.backup_bucket_name}"
  alert_email            = var.alert_email
  enable_config          = var.enable_config
  manage_config_recorder = var.manage_config_recorder
  enable_guardduty       = var.enable_guardduty
  enable_inspector       = var.enable_inspector
  enable_securityhub     = var.enable_securityhub
}

# ---------------------------------------------------------------- network
module "network" {
  source = "../../modules/network"

  name            = local.name
  region          = var.region
  cluster_name    = local.cluster_name
  cidr            = var.vpc_cidr
  azs             = local.azs
  public_subnets  = var.public_subnet_cidrs
  private_subnets = var.private_subnet_cidrs
  kms_key_arn     = module.security.kms_key_arn
}

# ---------------------------------------------------------------- container registry
module "ecr" {
  source      = "../../modules/ecr"
  name        = "tasky"
  kms_key_arn = module.security.kms_key_arn
}

# ---------------------------------------------------------------- backups bucket
locals {
  backup_bucket_name = "${var.project}-mongo-backups-${local.account_id}"
}

module "backup_bucket" {
  source      = "../../modules/backup-bucket"
  bucket_name = local.backup_bucket_name
  public_read = true # INTENTIONAL WEAKNESS [W5]
}

# ---------------------------------------------------------------- EKS
module "eks" {
  source = "../../modules/eks"

  name                         = local.cluster_name
  kubernetes_version           = var.kubernetes_version
  private_subnet_ids           = module.network.private_subnet_ids
  endpoint_public_access_cidrs = var.eks_public_access_cidrs
  cluster_admin_principal_arns = local.cluster_admins
  kms_key_arn                  = module.security.kms_key_arn
  node_instance_types          = var.node_instance_types
  node_desired_size            = var.node_desired_size
}

# ---------------------------------------------------------------- secrets
# Alphanumeric only: they are embedded in a MongoDB URI and a mongo shell script.
resource "random_password" "mongo" {
  for_each = toset(["admin", "app", "backup"])
  length   = 32
  special  = false
}

resource "random_password" "jwt" {
  length  = 48
  special = false
}

resource "aws_secretsmanager_secret" "mongodb" {
  #checkov:skip=CKV2_AWS_57:rotation needs a Lambda that also updates MongoDB users; listed in remediation.md
  name                    = "${var.project}/mongodb"
  description             = "MongoDB VM user credentials (read by the VM at boot and by the backup job)"
  kms_key_id              = module.security.kms_key_arn
  recovery_window_in_days = 0 # lab: allow immediate re-create after destroy
}

resource "aws_secretsmanager_secret_version" "mongodb" {
  secret_id = aws_secretsmanager_secret.mongodb.id
  secret_string = jsonencode({
    admin_username  = "admin"
    admin_password  = random_password.mongo["admin"].result
    app_username    = "tasky"
    app_password    = random_password.mongo["app"].result
    app_database    = "go-mongodb"
    backup_username = "backup"
    backup_password = random_password.mongo["backup"].result
  })
}

resource "aws_secretsmanager_secret" "tasky_app" {
  #checkov:skip=CKV2_AWS_57:rotation needs a Lambda that also updates MongoDB users; listed in remediation.md
  name                    = "${var.project}/tasky-app"
  description             = "Tasky runtime config (MONGODB_URI, SECRET_KEY) synced into a Kubernetes Secret by the app pipeline"
  kms_key_id              = module.security.kms_key_arn
  recovery_window_in_days = 0
}

resource "aws_secretsmanager_secret_version" "tasky_app" {
  secret_id = aws_secretsmanager_secret.tasky_app.id
  secret_string = jsonencode({
    MONGODB_URI = "mongodb://tasky:${random_password.mongo["app"].result}@${module.mongodb_vm.private_ip}:27017/go-mongodb?authSource=admin"
    SECRET_KEY  = random_password.jwt.result
  })
}

# ---------------------------------------------------------------- MongoDB VM
module "mongodb_vm" {
  source = "../../modules/mongodb-vm"

  name                               = "${local.name}-mongodb"
  region                             = var.region
  vpc_id                             = module.network.vpc_id
  subnet_id                          = module.network.public_subnet_ids[0]
  instance_type                      = var.mongodb_instance_type
  ssh_public_key                     = var.ssh_public_key
  ssh_ingress_cidrs                  = ["0.0.0.0/0"] # INTENTIONAL WEAKNESS [W3]
  mongodb_allowed_security_group_ids = [module.eks.cluster_security_group_id]
  mongodb_version                    = var.mongodb_version
  backup_bucket_name                 = module.backup_bucket.bucket_name
  backup_bucket_arn                  = module.backup_bucket.bucket_arn
  mongo_secret_arn                   = aws_secretsmanager_secret.mongodb.arn
  kms_key_arn                        = module.security.kms_key_arn
  permissions_boundary_arn           = module.security.workload_boundary_arn
  install_script                     = file("${local.repo_root}/database/installation/install-mongodb.sh")
  backup_script                      = file("${local.repo_root}/database/backup/mongo-backup.sh")

  # The VM reads this secret during first boot.
  depends_on = [aws_secretsmanager_secret_version.mongodb]
}
