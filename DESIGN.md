# Write-up (working notes)

## Design decisions
- Framework: SOC 2 (AICPA 2017 Trust Services Criteria), Security and Availability. HIPAA applies legally, but SOC 2 is what customers and partners ask for.
- Confidentiality and Privacy are out of scope. Most of their criteria are met by documents and procedures, not infrastructure settings.
- OSCAL: AICPA publishes no official catalog, so the component will cite a small self-authored catalog of the six criteria used, each mapped to NIST 800-53.
- Lambda will run in private subnets with gateway endpoints and no NAT gateway, so it can only reach S3 and DynamoDB. This limits data exfiltration.
- WAF not added. AWS WAF supports API Gateway REST APIs, not the HTTP API the starter uses. Throttling and reserved concurrency will limit flooding, but not attacks like injection.

## Starting point
- Deployed the starter unchanged and ran `make test`, which returned `received`. This confirmed the app worked before any changes.

## Customer-managed KMS key
- One key for app data, with yearly rotation on and a 7-day deletion window.
- Kept the default key policy for now, so IAM decides who in the account can use the key.
- Evidence: `aws kms get-key-rotation-status` returned `"KeyRotationEnabled": true`, with a 365-day rotation period

## GAP-01: S3 uploads encrypted with customer KMS key (CC6.1)
- Added `aws_s3_bucket_server_side_encryption_configuration` with `aws:kms`, the customer key and Bucket Keys on.
- The Lambda role had `s3:*`, but that doesn't include KMS. Added `kms:GenerateDataKey` on the key in the same change, so uploads kept working.
- Evidence: sent a test upload through the API, then ran `aws s3api head-object`:
  - `"ServerSideEncryption": "aws:kms"`
  - `"SSEKMSKeyId": "arn:aws:kms:us-east-1:<account-id>:key/<key-id>"`
  - `"BucketKeyEnabled": true`
- Limitation: default encryption only applies to new objects. Anything uploaded earlier keeps its original encryption.

## GAP-02: DynamoDB encrypted with customer KMS key (CC6.1)
- Added a `server_side_encryption` block to the intake table, using the same key as GAP-01.
- This fix is in `main.tf`, not `hardening.tf`, because DynamoDB encryption is a block on the table. S3 encryption is a separate resource.
- Evidence: `aws dynamodb describe-table --query "Table.SSEDescription"`
  - Before: `null` (AWS-owned key)
  - After: `"Status": "ENABLED"`, `"SSEType": "KMS"`, `"KMSMasterKeyArn": "arn:aws:kms:us-east-1:<account-id>:key/<key-id>"`
- Problem hit: after the change, `make test` returned `Internal Server Error`, although the table settings looked correct. DynamoDB uses the caller's permissions on a customer-managed key, and the Lambda role only had `kms:GenerateDataKey`. Adding `kms:Decrypt` fixed it, and `make test` returned `received`.
- Lesson: checking a setting isn't enough. Test the app after every change.

## GAP-04: versioning on the uploads bucket (A1.2)
- Added `aws_s3_bucket_versioning` with `status = "Enabled"`.
- Evidence: `aws s3api get-bucket-versioning` returned `"Status": "Enabled"`.
- Restore test: TODO, delete a test file, remove the delete marker and confirm the file comes back

## GAP-03: uploads bucket refuses non-TLS requests (CC6.7)
- Added an `aws_s3_bucket_policy` that denies every S3 action, to everyone, when `aws:SecureTransport` is `false`.
- Tested by running `aws s3 ls` with `--endpoint-url http://s3.us-east-1.amazonaws.com`, which forces plain HTTP.
  - Before: S3 listed the files over HTTP
  - After: TODO, add the result over HTTP and over HTTPS