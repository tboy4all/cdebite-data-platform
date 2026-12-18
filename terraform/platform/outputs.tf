# =============================================================================
# outputs.tf: values you (and .env) need after apply.
# =============================================================================

output "raw_bucket_name" {
  description = "Raw data lake bucket. Put this in .env as RAW_BUCKET."
  value       = aws_s3_bucket.raw.bucket
}

output "raw_bucket_arn" {
  description = "ARN of the raw bucket (the Snowflake integration role uses it in part 2)."
  value       = aws_s3_bucket.raw.arn
}

output "pipeline_user_name" {
  description = "IAM user for the pipeline. Create its access key with the CLI."
  value       = aws_iam_user.pipeline.name
}

output "ssm_parameter_names" {
  description = "SSM parameters the pipeline reads."
  value = {
    raw_bucket             = aws_ssm_parameter.raw_bucket.name
    google_service_account = aws_ssm_parameter.google_service_account.name
    # snowflake_private_key  = aws_ssm_parameter.snowflake_private_key.name
    snowflake_loader_private_key = aws_ssm_parameter.snowflake_private_key["loader"].name
    snowflake_dbt_private_key    = aws_ssm_parameter.snowflake_private_key["dbt"].name
  }
}
