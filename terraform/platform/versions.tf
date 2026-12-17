# =============================================================================
# versions.tf: Terraform/provider versions + WHERE this folder's state lives.
# The state bucket already exists (created by terraform/bootstrap), so the
# backend is active from the very first `terraform init`. No migration needed.
# =============================================================================

terraform {
  required_version = ">= 1.11.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
    
    # Official Snowflake provider (moved from Snowflake-Labs to snowflakedb in v1+).
    # "~> 2.0" = any 2.x, never 3.0. The exact version gets pinned in .terraform.lock.hcl.
    snowflake = {
      source  = "snowflakedb/snowflake"
      version = "~> 2.0"
    }
  }

  backend "s3" {
    bucket       = "cdebite-taiye-tfstate-141226339199" # from bootstrap output
    key          = "platform/terraform.tfstate"         # different key = separate state from bootstrap
    region       = "eu-north-1"
    encrypt      = true
    use_lockfile = true
    profile      = "cdebite"
  }
}
