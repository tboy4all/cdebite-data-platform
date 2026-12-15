# =============================================================================
# variables.tf: inputs for the platform. Values go in terraform.tfvars.
# =============================================================================

variable "aws_region" {
  description = "Region for platform resources (the Free plan only allows eu-north-1)."
  type        = string
  default     = "eu-north-1"
}

variable "aws_profile" {
  description = "AWS CLI profile of your PERSONAL account (admin, used only by Terraform)."
  type        = string
  default     = "cdebite"
}

variable "project" {
  description = "Project name prefix."
  type        = string
  default     = "cdebite"
}

variable "owner" {
  description = "Your short handle, same as in bootstrap (e.g. 'taiye')."
  type        = string

  validation {
    condition     = can(regex("^[a-z0-9-]{3,20}$", var.owner))
    error_message = "owner must be 3-20 chars: lowercase letters, digits or hyphens."
  }
}

variable "environment" {
  description = "Environment name, used in resource names so the code is ready for more environments later."
  type        = string
  default     = "prod"
}

variable "raw_noncurrent_version_days" {
  description = "Days to keep OLD versions of raw objects (overwritten by idempotent re-runs) before deletion."
  type        = number
  default     = 30
}
