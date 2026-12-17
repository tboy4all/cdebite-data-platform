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

# Default Snowflake provider: SYSADMIN.
# SYSADMIN owns "things that hold data": warehouses, databases, schemas, stages,
# and (because we granted CREATE INTEGRATION) the storage integration.
provider "snowflake" {
  organization_name = var.snowflake_organization_name
  account_name      = var.snowflake_account_name
  user              = var.snowflake_user
  role              = "SYSADMIN"

  # Key-pair auth: TF signs a JWT with the private key and Snowflake checks it
  # against the RSA_PUBLIC_KEY stored on TERRAFORM_SVC. No password anywhere.
  authenticator = "SNOWFLAKE_JWT"
  # pathexpand() turns "~" into your home dir; file() reads the key at plan time.
  private_key = file(pathexpand(var.snowflake_private_key_path))

  # In provider v2 some resources are still "preview" and must be opted into.
  # These are the three we'll use for S3 -> Snowflake loading.
  preview_features_enabled = [
    "snowflake_storage_integration_resource",
    "snowflake_stage_resource",
    "snowflake_file_format_resource",
  ]
}

# Second copy of the provider with a different role: SECURITYADMIN.
# SECURITYADMIN manages "who": users, roles, and grants. Resources opt in with
#   provider = snowflake.security
provider "snowflake" {
  alias = "security"

  organization_name = var.snowflake_organization_name
  account_name      = var.snowflake_account_name
  user              = var.snowflake_user
  role              = "SECURITYADMIN"
  authenticator     = "SNOWFLAKE_JWT"
  private_key       = file(pathexpand(var.snowflake_private_key_path))
}
