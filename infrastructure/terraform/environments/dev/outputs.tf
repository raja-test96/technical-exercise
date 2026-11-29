output "region" {
  value = var.region
}

output "vpc_id" {
  value = module.network.vpc_id
}

output "public_subnet_ids" {
  value = module.network.public_subnet_ids
}

output "private_subnet_ids" {
  value = module.network.private_subnet_ids
}

output "cluster_name" {
  value = module.eks.cluster_name
}

output "cluster_version" {
  value = module.eks.cluster_version
}

output "kubeconfig_command" {
  value = "aws eks update-kubeconfig --region ${var.region} --name ${module.eks.cluster_name}"
}

output "ecr_repository_url" {
  value = module.ecr.repository_url
}

output "mongodb_instance_id" {
  value = module.mongodb_vm.instance_id
}

output "mongodb_public_ip" {
  value = module.mongodb_vm.public_ip
}

output "mongodb_private_ip" {
  value = module.mongodb_vm.private_ip
}

output "mongodb_ami_name" {
  value = module.mongodb_vm.ami_name
}

output "mongodb_ssh_command" {
  value = "ssh -i ~/.ssh/wiz-exercise-mongo ubuntu@${module.mongodb_vm.public_ip}"
}

output "mongodb_role_name" {
  value = module.mongodb_vm.role_name
}

output "backup_bucket" {
  value = module.backup_bucket.bucket_name
}

output "backup_bucket_public_list_url" {
  value = module.backup_bucket.public_list_url
}

output "tasky_app_secret_name" {
  value = aws_secretsmanager_secret.tasky_app.name
}

output "cloudtrail_name" {
  value = module.security.cloudtrail_name
}

output "cloudtrail_log_group" {
  value = module.security.cloudtrail_log_group
}

output "config_rule_names" {
  value = module.security.config_rule_names
}

output "workload_boundary_arn" {
  value = module.security.workload_boundary_arn
}

output "tls_enabled" {
  value = local.tls_enabled
}

output "certificate_arn" {
  value = try(aws_acm_certificate_validation.app[0].certificate_arn, "")
}

output "app_url" {
  value = local.tls_enabled ? "https://${var.app_domain}" : "http://<alb-hostname> (TLS off)"
}
