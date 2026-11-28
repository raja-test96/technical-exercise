variable "name" {
  description = "EKS cluster name."
  type        = string
}

variable "kubernetes_version" {
  description = "EKS Kubernetes version (must be in standard support)."
  type        = string
}

variable "private_subnet_ids" {
  description = "Private subnets for the control-plane ENIs and worker nodes."
  type        = list(string)
}

variable "endpoint_public_access_cidrs" {
  description = "CIDRs allowed to reach the public API endpoint."
  type        = list(string)
  default     = ["0.0.0.0/0"]
}

variable "cluster_admin_principal_arns" {
  description = "Map of label => IAM principal ARN granted AmazonEKSClusterAdminPolicy via access entries."
  type        = map(string)
}

variable "kms_key_arn" {
  description = "KMS key for Kubernetes Secrets envelope encryption and the control-plane log group."
  type        = string
}

variable "log_retention_days" {
  description = "Retention for control-plane logs."
  type        = number
  default     = 30
}

variable "node_instance_types" {
  description = "Instance types for the managed node group."
  type        = list(string)
  default     = ["t3.medium"]
}

variable "node_desired_size" {
  description = "Desired node count."
  type        = number
  default     = 2
}

variable "node_min_size" {
  description = "Minimum node count."
  type        = number
  default     = 2
}

variable "node_max_size" {
  description = "Maximum node count."
  type        = number
  default     = 3
}

variable "node_disk_size_gb" {
  description = "Root volume size for worker nodes."
  type        = number
  default     = 20
}
