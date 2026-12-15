# =============================================================================
# variables.tf — the INPUTS of this module.
# Values come from terraform.tfvars (git-ignored). Defaults are used when
# no value is given. Validation blocks fail fast on bad input.
# =============================================================================

variable "aws_region" {
  description = "AWS region for all bootstrap resources."
  type        = string
  default     = "eu-central-1"
}

variable "aws_profile" {
  description = "AWS CLI profile name from ~/.aws/credentials."
  type        = string
  default     = "default"
}

variable "project" {
  description = "Project name, used as a prefix in resource names."
  type        = string
  default     = "cdebite"
}

variable "owner" {
  description = "Your short unique handle (e.g. 'tghost'). Goes into bucket names, because the AWS account is shared with other students and S3 names are globally unique."
  type        = string

  validation {
    # S3 names allow only lowercase letters, digits and hyphens.
    condition     = can(regex("^[a-z0-9-]{3,20}$", var.owner))
    error_message = "owner must be 3-20 chars: lowercase letters, digits or hyphens."
  }
}

variable "noncurrent_version_retention_days" {
  description = "How many days to keep OLD versions of the state file before deleting them."
  type        = number
  default     = 90
}