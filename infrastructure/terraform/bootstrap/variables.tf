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
  default     = "technical-exercise"
}

variable "github_owner_id" {
  description = "Numeric GitHub owner ID for immutable OIDC subjects (empty = legacy name-only subject)."
  type        = string
  default     = "235037324"
}

variable "github_repo_id" {
  description = "Numeric GitHub repository ID for immutable OIDC subjects (empty = legacy name-only subject)."
  type        = string
  default     = "1475413624"
}

variable "create_github_oidc_provider" {
  description = "Set false if the account already has the token.actions.githubusercontent.com provider."
  type        = bool
  default     = true
}
