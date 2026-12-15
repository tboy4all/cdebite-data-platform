# =============================================================================
# main.tf — the S3 bucket that stores Terraform state for the whole project.
#
# Why state matters: terraform.tfstate is Terraform's memory of what it has
# created. Lose it and Terraform "forgets" your infrastructure. Leak it and
# you may leak secrets (state stores values in plain text). So this bucket is
# versioned, encrypted, private, TLS-only and protected from deletion.
#
# Since AWS provider v4, each bucket setting is its OWN resource (versioning,
# encryption, ...) instead of nested blocks inside aws_s3_bucket.
# =============================================================================

# Reads the AWS account ID of the credentials in use. A "data" source READS
# existing information and creates nothing.
data "aws_caller_identity" "current" {}

locals {
  # Example: cdebite-tghost-tfstate-123456789012
  # owner      -> unique between students sharing the account
  # account id -> unique across all of AWS (bucket names are global)
  state_bucket_name = "${var.project}-${var.owner}-tfstate-${data.aws_caller_identity.current.account_id}"
}

# -----------------------------------------------------------------------------
# 1. The bucket itself
# -----------------------------------------------------------------------------
resource "aws_s3_bucket" "tf_state" {
  bucket = local.state_bucket_name

  # Safety net: `terraform destroy` will REFUSE to delete this bucket.
  # (At the very end of the project, remove this line to tear everything down.)
  lifecycle {
    prevent_destroy = true
  }
}

# -----------------------------------------------------------------------------
# 2. Versioning: every state write keeps the previous version.
#    If a bad apply or a crash corrupts the state, you restore the old version.
# -----------------------------------------------------------------------------
resource "aws_s3_bucket_versioning" "tf_state" {
  bucket = aws_s3_bucket.tf_state.id

  versioning_configuration {
    status = "Enabled"
  }
}

# -----------------------------------------------------------------------------
# 3. Encryption at rest: every object is encrypted with S3-managed keys
#    (AES-256 / SSE-S3). Free, and enough for this project. (SSE-KMS gives
#    key-level audit logs but costs money and adds IAM complexity.)
# -----------------------------------------------------------------------------
resource "aws_s3_bucket_server_side_encryption_configuration" "tf_state" {
  bucket = aws_s3_bucket.tf_state.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

# -----------------------------------------------------------------------------
# 4. Block ALL public access, even if someone later adds a public
#    ACL or policy by mistake. Four switches, all on.
# -----------------------------------------------------------------------------
resource "aws_s3_bucket_public_access_block" "tf_state" {
  bucket = aws_s3_bucket.tf_state.id

  block_public_acls       = true # reject requests that add public ACLs
  ignore_public_acls      = true # ignore any public ACLs that already exist
  block_public_policy     = true # reject bucket policies that grant public access
  restrict_public_buckets = true # only AWS principals in this account may access it
}

# -----------------------------------------------------------------------------
# 5. Disable ACLs completely. Access is controlled ONLY by IAM and bucket
#    policies (one place to look). AWS recommends this for new buckets.
# -----------------------------------------------------------------------------
resource "aws_s3_bucket_ownership_controls" "tf_state" {
  bucket = aws_s3_bucket.tf_state.id

  rule {
    object_ownership = "BucketOwnerEnforced"
  }
}

# -----------------------------------------------------------------------------
# 6. Bucket policy: deny any request NOT made over HTTPS.
#    The state is encrypted at rest (3); this protects it in transit.
#    aws_iam_policy_document builds the policy JSON for us, with syntax checks.
# -----------------------------------------------------------------------------
data "aws_iam_policy_document" "tf_state_tls_only" {
  statement {
    sid     = "DenyInsecureTransport"
    effect  = "Deny"
    actions = ["s3:*"]

    principals {
      type        = "*"
      identifiers = ["*"]
    }

    resources = [
      aws_s3_bucket.tf_state.arn,        # the bucket (ListBucket etc.)
      "${aws_s3_bucket.tf_state.arn}/*", # every object inside it
    ]

    condition {
      test     = "Bool"
      variable = "aws:SecureTransport"
      values   = ["false"]
    }
  }
}

resource "aws_s3_bucket_policy" "tf_state" {
  bucket = aws_s3_bucket.tf_state.id
  policy = data.aws_iam_policy_document.tf_state_tls_only.json

  # Apply the public-access block first; otherwise AWS can briefly reject
  # the policy while both are being set at the same time.
  depends_on = [aws_s3_bucket_public_access_block.tf_state]
}

# -----------------------------------------------------------------------------
# 7. Lifecycle: versioning keeps every old copy forever, which slowly adds
#    cost. Delete NON-current (old) versions after N days. The current state
#    is never touched.
# -----------------------------------------------------------------------------
resource "aws_s3_bucket_lifecycle_configuration" "tf_state" {
  bucket = aws_s3_bucket.tf_state.id

  rule {
    id     = "expire-old-state-versions"
    status = "Enabled"

    filter {} # empty filter = apply to every object in the bucket

    noncurrent_version_expiration {
      noncurrent_days = var.noncurrent_version_retention_days
    }

    abort_incomplete_multipart_upload {
      days_after_initiation = 7 # clean up failed partial uploads
    }
  }

  # Lifecycle rules on versioned objects need versioning switched on first.
  depends_on = [aws_s3_bucket_versioning.tf_state]
}