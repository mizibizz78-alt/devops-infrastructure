# Local Setup, AWS Authentication & Terraform Deployment

## 1. Prerequisites
- Windows 10/11 (PowerShell 5.1+) or Linux/macOS
- AWS Account with IAM permissions to create VPC, Subnet, IGW, Route Table, Security Group, Key Pair, IAM Role/Instance Profile, and EC2 instances
- GitHub account (to host your 3 repositories) and Docker Hub account

## 2. Prepare Local Windows Workstation

Run the automated setup helper:
```powershell
.\scripts\setup.ps1 -InstallMissing -GenerateSshKey
```
This checks/installs `git`, `terraform`, `aws`, `docker`, `python`, `node`, `kubectl`, `helm`, `trivy`, and `newman`, and generates an Ed25519 SSH key pair at `~/.ssh/devops-e2e` (public key at `~/.ssh/devops-e2e.pub`).

> **Never commit `~/.ssh/devops-e2e` (private key) to Git.**

## 3. AWS Authentication Setup (No Hardcoded Keys)

Choose one of the following sanctioned authentication methods:

### Option A: AWS IAM Identity Center (SSO – Recommended)
```powershell
aws configure sso
aws sso login --profile devops-lab
$env:AWS_PROFILE = "devops-lab"
aws sts get-caller-identity
```

### Option B: Standard Local Credentials (`~/.aws/credentials`)
```powershell
aws configure
# Enter your IAM user's Access Key ID, Secret Access Key, default region (eu-north-1), output (json)
aws sts get-caller-identity
```

### Option C: Temporary Session Credentials (STS)
```powershell
$env:AWS_ACCESS_KEY_ID = "<TEMP_KEY>"
$env:AWS_SECRET_ACCESS_KEY = "<TEMP_SECRET>"
$env:AWS_SESSION_TOKEN = "<TEMP_TOKEN>"
aws sts get-caller-identity
```

## 4. Terraform Configuration & Deployment

```powershell
cd devops-infrastructure

# 1. Create terraform.tfvars from the example (gitignored)
Copy-Item terraform.tfvars.example terraform.tfvars

# 2. Discover your current public IPv4 address
(Invoke-RestMethod https://checkip.amazonaws.com).Trim() + "/32"

# 3. Edit terraform.tfvars and set allowed_cidr = "<YOUR_PUBLIC_IP>/32" and owner = "<YOUR_HANDLE>"

# 4. Validate & inspect plan
terraform fmt -check -recursive
terraform init
terraform validate
terraform plan -out=tfplan
```

Review the plan output and cost estimate (~$0.101/hr for `t3.large` + 40 GB `gp3` + Public IPv4). **Only after explicit approval**, provision resources:
```powershell
terraform apply tfplan
```

## 5. Verify SSH Connectivity & Server Bootstrap

```powershell
# Retrieve connection commands
terraform output ssh_command
terraform output ssh_tunnel_command

# Connect via SSH and watch bootstrap progress (takes ~5-8 minutes)
ssh -i "$env:USERPROFILE\.ssh\devops-e2e" ubuntu@<SERVER_PUBLIC_IP> "tail -f /var/log/devops-bootstrap.log"

# Verify completion status
ssh -i "$env:USERPROFILE\.ssh\devops-e2e" ubuntu@<SERVER_PUBLIC_IP> "cat /var/log/devops-bootstrap.status"
```

## 6. Secure Administrative Access (SSH Tunnel Recommended)
Instead of exposing administrative UIs directly, open a single SSH tunnel:
```powershell
ssh -i "$env:USERPROFILE\.ssh\devops-e2e" `
  -L 8080:127.0.0.1:8080 `
  -L 8443:127.0.0.1:30443 `
  -L 3000:127.0.0.1:30300 `
  ubuntu@<SERVER_PUBLIC_IP>
```
Then browse locally to:
- **Jenkins**: `http://localhost:8080`
- **Argo CD**: `https://localhost:8443`
- **Grafana**: `http://localhost:3000`
