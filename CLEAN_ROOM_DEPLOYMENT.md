# Clean-Room Full Reproducibility Deployment Guide

This guide documents how to recreate the **entire DevOps End-to-End Platform from scratch** starting from an empty workspace, the three private GitHub repositories, and authenticated AWS, GitHub, and Docker Hub accounts — with **zero hardcoded secrets** and **zero manual UI clicking**.

---

## 1. Local Prerequisites (Clean Workstation)

1. Verify or install required local CLIs (`git`, `gh`, `aws` v2, `terraform >= 1.10`, `docker`, `kubectl`, `helm`, `trivy`, `python3`, `node`/`newman`):
   ```powershell
   # Clone the three repositories into a clean workspace directory
   mkdir devops-e2e-clean && cd devops-e2e-clean
   git clone https://github.com/mizibizz78-alt/devops-infrastructure.git
   git clone https://github.com/mizibizz78-alt/devops-app.git
   git clone https://github.com/mizibizz78-alt/devops-gitops.git

   # Check / install missing local tools and generate local Ed25519 SSH key (~/.ssh/devops-e2e)
   .\devops-infrastructure\scripts\setup.ps1 -InstallMissing -GenerateSshKey
   ```
2. Authenticate all three cloud/registry accounts securely (no static IAM keys in files):
   ```powershell
   # AWS CLI v2 browser-based login (Free Plan project, selected Region eu-north-1)
   aws configure set region eu-north-1
   aws login --region eu-north-1
   aws sts get-caller-identity
   aws freetier get-account-plan-state --region us-east-1

   # GitHub CLI & Docker Hub CLI
   gh auth login
   docker login
   ```

---

## 2. Infrastructure Provisioning (Terraform in `eu-north-1`)

1. Create local gitignored `terraform.tfvars` from the Free-Plan-ready template:
   ```powershell
   cd devops-infrastructure
   Copy-Item terraform.tfvars.example terraform.tfvars
   $myIp = (Invoke-RestMethod 'https://checkip.amazonaws.com').Trim()
   (Get-Content -Raw terraform.tfvars) -replace '203\.0\.113\.10/32', "$myIp/32" | Set-Content terraform.tfvars -NoNewline
   ```
   Defaults already enforce:
   - `aws_region = "eu-north-1"`
   - `instance_type = "m7i-flex.large"` (AWS Free Plan eligible, 2 vCPU / 8 GiB RAM)
   - `root_volume_size_gb = 40` (encrypted `gp3` EBS)
   - `enable_direct_jenkins_access = false`, `enable_direct_argocd_access = false`, `enable_direct_monitoring_access = false`, `enable_direct_ingress_access = false` (SSH-tunnel-only admin access; only SSH `22` and DEV/QA/PRD `30080-30082` open strictly to `<YOUR_IP>/32`).

2. Export temporary AWS login credentials in memory and run Terraform:
   ```powershell
   $c = aws configure export-credentials --format process | ConvertFrom-Json
   $env:AWS_ACCESS_KEY_ID     = $c.AccessKeyId
   $env:AWS_SECRET_ACCESS_KEY = $c.SecretAccessKey
   $env:AWS_SESSION_TOKEN     = $c.SessionToken

   terraform init
   terraform fmt -check
   terraform validate
   trivy config --severity HIGH,CRITICAL --exit-code 1 .
   terraform plan -out=tfplan
   # Review plan carefully, then apply:
   terraform apply tfplan
   ```
3. Immediately harden local Terraform state ACLs, delete `tfplan`, and create a DPAPI-encrypted off-repo backup:
   ```powershell
   .\scripts\backup-tfstate.ps1 -CleanPlan
   ```

---

## 3. EC2 Bootstrap Verification (`bootstrap.sh`)

EC2 User Data automatically executes `devops-infrastructure/scripts/bootstrap.sh` on first boot (2 GB swap guardrail, Docker Engine + Buildx, OpenJDK 21, Jenkins LTS, k3s `v1.31.4+k3s1`, Helm `v3.16.4`, Argo CD `v2.13.3` + CLI, Trivy, Python 3, Node.js 20, Newman).

