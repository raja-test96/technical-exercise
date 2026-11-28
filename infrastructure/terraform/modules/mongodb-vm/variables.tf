variable "name" {
  description = "Name prefix for the MongoDB VM resources."
  type        = string
}

variable "region" {
  description = "AWS region."
  type        = string
}

variable "vpc_id" {
  description = "VPC ID."
  type        = string
}

variable "subnet_id" {
  description = "PUBLIC subnet for the VM (per the exercise diagram)."
  type        = string
}

variable "instance_type" {
  description = "EC2 instance type."
  type        = string
  default     = "t3.small"
}

variable "root_volume_size_gb" {
  description = "Root volume size (holds the database)."
  type        = number
  default     = 20
}

variable "ssh_public_key" {
  description = "OpenSSH public key for the ubuntu user."
  type        = string
}

variable "ssh_ingress_cidrs" {
  description = "CIDRs allowed to SSH. Default 0.0.0.0/0 is an INTENTIONAL weakness."
  type        = list(string)
  default     = ["0.0.0.0/0"]
}

variable "mongodb_allowed_security_group_ids" {
  description = "Security groups allowed to reach 27017 (the EKS cluster SG)."
  type        = list(string)
}

variable "mongodb_version" {
  description = "Exact (outdated) MongoDB package version to install and hold."
  type        = string
  default     = "4.4.29"
}

variable "backup_schedule" {
  description = "systemd OnCalendar expression for the daily backup."
  type        = string
  default     = "*-*-* 02:00:00 UTC"
}

variable "backup_bucket_name" {
  description = "S3 bucket receiving backups."
  type        = string
}

variable "backup_bucket_arn" {
  description = "ARN of the backup bucket."
  type        = string
}

variable "mongo_secret_arn" {
  description = "Secrets Manager secret holding the MongoDB user credentials."
  type        = string
}

variable "kms_key_arn" {
  description = "KMS key that encrypts the secret."
  type        = string
}

variable "permissions_boundary_arn" {
  description = "Permissions boundary applied to the VM role (preventative guardrail)."
  type        = string
}

variable "install_script" {
  description = "Contents of database/installation/install-mongodb.sh."
  type        = string
}

variable "backup_script" {
  description = "Contents of database/backup/mongo-backup.sh."
  type        = string
}
