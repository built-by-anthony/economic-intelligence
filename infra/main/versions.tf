terraform {
  required_version = "~> 1.10"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.75"
    }
  }

  # Backend blocks are read before variables exist, so these values are literals.
  # Bucket comes from `terraform output state_bucket` in infra/bootstrap.
  backend "s3" {
    bucket       = "economic-intelligence-tfstate-805595753711"
    key          = "main/terraform.tfstate"
    region       = "us-east-1"
    profile      = "economic-intelligence"
    encrypt      = true
    use_lockfile = true
  }
}
