# Security Hardening & AWS Cost Estimates

## 1. Security Controls Implemented

| Layer | Control | Implementation |
|---|---|---|
| **Secrets Hygiene** | Zero hardcoded credentials in source, User Data, or Git | `.gitignore` blocks `*.tfvars`, `*.tfstate`, `*.pem`, `.env`, `*secret*.yaml`; Trivy secret scan in CI; `GIT_ASKPASS` & `docker login --password-stdin` |
| **AWS Network** | Least-privilege inbound access | Security Group requires `<YOUR_IP>/32` (`0.0.0.0/0` rejected by Terraform variable validation) |
| **EC2 Compute** | Metadata & disk hardening | IMDSv2 enforced (`http_tokens = "required"`, `hop_limit = 1`), 40 GB encrypted `gp3` EBS, least-privilege IAM role |
| **Container** | Hardened runtime image | Multi-stage `python:3.12-slim`, non-root UID `10001`, `readOnlyRootFilesystem: true`, `allowPrivilegeEscalation: false`, `capabilities.drop: [ALL]`, `seccompProfile: RuntimeDefault` |
| **CI/CD Boundary** | Strict separation of duties | Jenkins has **no kubeconfig** and cannot run `kubectl`; Argo CD is the sole cluster deployer |
| **Kubernetes** | Defense-in-depth isolation | Pod Security Admission `restricted`, `ResourceQuota`, `NetworkPolicy`, `automountServiceAccountToken: false`, Argo CD `AppProject` allowlist |
| **Supply Chain** | Immutable image promotion | Build Once, Deploy Many via `sha256` digests; SAST (Bandit) + dependency/secret/image scanning (Trivy) gate every push |

## 2. Residual Risks & Architectural Limitations
1. **Docker Socket on Jenkins**: Jenkins belongs to the `docker` group on the EC2 host (root-equivalent on that VM). Mitigated by dedicated build VM, no Kubernetes credentials on the `jenkins` user, and PR-protected `Jenkinsfile`. Enterprise upgrade path: rootless BuildKit / Kaniko on isolated agents.
2. **Single-EC2 Single Point of Failure**: Multi-replica `prd` (`replicas: 2`) provides zero-downtime rolling updates and pod recovery, **not** AZ/host High Availability.
3. **Self-Signed TLS on Argo CD**: Default k3s/Argo CD NodePort uses a self-signed certificate. Use SSH tunneling (`-L 8443:127.0.0.1:30443`) for encrypted transport, or attach a domain + `cert-manager` Let's Encrypt certificate.
4. **Local Terraform State**: Default local state is convenient for single-user labs (and gitignored). Migrate to an encrypted S3 backend (`versions.tf`) for team collaboration.

## 3. Estimated AWS Infrastructure Costs (`eu-north-1` On-Demand)

| Resource | Specification | Hourly Rate | 24/7 Monthly (730h) | Lab Usage (4h/day, 20d = 80h) |
|---|---|---:|---:|---:|
| EC2 `t3.large` | 2 vCPU, 8 GiB RAM, Ubuntu 24.04 | ~\$0.0912 | ~\$66.58 | ~\$7.30 |
| EBS Root Volume | 40 GB `gp3` encrypted (3000 IOPS) | ~\$0.0048 | ~\$3.52 | ~\$3.52 |
| Public IPv4 Address | 1 in-use public IPv4 | \$0.0050 | ~\$3.65 | ~\$0.40 |
| VPC / Subnet / IGW / RT / SG / IAM | Standard networking & IAM | \$0.00 | \$0.00 | \$0.00 |
| Data Transfer (Light lab traffic) | < 5 GB/mo outbound | ~\$0.00 | < \$0.50 | < \$0.10 |
| **Estimated Total** | | **~\$0.101/hr** | **~\$74.25/mo** | **~\$11.32/mo** |

> **Cost-Control Tip**: Stop the EC2 instance overnight (`aws ec2 stop-instances --instance-ids <id>`) to pay only ~\$3.52/month for the 40 GB EBS volume, or run `terraform destroy` when the demo is complete.
