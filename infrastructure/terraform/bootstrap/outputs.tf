output "state_bucket" {
  description = "Set as GitHub variable TF_STATE_BUCKET and pass to terraform init -backend-config."
  value       = aws_s3_bucket.state.bucket
}

output "infra_plan_role_arn" {
  description = "GitHub variable AWS_INFRA_PLAN_ROLE_ARN"
  value       = aws_iam_role.infra_plan.arn
}

output "infra_apply_role_arn" {
  description = "GitHub variable AWS_INFRA_APPLY_ROLE_ARN"
  value       = aws_iam_role.infra_apply.arn
}

output "app_deploy_role_arn" {
  description = "GitHub variable AWS_APP_DEPLOY_ROLE_ARN"
  value       = aws_iam_role.app_deploy.arn
}
