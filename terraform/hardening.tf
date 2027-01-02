# Gap fixes that are separate resources. Fixes that change a starter resource are in main.tf.

# GAP-01 (CC6.1): encrypt uploads with the customer-managed key
resource "aws_s3_bucket_server_side_encryption_configuration" "uploads" {
  bucket = aws_s3_bucket.uploads.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm     = "aws:kms"
      kms_master_key_id = aws_kms_key.patient_data.arn
    }
    bucket_key_enabled = true
  }
}

# GAP-03 (CC6.7): refuse any request that doesn't use TLS
resource "aws_s3_bucket_policy" "uploads" {
  bucket = aws_s3_bucket.uploads.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid       = "DenyInsecureTransport"
      Effect    = "Deny"
      Principal = "*"
      Action    = "s3:*"
      Resource = [
        aws_s3_bucket.uploads.arn,
        "${aws_s3_bucket.uploads.arn}/*",
      ]
      Condition = {
        Bool = { "aws:SecureTransport" = "false" }
      }
    }]
  })
}

# GAP-04 (A1.2): keep previous versions so uploads can be recovered
resource "aws_s3_bucket_versioning" "uploads" {
  bucket = aws_s3_bucket.uploads.id

  versioning_configuration {
    status = "Enabled"
  }
}

# GAP-06 (CC7.2): keeps failed background events. Encrypted, as they can contain patient data.
resource "aws_sqs_queue" "lambda_dlq" {
  name                      = "${local.name_prefix}-dlq-${local.suffix}"
  kms_master_key_id         = aws_kms_key.patient_data.arn
  message_retention_seconds = 1209600
}

# GAP-08 (CC7.2): where API access logs are stored
resource "aws_cloudwatch_log_group" "api" {
  name              = "/aws/apigateway/${local.name_prefix}-${local.suffix}"
  retention_in_days = 90
}

