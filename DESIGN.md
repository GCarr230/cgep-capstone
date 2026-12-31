# Design

## Framework

We will use SOC 2 (AICPA 2017 Trust Services Criteria), covering the Security and Availability categories. Acme handles PHI, so HIPAA applies legally, but SOC 2 is the attestation customers and partners ask for, and its criteria cover the safeguards this workload needs.

Scope: Security and Availability, because the eight gaps map to these. A production SOC 2 for a telehealth service would likely add Confidentiality and Privacy. Most of their criteria are met by documents and procedures (privacy notices, consent, retention schedules) rather than infrastructure settings, so they are out of scope here.

SOC 2 criteria are outcomes, not prescriptive controls. The fixes below are Acme's controls, each mapped to the criterion it meets.

### Criteria used

| Criterion | Meaning | Gaps |
|---|---|---|
| CC6.1 | Logical access security over information assets | GAP-01, GAP-02 |
| CC6.3 | Access by role, with least privilege | GAP-07 |
| CC6.6 | Protection against threats from outside the system boundary | GAP-05 |
| CC6.7 | Restrict and protect data in transmission | GAP-03 |
| CC7.2 | Monitor system components for anomalies | GAP-06, GAP-08 |
| A1.2 | Backup and recovery | GAP-04 |

OSCAL: AICPA publishes no official OSCAL catalog for SOC 2, and no well-maintained community one was found. The component definition cites a small self-authored catalog (`oscal/catalogs/soc2-tsc-subset.json`) holding only the six criteria used here, with short titles and a mapping from each to NIST 800-53. This keeps SOC 2 control IDs consistent across the policies, the design and the OSCAL, while keeping NIST traceability. It is not an official AICPA artefact.

## Control mapping

All eight gaps are fixed in Terraform, except WAF in GAP-08. Five of them (GAP-01, 02, 03, 04 and 07) also have a policy that stops the gap being reintroduced.

### GAP-01: S3 not using customer KMS key (CC6.1)
- Terraform fix: Yes. Create a customer-managed KMS key with rotation on (`kms.tf`). Add an `aws_s3_bucket_server_side_encryption_configuration` to every bucket (uploads, evidence vault, CloudTrail logs) with `sse_algorithm = "aws:kms"`, `kms_master_key_id` set to the key's ARN, and `bucket_key_enabled = true`. The key policy allows CloudTrail to use the key for the log bucket.
- Policy: Yes. Deny any S3 bucket in the plan that has no encryption configuration, or whose configuration uses `AES256`, or uses `aws:kms` without a key ID (which falls back to the AWS-managed `aws/s3` key). Treat the key ID as valid if it is unknown at plan time, because the key is created in the same apply.
- Why: SSE-S3 uses keys AWS controls, so we can't restrict, audit or revoke access to them. With a customer-managed key, the key policy and IAM decide who can decrypt PHI, CloudTrail logs use of the key, rotation is enforced in code, and disabling the key makes the data unreadable. Without a policy, anyone could add a new bucket or change this one back to AES256 and nothing would stop it.

### GAP-02: DynamoDB not using customer KMS key (CC6.1)
- Terraform fix: Yes. Add a `server_side_encryption` block to the intake table with `enabled = true` and `kms_key_arn` set to the customer-managed KMS key's ARN (the same key as GAP-01).
- Policy: Yes. Deny any DynamoDB table in the plan with no `server_side_encryption` block, with `enabled = false`, or with `enabled = true` but no `kms_key_arn` (which falls back to the AWS-managed `aws/dynamodb` key). Treat the key ARN as valid if it is unknown at plan time, because the key is created in the same apply.
- Why: By default DynamoDB encrypts with an AWS-owned key, which isn't even visible in our account, so we can't restrict, audit or revoke access to the PHI it protects. With a customer-managed key, the key policy and IAM decide who can decrypt, CloudTrail logs use of the key, rotation is enforced in code, and disabling the key makes the table unreadable. Without a policy, a new table could be added with the default and nothing would stop it.

### GAP-03: S3 doesn't deny non-TLS requests (CC6.7)
- Terraform fix: Yes. Add an `aws_s3_bucket_policy` to every bucket (uploads, evidence vault, CloudTrail logs) with a Deny statement: `Principal: "*"`, `Action: "s3:*"`, on both the bucket ARN and `bucket/*`, when `aws:SecureTransport` is `false`.
- Policy: Yes. Deny any S3 bucket in the plan that has no bucket policy, or whose policy document has no Deny statement on `aws:SecureTransport = false`. The check treats `s3:*` as acceptable here because it is in a Deny statement, not an Allow.
- Why: S3 accepts plain HTTP as well as HTTPS, so PHI in an upload could travel unencrypted if any client used HTTP. An explicit Deny on non-TLS requests forces encryption in transit for everyone, and in IAM an explicit Deny can't be overridden by any Allow. Without a policy, a new bucket could be added without it and nothing would stop it.

