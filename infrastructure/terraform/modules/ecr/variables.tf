variable "name" {
  description = "Repository name."
  type        = string
}

variable "kms_key_arn" {
  description = "KMS key for image encryption at rest."
  type        = string
}

variable "keep_images" {
  description = "Number of images retained by the lifecycle policy."
  type        = number
  default     = 20
}

variable "force_delete" {
  description = "Allow destroying the repository while it still holds images (lab teardown)."
  type        = bool
  default     = true
}
