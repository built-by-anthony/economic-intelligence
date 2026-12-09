# FRED API key. Terraform owns the parameter, not its value: it's created with a placeholder,
# then the real key is set by hand with `aws ssm put-parameter --overwrite`.
# ignore_changes means Terraform never compares or overwrites the value, so the real key
# never lands in state. (aws_ssm_parameter requires a value, unlike aws_secretsmanager_secret.)
resource "aws_ssm_parameter" "fred_api_key" {
  name        = "/economic-intelligence/fred-api-key"
  description = "FRED API key used by the fred_ingest Lambda."
  type        = "SecureString"
  tier        = "Standard" # free; Advanced costs $0.05/parameter/month
  value       = "set-me-by-hand"

  # key_id omitted: encrypts with the AWS-managed aws/ssm KMS key (free).

  lifecycle {
    ignore_changes = [value]
  }
}
