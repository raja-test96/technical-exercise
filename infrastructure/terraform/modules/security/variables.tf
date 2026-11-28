variable "name" {
  description = "Name prefix."
  type        = string
}

variable "region" {
  description = "AWS region."
  type        = string
}

variable "backup_bucket_arn" {
  description = "Public backup bucket; its object-level access is logged as CloudTrail data events."
  type        = string
}

variable "log_retention_days" {
  description = "CloudWatch Logs retention for the trail log group."
  type        = number
  default     = 30
}

variable "audit_log_retention_days" {
  description = "S3 retention for CloudTrail/Config files."
  type        = number
  default     = 90
}

variable "force_destroy" {
  description = "Allow destroying the audit bucket with content (lab teardown only)."
  type        = bool
  default     = true
}

variable "alert_email" {
  description = "Optional e-mail subscribed to security alarms (requires confirming the AWS e-mail)."
  type        = string
  default     = ""
}

variable "enable_config" {
  description = "Create the AWS Config rules (and, with manage_config_recorder, the recorder)."
  type        = bool
  default     = true
}

variable "manage_config_recorder" {
  description = "Create our own Config recorder. Set false when the account already has one (only one per region is allowed); the rules then use the existing recorder."
  type        = bool
  default     = true
}

variable "enable_guardduty" {
  description = "Create a GuardDuty detector (fails if one already exists in the region)."
  type        = bool
  default     = true
}

variable "enable_guardduty_runtime" {
  description = "Enable GuardDuty Runtime Monitoring for EKS (deploys an agent add-on; extra cost)."
  type        = bool
  default     = false
}

variable "enable_inspector" {
  description = "Enable Amazon Inspector for EC2 and ECR."
  type        = bool
  default     = true
}

variable "enable_securityhub" {
  description = "Enable Security Hub CSPM + AWS Foundational Security Best Practices."
  type        = bool
  default     = true
}

variable "enable_ebs_default_encryption" {
  description = "Turn on EBS encryption by default for the region (account-level setting)."
  type        = bool
  default     = true
}

variable "boundary_allowed_instance_types" {
  description = "Instance types a boundary-limited role may launch."
  type        = list(string)
  default     = ["t3.micro", "t3.small", "t3.medium"]
}
