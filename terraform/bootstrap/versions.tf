# =============================================================================
# versions.tf — WHICH Terraform and WHICH provider versions this code needs.
# Pinning versions = reproducibility: the code behaves the same on your laptop,
# your teammate's laptop and in CI, today and in six months.
# =============================================================================

terraform {
  # use_lockfile (native S3 state locking) is GA from Terraform 1.11.
  required_version = ">= 1.11.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0" # "~>" = any 6.x, never 7.0 (major versions can break code)
    }
  }

  # ---------------------------------------------------------------------------
  # STEP 2 ONLY — leave this commented for the first `terraform apply`.
  #
  # Chicken-and-egg: this backend points at the bucket THIS code creates.
  # It can't exist before the first apply, so:
  #   1) apply with LOCAL state (block commented)  -> bucket is created
  #   2) uncomment, paste the bucket name from `terraform output`,
  #      run `terraform init -migrate-state`        -> state moves into S3
  #
  # Backend blocks cannot use variables — values must be literal strings.
  # ---------------------------------------------------------------------------
  # backend "s3" {
  #   bucket       = "PASTE_state_bucket_name_OUTPUT_HERE"
  #   key          = "bootstrap/terraform.tfstate"  # path of the state file inside the bucket
  #   region       = "eu-central-1"
  #   encrypt      = true                           # encrypt the state object at rest
  #   use_lockfile = true                           # S3-native lock: stops two applies at once
  #   # profile    = "cdebite"                      # uncomment if you use a named AWS CLI profile
  # }
}