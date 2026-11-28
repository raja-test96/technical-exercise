output "bucket_name" {
  value = aws_s3_bucket.this.bucket
}

output "bucket_arn" {
  value = aws_s3_bucket.this.arn
}

output "public_list_url" {
  description = "Anonymous listing URL (works only while public_read = true)."
  value       = "https://${aws_s3_bucket.this.bucket_regional_domain_name}/?list-type=2&prefix=backups/"
}
