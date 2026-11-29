variable "project" {
  description = "Project name, used as a prefix for every resource."
  type        = string
  default     = "wiz-exercise"
}

variable "region" {
  description = "AWS region."
  type        = string
  default     = "us-east-1"
}

variable "vpc_cidr" {
  description = "VPC CIDR."
  type        = string
  default     = "10.0.0.0/16"
}

variable "public_subnet_cidrs" {
  description = "Public subnets (ALB, NAT, MongoDB VM)."
  type        = list(string)
  default     = ["10.0.0.0/24", "10.0.1.0/24"]
}

variable "private_subnet_cidrs" {
  description = "Private subnets (EKS nodes and pods)."
  type        = list(string)
  default     = ["10.0.10.0/23", "10.0.12.0/23"]
}

variable "kubernetes_version" {
  description = "EKS version (keep within standard support)."
  type        = string
  default     = "1.36"
}

variable "node_instance_types" {
  description = "EKS managed node group instance types."
  type        = list(string)
  default     = ["t3.medium"]
}

variable "node_desired_size" {
  description = "Desired EKS node count."
  type        = number
  default     = 2
}

variable "eks_public_access_cidrs" {
  description = "CIDRs allowed to reach the public EKS API endpoint (GitHub-hosted runners need it)."
  type        = list(string)
  default     = ["0.0.0.0/0"]
}

variable "cluster_admin_principal_arns" {
  description = "Extra IAM principals (label => ARN) granted cluster-admin, e.g. your own IAM user/role."
  type        = map(string)
  default     = {}
}

variable "mongodb_instance_type" {
  description = "MongoDB VM instance type."
  type        = string
  default     = "t3.small"
}

variable "mongodb_version" {
  description = "Outdated MongoDB version installed on the VM (intentional)."
  type        = string
  default     = "4.4.29"
}

variable "ssh_public_key" {
  description = "OpenSSH public key installed for the ubuntu user on the MongoDB VM."
  type        = string
}

variable "alert_email" {
  description = "Optional e-mail for security alarm notifications."
  type        = string
  default     = ""
}

variable "enable_config" {
  description = "Create AWS Config recorder + rules (disable if the account already has a recorder)."
  type        = bool
  default     = true
}

variable "manage_config_recorder" {
  description = "Create our own Config recorder (scripts/preflight.sh sets false if the account already has one)."
  type        = bool
  default     = true
}

variable "enable_guardduty" {
  description = "Create a GuardDuty detector (disable if one already exists)."
  type        = bool
  default     = true
}

variable "enable_inspector" {
  description = "Enable Amazon Inspector (EC2 + ECR)."
  type        = bool
  default     = true
}

variable "enable_securityhub" {
  description = "Enable Security Hub (disable if already enabled outside Terraform)."
  type        = bool
  default     = true
}

variable "app_domain" {
  description = "Optional application domain (Route 53 zone created by the bootstrap stack), e.g. todo.college or lab.todo.college."
  type        = string
  default     = ""
}

variable "enable_tls" {
  description = "Issue an ACM certificate for app_domain. scripts/preflight.sh sets it only when the registrar delegates the domain to Route 53."
  type        = bool
  default     = false
}
