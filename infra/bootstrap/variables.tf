variable "region" {
  description = "AWS region for the state bucket."
  type        = string
  default     = "us-east-1"
}

variable "aws_profile" {
  description = "AWS CLI profile to run as (created with aws login)."
  type        = string
  default     = "economic-intelligence"
}
