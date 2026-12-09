# Bootstrap creates the bucket that infra/main stores its state in.
# It can't store its own state there (the bucket doesn't exist yet), so it uses
# local state: terraform.tfstate in this folder, gitignored.
terraform {
  required_version = "~> 1.10"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.75"
    }
  }
}