```powershell
# Wait for SSH & inspect bootstrap status (COMPLETED expected after ~4-6 minutes)
.\devops-infrastructure\scripts\start-lab.ps1 -SkipServiceWait
$ip = (aws ec2 describe-instances --region eu-north-1 --instance-ids (terraform -chdir=devops-infrastructure output -raw instance_id) --query 'Reservations[0].Instances[0].PublicIpAddress' --output text).Trim()
ssh -i "$env:USERPROFILE\.ssh\devops-e2e" ubuntu@$ip "cat /var/log/devops-bootstrap.status"
```

---

## 4–9. Automated Post-Bootstrap Configuration (Jenkins, GitOps, App, Monitoring & Control Center)

A **single idempotent command** automates all remaining steps (Jenkins plugins + JCasC + credentials + `devops-app-ci` job + admin password rotation, Argo CD bcrypt rotation + RBAC + private GitOps repo + K8s `dockerhub-regcred` + DEV/QA/PRD apps, 8 GiB-tuned Prometheus/Alertmanager/Grafana/Loki/Grafana Alloy stack + 2 dashboards, and the loopback-only Centralized Control Center systemd service):

```powershell
.\devops-infrastructure\scripts\configure-lab.ps1 -DockerHubUser "<YOUR_DOCKERHUB_USER>"
```

What `configure-lab.ps1` + `post-bootstrap.sh` automates securely at runtime (zero secrets in Git or User Data):
- **Step 5 (Jenkins Initialization)**: Installs plugins via `jenkins-plugin-cli`, applies `scripts/jcasc/jenkins.yaml` using ephemeral `chmod 600` env vars, registers `docker-cred` and `github-token`, creates `devops-app-ci` with declarative `H/5 * * * *` SCM polling, rotates `admin` password, deletes `/var/lib/jenkins/secrets/initialAdminPassword`, and removes the ephemeral env file immediately.
- **Step 6 (GitOps Initialization)**: Rotates Argo CD `admin` password via bcrypt, deletes `argocd-initial-admin-secret`, registers `repo-devops-gitops`, creates `dockerhub-regcred` in `dev`/`qa`/`prd`, and applies `argocd/argocd-rbac-cm.yaml`, `argocd/project.yaml`, and `argocd/{dev,qa,prd}-application.yaml`.
- **Step 7 (Application Deployment)**: Argo CD automatically reconciles `devops-app-dev` (`1` replica, `:30080`) and `devops-app-qa` (`1` replica, `:30081`). Production (`devops-app-prd`, `2` replicas, `:30082`) remains `OutOfSync` until an authorized `role:prd-approver` explicitly runs `argocd app sync devops-app-prd --prune` (or clicks **Sync** in Argo CD UI).
- **Step 8 (Monitoring Installation)**: Creates `monitoring/grafana-admin-credentials`, installs `kube-prometheus-stack` (`5d`/`3GB` retention, capped operator/sidecars), `loki` (`72h` compactor retention), and `alloy` (replacing EOL Promtail), and provisions `ServiceMonitor`, `PrometheusRule`, `python-app-metrics`, and `devops-platform-overview`.
- **Step 9 (Centralized Dashboard Deployment)**: Installs `dashboard/server.py` as `systemd/devops-dashboard.service` bound exclusively to `127.0.0.1:8888` (`MemoryMax=128M`, `NoNewPrivileges=true`).

---

## 10. Secure Access (Single Encrypted SSH Tunnel)

```powershell
.\devops-infrastructure\scripts\open-lab.ps1
```
Opens `http://localhost:8888` (Centralized Control Center) and forwards Jenkins (`http://localhost:8080`), Argo CD (`https://localhost:8443`), Grafana (`http://localhost:3000`), DEV (`http://localhost:30080`), QA (`http://localhost:30081`), and PRD (`http://localhost:30082`) securely over SSH.

---

## 11. End-to-End Health Verification & Cost-Safe Shutdown

```powershell
# Run full host & cluster health check over SSH
ssh -i "$env:USERPROFILE\.ssh\devops-e2e" ubuntu@$ip "bash -s" < .\devops-infrastructure\scripts\health-check.sh

# Verify Centralized Control Center reports SYSTEM: HEALTHY
Invoke-RestMethod http://127.0.0.1:8888/api/status | Select-Object overall_health, systemd

# Close SSH tunnel and stop EC2 between lab sessions to preserve AWS Free Plan credits
.\devops-infrastructure\scripts\open-lab.ps1 -Close
.\devops-infrastructure\scripts\stop-lab.ps1
```
