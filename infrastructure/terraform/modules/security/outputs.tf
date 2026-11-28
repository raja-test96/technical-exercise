output "kms_key_arn" {
  value = aws_kms_key.platform.arn
}

output "workload_boundary_arn" {
  value = aws_iam_policy.workload_boundary.arn
}

output "cloudtrail_name" {
  value = aws_cloudtrail.this.name
}

output "cloudtrail_log_group" {
  value = aws_cloudwatch_log_group.trail.name
}

output "audit_bucket" {
  value = aws_s3_bucket.audit.id
}

output "alerts_topic_arn" {
  value = aws_sns_topic.alerts.arn
}

output "config_rule_names" {
  value = [for r in aws_config_config_rule.this : r.name]
}

output "guardduty_detector_id" {
  value = try(aws_guardduty_detector.this[0].id, null)
}
