# =============================================================================
# variables.tf — the INPUTS of this module.
# Values come from terraform.tfvars (git-ignored). Defaults are used when
# no value is given. Validation blocks fail fast on bad input.
# =============================================================================

variable "aws_region" {
  # eu-north-1 (Stockholm): the AWS Free plan only allows resource creation in
  # the account's home region (verified: eu-central-1 and us-east-1 are denied
  # by an SCP). Still an EU region, so customer data stays in the EU (GDPR).
  description = "AWS region for all platform resources."
  type        = string
  default     = "eu-north-1"
}

variable "aws_profile" {
  description = "AWS CLI profile for YOUR PERSONAL account (where all project infrastructure lives)."
  type        = string
  default     = "cdebite"
}

variable "project" {
  description = "Project name, used as a prefix in resource names."
  type        = string
  default     = "cdebite"
}

variable "owner" {
  description = "Your short unique handle (e.g. 'taiye'). Goes into resource names and the Owner tag. S3 bucket names are unique across ALL AWS accounts worldwide."
  type        = string

  validation {
    # S3 names allow only lowercase letters, digits and hyphens.
    condition     = can(regex("^[a-z0-9-]{3,20}$", var.owner))
    error_message = "owner must be 3-20 chars: lowercase letters, digits or hyphens."
  }
}

variable "budget_alert_email" {
  description = "Email address that receives AWS budget alerts."
  type        = string

  validation {
    condition     = can(regex("^[^@\\s]+@[^@\\s]+\\.[^@\\s]+$", var.budget_alert_email))
    error_message = "budget_alert_email must be a valid email address."
  }
}

variable "monthly_budget_usd" {
  description = "Monthly cost limit in USD for budget alerts (a string, as the AWS API expects)."
  type        = string
  default     = "10"
}

variable "noncurrent_version_retention_days" {
  description = "How many days to keep OLD versions of the state file before deleting them."
  type        = number
  default     = 90
}