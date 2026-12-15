# =============================================================================
# iam.tf: a dedicated, LEAST-PRIVILEGE identity for the pipeline (question 11).
#
# Why not let Airflow use your admin profile? If the pipeline (or a library it
# uses) is ever compromised, the attacker gets what the pipeline has. With
# admin keys, that is your whole AWS account. With this user, it is one
# bucket and one SSM folder.
#
# Why an IAM user (not a role)? Airflow runs on your laptop, outside AWS, so
# it can't receive an instance role. A user with an access key is the simple
# option for local runs; on MWAA/ECS you'd switch to a role (no keys at all).
#
# The ACCESS KEY is created by hand (CLI), NOT by Terraform: an
# aws_iam_access_key resource would store the secret in the state file.
#
# Source data in the COURSE account is read with the separate cde-course
# profile. This account can't grant access to a bucket it doesn't own.
# =============================================================================

resource "aws_iam_user" "pipeline" {
  name = "${local.name_prefix}-pipeline"
  path = "/service/" # groups service identities apart from humans
}

data "aws_iam_policy_document" "pipeline" {
  # 1) Bucket-level actions apply to the BUCKET ARN (no /*).
  #    ListBucket: see which partitions/files exist (needed for incremental
  #    logic and idempotent overwrites). GetBucketLocation: SDK region lookup.
  statement {
    sid       = "ListRawBucket"
    effect    = "Allow"
    actions   = ["s3:ListBucket", "s3:GetBucketLocation"]
    resources = [aws_s3_bucket.raw.arn]
  }

  # 2) Object-level actions apply to the OBJECTS (bucket ARN + /*).
  #    Put: write Parquet. Get: read back for validation.
  #    Delete: clear a partition before rewriting it (idempotent re-runs).
  #    AbortMultipartUpload: clean up if a large upload fails halfway.
  statement {
    sid    = "ReadWriteRawObjects"
    effect = "Allow"
    actions = [
      "s3:GetObject",
      "s3:PutObject",
      "s3:DeleteObject",
      "s3:AbortMultipartUpload",
    ]
    resources = ["${aws_s3_bucket.raw.arn}/*"]
  }

  # 3) Read ONLY our own parameters (/cdebite/taiye/...), not every secret
  #    in the account. Read only: the pipeline never writes secrets.
  #    SecureStrings use the AWS-managed aws/ssm KMS key, which already
  #    lets in-account principals decrypt through SSM, so no kms statement.
  statement {
    sid    = "ReadOwnSsmParameters"
    effect = "Allow"
    actions = [
      "ssm:GetParameter",
      "ssm:GetParameters",
      "ssm:GetParametersByPath",
    ]
    resources = [
      "arn:aws:ssm:${var.aws_region}:${local.account_id}:parameter${local.ssm_prefix}/*",
    ]
  }
}

# A customer-managed policy is reusable and shows up by name in the console.
resource "aws_iam_policy" "pipeline" {
  name        = "${local.name_prefix}-pipeline-policy"
  description = "Least-privilege access for the CDEBite pipeline: raw bucket + own SSM params."
  policy      = data.aws_iam_policy_document.pipeline.json
}

resource "aws_iam_user_policy_attachment" "pipeline" {
  user       = aws_iam_user.pipeline.name
  policy_arn = aws_iam_policy.pipeline.arn
}
