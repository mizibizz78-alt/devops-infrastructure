# AWS Free Account Plan Compatibility Analysis

> **Summary**: The existing `devops-infrastructure/` Terraform codebase is **preserved unchanged** and **fully compatible** with the AWS Free Account Plan (introduced July 15, 2025) by overriding **one variable** (`instance_type = "m7i-flex.large"`) in `terraform.tfvars`—without upgrading to a Paid Plan or incurring out-of-pocket charges.

---

## 1. AWS Free Account Plan (Post–July 2025 Model)

For new AWS accounts created on or after July 15, 2025:
- **Credits**: **\$100** immediate sign-up credit + up to **\$100** bonus credits earned from 5 onboarding activities (\$20 each, including launching/terminating an EC2 instance) = **up to \$200 total**.
- **Duration**: Up to **6 months** or until credits are exhausted (whichever comes first).
- **Hard Spend Cap**: While on the Free Plan, AWS **prevents out-of-pocket charges** unless you explicitly upgrade to a Paid Plan.

---

## 2. Resource-by-Resource Compatibility Matrix

| Terraform Resource (`devops-infrastructure/`) | Default Setting | AWS Free Plan Compatible? | Notes / Required Override |
|---|---|---|---|
| `aws_vpc`, `aws_subnet`, `aws_internet_gateway`, `aws_route_table` | Dedicated VPC + Public Subnet | **Yes (\$0.00)** | No hourly charge |
| `aws_security_group`, `aws_key_pair`, `aws_iam_role`, `aws_iam_instance_profile` | Least-privilege SG (`/32`), IAM | **Yes (\$0.00)** | No hourly charge |
| `aws_instance.devops_server` | `t3.large` (2 vCPU, 8 GiB) | **No (`t3.large` restricted)** -> **Yes with `m7i-flex.large`** | `t3.large` is NOT Free-Plan eligible; **`m7i-flex.large`** (2 vCPU, 8 GiB, x86_64) **IS Free-Plan eligible** and runs the full stack identically |
| `root_block_device` (`gp3`) | `40 GB` encrypted `gp3` | **Yes (deducted from credits)** | ~\$3.52/mo (30 GB free under legacy 12-mo tier; on Free Plan, deducted from \$100–\$200 credit balance) |
| Public IPv4 Address | 1 attached Public IPv4 | **Yes (deducted from credits)** | \$0.005/hr (~\$3.65/mo 24/7, ~\$0.40/mo at 4h/day lab usage) |

---

## 3. Credit Burn-Rate Comparison (`eu-north-1` Estimates)

| Configuration | Specs | Est. Hourly | Lab Usage (4h/day, 20d = 80h/mo) | 24/7 Monthly (730h) | Months on \$100 Credit (Lab Usage) |
|---|---|---:|---:|---:|---:|
| **`m7i-flex.large`** *(Recommended Free Plan)* | 2 vCPU, 8 GiB RAM + 40 GB `gp3` + Public IPv4 | ~\$0.112/hr | **~\$12.50/mo** | ~\$81.75/mo | **~6 months** (full Free Plan window!) |
| `t3.small` *(Minimal CI-only, no Monitoring)* | 2 vCPU, 2 GiB RAM + 40 GB `gp3` + Public IPv4 | ~\$0.028/hr | ~\$5.76/mo | ~\$20.44/mo | ~6 months (too tight for Jenkins + k3s + Prometheus) |
| `t3.large` *(Paid Plan default)* | 2 vCPU, 8 GiB RAM + 40 GB `gp3` + Public IPv4 | ~\$0.101/hr | ~\$11.32/mo | ~\$74.25/mo | Requires Paid Plan |

> **Critical Credit-Saving Tip**: Never leave an `m7i-flex.large` running 24/7 on the Free Plan—it would exhaust \$100 of credits in ~5 weeks. Stop the EC2 instance whenever you finish working (`aws ec2 stop-instances --instance-ids <id>`); while stopped, only the 40 GB EBS volume (~\$3.52/mo) consumes credits.

---

## 4. Recommended Free Plan `terraform.tfvars` Override

No Terraform `.tf` code changes are needed. Simply set in `devops-infrastructure/terraform.tfvars`:

```hcl
instance_type = "m7i-flex.large"
```

Once AWS registration/payment verification completes, run `terraform plan -out=tfplan`, verify the plan uses `m7i-flex.large`, and apply only after explicit approval.
