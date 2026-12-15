# =============================================================================
# providers.tf — HOW Terraform talks to AWS.
# Credentials are NOT written here. Terraform reads them from your AWS CLI
# profile (~/.aws/credentials), which never goes into Git.
# =============================================================================

provider "aws" {
  region  = var.aws_region  # Frankfurt (eu-central-1), same as the source data
  profile = var.aws_profile # which ~/.aws profile to use

  # default_tags are stamped onto EVERY resource this provider creates.
  # In a shared AWS account this is how you (and the lead) can see
  # who owns what, and what is safe to delete after the project.
  default_tags {
    tags = {
      Project   = var.project
      Owner     = var.owner
      ManagedBy = "terraform"
      Component = "bootstrap"
    }
  }
}