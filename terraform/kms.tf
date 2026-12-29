resource "aws_kms_key" "patient_data" {
  description             = "Acme intake: encrypts PHI in S3, DynamoDB and SQS"
  deletion_window_in_days = 7
  enable_key_rotation     = true
}

resource "aws_kms_alias" "patient_data" {
  name          = "alias/${local.name_prefix}-${local.suffix}"
  target_key_id = aws_kms_key.patient_data.key_id
}