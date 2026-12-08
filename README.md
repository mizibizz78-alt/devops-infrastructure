# `devops-infrastructure` – AWS Infrastructure as Code (Terraform)

Provisions a reproducible, least-privilege AWS environment for the end-to-end DevOps & GitOps platform using Terraform.

## Provisioned Resources
- **Networking (`network.tf`)**: Dedicated VPC (`10.20.0.0/16`), Public Subnet (`10.20.1.0/24`), Internet Gateway, Public Route Table & Association.
- **Security (`security.tf`)**:
  - AWS Security Group locking all inbound traffic strictly to `var.allowed_cidr` (`<YOUR_PUBLIC_IP>/32`; `0.0.0.0/0` is rejected by Terraform validation).
  - SSH Key Pair registered from a locally generated public key (private key never committed).
  - Least-privilege IAM Role & Instance Profile (`AmazonSSMManagedInstanceCore` + read-only `ec2:DescribeTags`).
- **Compute (`compute.tf`)**:
  - Canonical **Ubuntu 24.04 LTS** EC2 instance (configurable, default `t3.large`).
  - **40 GB encrypted `gp3`** EBS root volume.
  - **IMDSv2 enforced** (`http_tokens = "required"`, `http_put_response_hop_limit = 1`).
  - Automated idempotent server bootstrap via `scripts/bootstrap.sh` with **zero credentials in User Data**.

## Prerequisites
1. Terraform `>= 1.9.0, < 2.0.0`
2. AWS CLI configured with local or temporary credentials (`aws configure` or `aws sso login` / `AWS_PROFILE`)
3. Local SSH key pair:
   ```powershell
   ssh-keygen -t ed25519 -f "$env:USERPROFILE\.ssh\devops-e2e" -C "devops-e2e"
   ```

## Usage

```powershell
# 1. Copy example variables and set your public IP/32
Copy-Item terraform.tfvars.example terraform.tfvars
# Find your IP:
(Invoke-RestMethod https://checkip.amazonaws.com).Trim() + "/32"

# 2. Format, initialize, validate, and plan
terraform fmt -check -recursive
terraform init
terraform validate
terraform plan -out=tfplan

# 3. Review plan & cost estimate, then apply ONLY after explicit approval
terraform apply tfplan
```

## Estimated Monthly Cost (`eu-north-1` On-Demand)
| Resource | Spec | Est. Hourly | Est. Monthly (730h) | Est. Lab (4h/day, 20d) |
|---|---|---:|---:|---:|
| EC2 `t3.large` | 2 vCPU, 8 GiB RAM | ~\$0.0912 | ~\$66.58 | ~\$7.30 |
| EBS `gp3` | 40 GB encrypted | ~\$0.0048 | ~\$3.52 | ~\$3.52 |
| Public IPv4 | 1 attached address | \$0.0050 | ~\$3.65 | ~\$0.40 |
| VPC / IGW / SG / IAM | Standard AWS | \$0.00 | \$0.00 | \$0.00 |
| **Total** | | **~\$0.101/hr** | **~\$73.75/mo** | **~\$11.22/mo** |

> **Tip**: Stop the EC2 instance when not actively working, or run `terraform destroy` once finished to avoid ongoing charges.

## Security Notes
- Never commit `terraform.tfvars`, `*.tfstate`, or SSH private keys (all blocked in `.gitignore`).
- Prefer accessing Jenkins, Argo CD, and Grafana over the SSH tunnel printed in `terraform output ssh_tunnel_command`.
- For team deployments, enable the commented S3 remote backend in `versions.tf`.
