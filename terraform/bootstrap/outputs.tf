# =============================================================================
# outputs.tf — values printed after apply (and readable with `terraform output`).
# Other configs and humans use them. Here you need the bucket name for the
# backend blocks in bootstrap (step 2) and in terraform/platform.
# =============================================================================

output "state_bucket_name" {
  description = "Name of the Terraform state bucket. Paste it into backend blocks."
  value       = aws_s3_bucket.tf_state.bucket
}

output "state_bucket_arn" {
  description = "ARN of the state bucket (used later in IAM policies)."
  value       = aws_s3_bucket.tf_state.arn
}

output "aws_account_id" {
  description = "AWS account the bucket was created in. Check it is the one you expect."
  value       = data.aws_caller_identity.current.account_id
}

output "backend_snippet_for_platform" {
  description = "Ready-to-paste backend block for terraform/platform/versions.tf."
  value       = <<-EOT
    backend "s3" {
      bucket       = "${aws_s3_bucket.tf_state.bucket}"
      key          = "platform/terraform.tfstate"
      region       = "${var.aws_region}"
      encrypt      = true
      use_lockfile = true
    }
  EOT
}