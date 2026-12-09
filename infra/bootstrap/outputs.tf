output "state_bucket" {
  description = "Bucket name to use in infra/main's S3 backend."
  value       = aws_s3_bucket.tfstate.bucket
}