### GAP-04: S3 has no versioning (A1.2)
- Terraform fix: Yes. Add `aws_s3_bucket_versioning` with `status = "Enabled"` to every bucket (uploads, evidence vault, CloudTrail logs). The evidence vault requires it for Object Lock.
- Policy: Yes. Deny any S3 bucket in the plan without a matching `aws_s3_bucket_versioning` resource whose status is `Enabled`.
- Why: Without versioning, an overwrite or delete of a patient upload is permanent. Versioning keeps previous versions so data can be recovered after accidental or malicious changes, which supports availability and recovery.

### GAP-05: Lambda not in the VPC (CC6.6)
- Terraform fix: Yes. Add a `vpc_config` block to the Lambda, using both private subnets (one per AZ) and a dedicated security group. Add gateway endpoints for S3 and DynamoDB to the private route table. No NAT gateway.
- Policy: No. Fixed in Terraform only. The five policies cover the gaps that most directly protect patient data (GAP-01, 02, 03, 04 and 07). A later change could undo this fix without failing the pipeline, which we accept for this capstone.
- Why: Configure the Lambda to use the VPC, so it uses the private subnets and its own security group for network connectivity. Lambda creates an ENI in each private subnet, and the function's traffic goes in and out through these, as opposed to the Lambda-managed network, which we can't control or restrict. With no route to the internet and only S3 and DynamoDB endpoints, the function can reach its own storage and nothing else. This limits data exfiltration if the function was ever compromised.

### GAP-06: No reserved concurrency, DLQ or X-Ray (CC7.2)
- Terraform fix: Yes. Set `reserved_concurrent_executions = 10`, add an SQS dead-letter queue encrypted with the customer KMS key, and enable X-Ray Active tracing. Grant the role `sqs:SendMessage` on the DLQ and X-Ray write access.
- Policy: No. Fixed in Terraform only. The five policies cover the gaps that most directly protect patient data (GAP-01, 02, 03, 04 and 07). A later change could undo this fix without failing the pipeline, which we accept for this capstone.
- Why: Reserved concurrency limits how many copies run at once, protecting DynamoDB and capping cost if the open API is flooded. X-Ray tracing lets us investigate failures and latency across services. The DLQ only catches asynchronous invocations; API Gateway invokes synchronously, so sync failures are visible in API Gateway access logs and Lambda error metrics instead. The DLQ is in place for future async triggers and will be tested with a forced async failure.

### GAP-07: Lambda role has s3:* and dynamodb:* (CC6.3)
- Terraform fix: Yes. Replace the inline policy with least privilege:
  - `dynamodb:PutItem` on the intake table ARN only
  - `s3:PutObject` on `<bucket ARN>/uploads/*` only
  - `kms:GenerateDataKey` and `kms:Decrypt` on the customer KMS key only. S3 uploads need the first and DynamoDB writes need the second, confirmed by testing. The encrypted DLQ (GAP-06) is expected to need both
  - `sqs:SendMessage` on the DLQ ARN, and X-Ray write access (GAP-06)
  - Attach `AWSLambdaVPCAccessExecutionRole` (for GAP-05 ENIs) in place of `AWSLambdaBasicExecutionRole`, as it includes the logging permissions
- Policy: Yes. Deny any inline IAM role policy in the plan with an Allow statement where an `Action` is `*` or ends in `:*`.
- Why: The handler only writes one item to DynamoDB and uploads one object to S3. Granting `s3:*` and `dynamodb:*` lets a compromised function read, delete or change any data in the table and bucket, and even change the bucket's policy or encryption. Least privilege limits the damage to adding new records.

### GAP-08: API Gateway has no logging, throttling or WAF (CC7.2)
- Terraform fix: Partly.
  - Access logging: Yes. Add `access_log_settings` to the `$default` stage, sending to a CloudWatch log group with set retention. Log request ID, source IP, route, status and latency, not the body, so no PHI is logged.
  - Throttling: Yes. Set a rate and burst limit in `default_route_settings`.
  - WAF: No. AWS WAF supports API Gateway REST APIs but not HTTP APIs, which the starter uses. Throttling and reserved concurrency (GAP-06) limit flooding, but not attacks like injection. Adding WAF would need a REST API or CloudFront.
- Policy: No. Fixed in Terraform only. The five policies cover the gaps that most directly protect patient data (GAP-01, 02, 03, 04 and 07). A later change could undo this fix without failing the pipeline, which we accept for this capstone.
- Why: Without access logs there is no record of who called the API, so incidents can't be investigated. Without throttling, anyone can flood the open API, driving up cost and load on Lambda and DynamoDB.

## Known gaps not addressed
- The `POST /intake` route has no authentication (`authorization_type = NONE`), so anyone can submit data. Out of scope for this capstone; a production fix would add a JWT or IAM authoriser.
- No WAF (see GAP-08).