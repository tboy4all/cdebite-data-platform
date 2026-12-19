# =============================================================================
# Snowflake <-> S3 bridge: storage integration + IAM role + file format + stage
# Uses the cloud-specific resources from provider 2.x (the generic
# snowflake_storage_integration / snowflake_stage / snowflake_file_format are deprecated).
# =============================================================================

locals {
  # Built as a STRING (not aws_iam_role.x.arn) to break the dependency cycle:
  # the integration needs the role ARN, and the role's trust policy needs the integration.
  snowflake_s3_role_name = "${local.name_prefix}-snowflake-s3"
  snowflake_s3_role_arn  = "arn:aws:iam::${local.account_id}:role/${local.snowflake_s3_role_name}"

  # We choose the external ID ourselves (the new resource allows this).
  # Not a secret: it only has to be unique to us, so a shared Snowflake AWS user
  # can't assume our role on behalf of another Snowflake customer (confused deputy).
  snowflake_external_id = "${local.name_prefix}-${local.account_id}-snowflake"
}

# --- 1. Storage integration (Snowflake side, owned by SYSADMIN) -------------
resource "snowflake_storage_integration_aws" "s3_raw" {
  name             = "CDEBITE_S3_INT"
  enabled          = true
  storage_provider = "S3"

  storage_aws_role_arn    = local.snowflake_s3_role_arn
  storage_aws_external_id = local.snowflake_external_id

  # Allow-list: Snowflake refuses any stage on this integration that points elsewhere.
  storage_allowed_locations = ["s3://${aws_s3_bucket.raw.bucket}/"]

  comment = "Read-only access from Snowflake to the CDEBite raw bucket. Managed by Terraform."
}

# --- 2. IAM role (AWS side): who may assume it ------------------------------
resource "aws_iam_role" "snowflake_s3" {
  name        = local.snowflake_s3_role_name
  description = "Assumed by Snowflake (via CDEBITE_S3_INT) to read the raw bucket."

  # Opt-out marker for the org RCP "ManagedAccountResourceControlPolicy", which
  # denies sts:* to principals outside our organization. Snowflake's AWS user is
  # outside it, so this ONE role is exempted by tag. The trust policy
  # (Snowflake user + our external ID) still decides who can assume it.
  tags = {
    "rcp-exempt" = "snowflake"
  }

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect = "Allow"
      Action = "sts:AssumeRole"
      # Snowflake's AWS user for this integration, read from DESC INTEGRATION.
      # describe_output is a list with one object, so [0] picks that object.
      Principal = { AWS = snowflake_storage_integration_aws.s3_raw.describe_output[0].iam_user_arn }
      # ...and only when it presents OUR external ID.
      Condition = {
        StringEquals = { "sts:ExternalId" = local.snowflake_external_id }
      }
    }]
  })
}

# --- 3. What the role can do: read-only on the raw bucket -------------------
resource "aws_iam_role_policy" "snowflake_s3_read" {
  name = "read-raw-bucket"
  role = aws_iam_role.snowflake_s3.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid      = "ListRawBucket"
        Effect   = "Allow"
        Action   = ["s3:ListBucket", "s3:GetBucketLocation"]
        Resource = aws_s3_bucket.raw.arn
      },
      {
        Sid      = "ReadRawObjects"
        Effect   = "Allow"
        Action   = ["s3:GetObject", "s3:GetObjectVersion"]
        Resource = "${aws_s3_bucket.raw.arn}/*"
      }
    ]
  })
}

# --- 4. Parquet file format --------------------------------------------------
resource "snowflake_file_format_parquet" "parquet" {
  name     = "PARQUET_FORMAT"
  database = snowflake_database.cdebite.name
  schema   = snowflake_schema.this["RAW"].name

  compression = "AUTO"
  # Honour Parquet logical types: pyarrow timestamps/dates load as real
  # TIMESTAMP/DATE values instead of raw integers.
  use_logical_type = true

  comment = "Parquet files written by the ingestion layer."
}

# --- 5. External S3 stage ----------------------------------------------------
# No file_format block here: COPY INTO names the format explicitly, which is
# clearer in the loader code.
resource "snowflake_stage_external_s3" "raw_s3" {
  name                = "RAW_S3_STAGE"
  database            = snowflake_database.cdebite.name
  schema              = snowflake_schema.this["RAW"].name
  url                 = "s3://${aws_s3_bucket.raw.bucket}/"
  storage_integration = snowflake_storage_integration_aws.s3_raw.name
  comment             = "External stage on the raw bucket, used by COPY INTO."

  depends_on = [aws_iam_role_policy.snowflake_s3_read]
}

# --- 6. LOADER may USE the stage and the format (not change them) -----------
resource "snowflake_grant_privileges_to_account_role" "loader_stage" {
  provider          = snowflake.security
  account_role_name = snowflake_account_role.this["LOADER"].name
  privileges        = ["USAGE"]
  on_schema_object {
    object_type = "STAGE"
    object_name = snowflake_stage_external_s3.raw_s3.fully_qualified_name
  }
}

resource "snowflake_grant_privileges_to_account_role" "loader_file_format" {
  provider          = snowflake.security
  account_role_name = snowflake_account_role.this["LOADER"].name
  privileges        = ["USAGE"]
  on_schema_object {
    object_type = "FILE FORMAT"
    object_name = snowflake_file_format_parquet.parquet.fully_qualified_name
  }
}