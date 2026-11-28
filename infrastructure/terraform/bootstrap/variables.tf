variable "project" {
  description = "Project prefix (must match environments/dev)."
  type        = string
  default     = "wiz-exercise"
}

variable "region" {
  description = "AWS region."
  type        = string
  default     = "us-east-1"
}

variable "github_org" {
  description = "GitHub organisation/user that owns the repository."
  type        = string
  default     = "raja-test96"
}

variable "github_repo" {
  description = "GitHub repository name."
  type        = string
  default     = "wiz-technical-exercise"
}

variable "create_github_oidc_provider" {
  description = "Set false if the account already has the token.actions.githubusercontent.com provider."
  type        = bool
  default     = true
}
