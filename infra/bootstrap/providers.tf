provider "aws" {
  region  = var.region
  profile = var.aws_profile

  default_tags {
    tags = {
      project    = "economic-intelligence"
      managed_by = "terraform"
    }
  }
}
