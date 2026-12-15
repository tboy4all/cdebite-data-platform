# =============================================================================
# s3.tf: the RAW layer of the data lake.
# Every source lands here unchanged, as Parquet with load metadata:
#   s3://<raw-bucket>/<source>/<entity>/load_date=YYYY-MM-DD/<file>.parquet
#
# Same hardening as the state bucket (we chose NOT to build a module for only
# two buckets). The one difference: no prevent_destroy, because raw data can be
# re-extracted from the sources, and we want an easy teardown at the end.
# =============================================================================

resource "aws_s3_bucket" "raw" {
  # e.g. cdebite-taiye-raw-prod-141226339199 (account id = globally unique)
  bucket = "${local.name_prefix}-raw-${var.environment}-${local.account_id}"
}

# Versioning: an idempotent re-run OVERWRITES a partition. Versioning keeps the
# previous file for N days, so a buggy run can be undone.
resource "aws_s3_bucket_versioning" "raw" {
  bucket = aws_s3_bucket.raw.id
  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "raw" {
  bucket = aws_s3_bucket.raw.id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

# Customer data (emails, phones, GPS) must never be public.
resource "aws_s3_bucket_public_access_block" "raw" {
  bucket                  = aws_s3_bucket.raw.id
  block_public_acls       = true
  ignore_public_acls      = true
  block_public_policy     = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_ownership_controls" "raw" {
  bucket = aws_s3_bucket.raw.id
  rule {
    object_ownership = "BucketOwnerEnforced"
  }
}

data "aws_iam_policy_document" "raw_tls_only" {
  statement {
    sid       = "DenyInsecureTransport"
    effect    = "Deny"
    actions   = ["s3:*"]
    resources = [aws_s3_bucket.raw.arn, "${aws_s3_bucket.raw.arn}/*"]

    principals {
      type        = "*"
      identifiers = ["*"]
    }

    condition {
      test     = "Bool"
      variable = "aws:SecureTransport"
      values   = ["false"]
    }
  }
}

resource "aws_s3_bucket_policy" "raw" {
  bucket     = aws_s3_bucket.raw.id
  policy     = data.aws_iam_policy_document.raw_tls_only.json
  depends_on = [aws_s3_bucket_public_access_block.raw]
}

resource "aws_s3_bucket_lifecycle_configuration" "raw" {
  bucket = aws_s3_bucket.raw.id

  rule {
    id     = "expire-overwritten-versions"
    status = "Enabled"
    filter {}

    noncurrent_version_expiration {
      noncurrent_days = var.raw_noncurrent_version_days
    }

    abort_incomplete_multipart_upload {
      days_after_initiation = 7
    }
  }

  depends_on = [aws_s3_bucket_versioning.raw]
}
