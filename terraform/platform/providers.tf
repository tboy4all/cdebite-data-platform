# =============================================================================
# providers.tf: AWS provider for the PERSONAL (platform) account.
# =============================================================================

provider "aws" {
  region  = var.aws_region
  profile = var.aws_profile

  default_tags {
    tags = {
      Project     = var.project
      Owner       = var.owner
      Environment = var.environment
      ManagedBy   = "terraform"
      Component   = "platform"
    }
  }
}

# Account ID of the credentials in use; used to build unique names and ARNs.
data "aws_caller_identity" "current" {}

locals {
  account_id = data.aws_caller_identity.current.account_id

  # One naming pattern for everything: cdebite-taiye-<thing>-prod
  name_prefix = "${var.project}-${var.owner}"

  # SSM parameter paths are namespaced per project/owner: /cdebite/taiye/...
  # The IAM policy grants read access to THIS prefix only.
  ssm_prefix = "/${var.project}/${var.owner}"
}
