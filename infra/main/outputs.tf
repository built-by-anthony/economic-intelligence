output "raw_bucket" {
  description = "Landing bucket for raw FRED files."
  value       = aws_s3_bucket.raw.bucket
}

output "fred_param_name" {
  description = "SSM parameter holding the FRED API key; set its value with put-parameter."
  value       = aws_ssm_parameter.fred_api_key.name
}
