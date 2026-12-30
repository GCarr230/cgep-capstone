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

# GAP-04 (A1.2): keep previous versions so uploads can be recovered
resource "aws_s3_bucket_versioning" "uploads" {
  bucket = aws_s3_bucket.uploads.id

  versioning_configuration {
    status = "Enabled"
  }
}