# Terraform State Protection, S3 Backend Evaluation & Disaster Recovery

## 1. Current Local State Hardening (Implemented & Verified)
Until a remote S3 bucket is explicitly authorized, Terraform state is stored locally in `devops-infrastructure/terraform.tfstate` with the following controls enforced:
- **Git Exclusion**: `.gitignore` blocks `*.tfstate`, `*.tfstate.*`, `*.tfvars`, `tfplan`, and `*.tfplan` (verified via `git check-ignore -v` and Trivy secret scanning).
- **Restricted NTFS Filesystem Permissions**: `scripts/backup-tfstate.ps1` strips inherited ACLs (`icacls /inheritance:r`) and restricts `terraform.tfstate`, `terraform.tfstate.backup`, and `terraform.tfvars` exclusively to the local Windows operator account.
- **DPAPI-Encrypted Off-Repo Backups**: `scripts/backup-tfstate.ps1` encrypts `terraform.tfstate` using Windows DPAPI (`DataProtectionScope::CurrentUser`) into `%LOCALAPPDATA%\devops-e2e-state-backups\` (outside Git) and removes stale binary `tfplan` files (`-CleanPlan`).

```powershell
# Harden ACLs, remove stale tfplan, and create an encrypted local backup
.\devops-infrastructure\scripts\backup-tfstate.ps1 -CleanPlan

# Restore from an encrypted backup
.\devops-infrastructure\scripts\backup-tfstate.ps1 -Restore "$env:LOCALAPPDATA\devops-e2e-state-backups\<backup-file>.dpapi"
```

---

## 2. AWS S3 Remote State Evaluation (Terraform 1.10.5 + AWS Free Plan)

| Criterion | Assessment |
|---|---|
| **Terraform Version Compatibility** | **Fully Supported**: Terraform `1.10.5` supports native S3 lockfiles (`use_lockfile = true`) in `backend "s3"`, eliminating the legacy DynamoDB lock table completely. |
| **AWS Free Plan Compatibility** | **Compatible**: Amazon S3 Standard storage and PUT/GET requests are eligible under the AWS Free Plan credit allowance. |
| **Security Controls** | SSE-S3 or SSE-KMS encryption at rest, Bucket Versioning enabled, S3 Public Access Block (`all 4 flags = true`), TLS-only bucket policy (`aws:SecureTransport = false` Deny), and least-privilege IAM prefix policy (`devops-e2e/lab/terraform.tfstate*`). |
| **Estimated Additional Credit Cost** | **< \$0.01 / month** (state file is ~25 KB; S3 Standard in `eu-north-1` is `\$0.023 / GB-month` + negligible PUT/GET requests). |
| **Current Provisioning Status** | **Not yet provisioned** (awaiting explicit user authorization; ready template provided in [`backend.tf.example`](../backend.tf.example)). |

### Enabling Remote S3 State (Once Approved)
```powershell
$BUCKET = "devops-e2e-tfstate-213005830810-eu-north-1"
aws s3api create-bucket --bucket $BUCKET --region eu-north-1 --create-bucket-configuration LocationConstraint=eu-north-1
aws s3api put-public-access-block --bucket $BUCKET --public-access-block-configuration BlockPublicAcls=true,IgnorePublicAcls=true,BlockPublicPolicy=true,RestrictPublicBuckets=true
aws s3api put-bucket-versioning --bucket $BUCKET --versioning-configuration Status=Enabled
aws s3api put-bucket-encryption --bucket $BUCKET --server-side-encryption-configuration '{"Rules":[{"ApplyServerSideEncryptionByDefault":{"SSEAlgorithm":"AES256"}}]}'
# Copy backend.tf.example -> backend.tf, update bucket name, then run:
terraform init -migrate-state
```

---

## 3. Infrastructure Recovery via `terraform import` (If State Is Lost)

If local state and backups are ever lost while AWS resources still exist in `eu-north-1` (project `213005830810`), re-import the core resources directly into a fresh state file:

```powershell
cd devops-infrastructure
terraform init

terraform import aws_vpc.main vpc-0ea7aa5d876604676
terraform import aws_subnet.public subnet-0dfcb7f1541cfac2f
terraform import aws_internet_gateway.main igw-0ed9b072d7b39a3b6
terraform import aws_route_table.public rtb-0b4ea6229c7dd0d27
terraform import aws_route_table_association.public subnet-0dfcb7f1541cfac2f/rtb-0b4ea6229c7dd0d27
terraform import aws_security_group.devops_server sg-0b99e0c91420e7075
terraform import aws_key_pair.devops devops-e2e-lab-key
terraform import aws_iam_role.ec2_role devops-e2e-lab-ec2-role
terraform import aws_iam_instance_profile.ec2_profile devops-e2e-lab-ec2-profile
terraform import aws_instance.devops_server i-0ca6e056e022ae999

# Verify drift against real AWS state (expect zero replacements)
terraform plan
```
