# Account ID makes the bucket name globally unique without hardcoding it.
data "aws_caller_identity" "current" {}

resource "aws_s3_bucket" "tfstate" {
  bucket = "economic-intelligence-tfstate-${data.aws_caller_identity.current.account_id}"

  # Losing this bucket loses track of every resource infra/main manages.
  # Terraform refuses any plan that would destroy it; remove this line first if you ever mean to.
  lifecycle {
    prevent_destroy = true
  }
}

# Every state write becomes a new object version, so a bad apply can be rolled back
# by restoring the previous terraform.tfstate version.
resource "aws_s3_bucket_versioning" "tfstate" {
  bucket = aws_s3_bucket.tfstate.id

  versioning_configuration {
    status = "Enabled"
  }
}

# SSE-S3 (AES256). New buckets get this by default, but declaring it means drift shows up in plan.
resource "aws_s3_bucket_server_side_encryption_configuration" "tfstate" {
  bucket = aws_s3_bucket.tfstate.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

resource "aws_s3_bucket_public_access_block" "tfstate" {
  bucket = aws_s3_bucket.tfstate.id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

# ACLs disabled: the bucket owner owns every object, and access is controlled by IAM only.
resource "aws_s3_bucket_ownership_controls" "tfstate" {
  bucket = aws_s3_bucket.tfstate.id

  rule {
    object_ownership = "BucketOwnerEnforced"
  }
}
