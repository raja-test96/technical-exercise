variable "bucket_name" {
  description = "Globally unique bucket name."
  type        = string
}

variable "public_read" {
  description = "Allow anonymous GetObject + ListBucket. true is an INTENTIONAL weakness required by the exercise."
  type        = bool
  default     = true
}

variable "retention_days" {
  description = "Days to keep backups."
  type        = number
  default     = 30
}

variable "force_destroy" {
  description = "Allow terraform destroy to delete a non-empty bucket (lab teardown)."
  type        = bool
  default     = true
}
