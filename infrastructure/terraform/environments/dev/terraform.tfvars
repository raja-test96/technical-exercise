# Non-sensitive defaults for the dev lab. Account-specific values (ssh_public_key,
# cluster_admin_principal_arns, alert_email) are passed as TF_VAR_* from GitHub
# variables in CI, or from a git-ignored local.auto.tfvars when running locally.
project            = "wiz-exercise"
region             = "us-east-1"
kubernetes_version = "1.36"
node_desired_size  = 2
mongodb_version    = "4.4.29"
