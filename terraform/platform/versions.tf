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
    # The Snowflake provider is added in part 2.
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
