# DevOps End-to-End Project – Final Acceptance Report

**Date**: 2026-12-08  
**Selected AWS Region**: `eu-north-1` (Stockholm)  
**AWS Project**: `213005830810` (**FREE Plan** – `ACTIVE`, **\$100.00 USD** remaining credits verified after full deployment & testing, expires `2027-06-08`)  
**Execution Status**: **100% Complete & Live Verified End-to-End on AWS EC2 (`eu-north-1`)**

---

## 1. Final Production-Style Architecture (Live Verified on AWS `eu-north-1`)

```mermaid
flowchart LR
    Dev["Developer Push"] --> GHApp["GitHub (Private): mizibizz78-alt/devops-app"]
    GHApp -->|"SCM Poll H/5"| Jenkins["Jenkins LTS 2.580.3 on EC2 (No kubeconfig)"]
    Jenkins -->|"12-Stage CI: Ruff -> Bandit -> Trivy FS -> Pytest -> Build -> Trivy Image -> Smoke -> Newman"| Hub["Docker Hub (Private): mizibizz/hello-newapp:<sha> + sha256 digest"]
    Jenkins -->|"Commit Immutable Digest (dev only)"| GHGitOps["GitHub (Private): mizibizz78-alt/devops-gitops"]
    GHGitOps --> ArgoCD["Argo CD v2.13.3 on k3s v1.31.4+k3s1"]
    subgraph EC2["AWS EC2 m7i-flex.large (eu-north-1, SG locked to 212.150.46.69/32)"]
      Jenkins
      subgraph K8S["Kubernetes (k3s v1.31.4+k3s1)"]
        ArgoCD -->|"Auto-Sync + Self-Heal + Prune"| DEV["DEV Namespace (1 rep, :30080)"]
        DEV -.->|"promote.sh dev qa"| QA["QA Namespace (1 rep, :30081)"]
        QA -.->|"promote.sh qa prd + Manual Argo CD Sync"| PRD["PRD Namespace (2 reps, :30082)"]
        Mon["Prometheus + Alertmanager + Grafana 13.3.2 + Loki 3.6.20 + Grafana Alloy"] -.-> DEV
        Mon -.-> QA
        Mon -.-> PRD
      end
    end
```

### Architectural Guarantees Verified Live
- **Strict CI/CD Boundary**: Jenkins runs on the host with zero Kubernetes credentials (`sudo -u jenkins kubectl get nodes` denied). Jenkins builds, scans, tests, publishes immutable `sha256` images, and updates `devops-gitops` only; **Argo CD** is the sole deployer into `k3s`.
- **Immutable Promotion Pipeline**: Every environment (`dev`, `qa`, `prd`) deploys the exact same Docker Hub image digest (`sha256:4dd0fd887fa49232f513a91916f19ae23c3e360662adc1c68d91c96d83dba5b7`) without rebuilding.
- **AWS Free Plan Compliance**: Provisioned exclusively with Free-Plan-eligible `m7i-flex.large` (`2 vCPU`, `8 GiB RAM`, `40 GB gp3` encrypted EBS) — `$0.00` out-of-pocket charges and zero paid plan upgrades.

---

## 2. Deployed AWS Resources (`eu-north-1`, Terraform `23 added`)

| Resource Type | Resource ID / Name | Key Security & Configuration Details |
|---|---|---|
| **VPC** | `vpc-0ea7aa5d876604676` | Dedicated VPC (`10.20.0.0/16`), DNS hostnames/support enabled |
| **Public Subnet** | `subnet-0dfcb7f1541cfac2f` | `10.20.1.0/24` in `eu-north-1`, `map_public_ip_on_launch = false` |
| **Internet Gateway** | `igw-0ed9b072d7b39a3b6` | Attached to dedicated VPC |
| **Route Table** | `rtb-0b4ea6229c7dd0d27` | Default route `0.0.0.0/0 -> IGW`, associated with public subnet |
| **Security Group** | `sg-0b99e0c91420e7075` | Inbound strictly `212.150.46.69/32` (ports `22`, `80`, `443`, `8080`, `30080-30082`, `30443`); **zero `0.0.0.0/0` inbound**; scoped outbound (`443`, `80`, `53`, `123`) |
| **EC2 Key Pair** | `devops-e2e-lab-key` | Local Ed25519 key (`~/.ssh/devops-e2e`), private key never committed |
| **IAM Role & Profile** | `devops-e2e-lab-ec2-role` / `devops-e2e-lab-ec2-profile` | Least-privilege EC2 role |
| **EC2 Instance** | **`i-0ca6e056e022ae999`** | `m7i-flex.large`, Ubuntu 24.04.1 LTS (`ami-086cdc5fb4423be9f`), IP `13.61.141.73` *(changes on stop/start)*, **IMDSv2 `required` (`HopLimit=1`)** |
| **EBS Root Volume** | `vol-04a75fbf761f4d534` | `40 GB gp3`, **`Encrypted: true`** (`16 GB` used / `23 GB` free with full stack running) |

---

## 3. Repository & Registry URLs

### Private GitHub Repositories (Authenticated as `mizibizz78-alt`)
| Repository | Visibility | URL | HEAD Commit | Security Verification |
|---|---|---|---|---|
| `devops-infrastructure` | Private | https://github.com/mizibizz78-alt/devops-infrastructure | `0b83071` | Dependabot enabled; Trivy IaC `0` HIGH/CRITICAL; Trivy secret `0` findings |
| `devops-app` | Private | https://github.com/mizibizz78-alt/devops-app | `077fca1` | Dependabot enabled; Ruff `0`, Bandit `0`, Trivy FS/Image `0`; Trivy secret `0` findings |
| `devops-gitops` | Private | https://github.com/mizibizz78-alt/devops-gitops | `1565248` | Dependabot enabled; Trivy K8s `0` HIGH/CRITICAL; Trivy secret `0` findings |

*(Note: GitHub branch protection API returned HTTP 403 on private repositories under a GitHub Free account.)*

### Private Docker Hub Repository (Authenticated as `mizibizz`)
| Repository | Visibility | Latest CI Tag | Verified Immutable Digest |
|---|---|---|---|
| `mizibizz/hello-newapp` | Private (`is_private=True`) | `077fca1` | `sha256:4dd0fd887fa49232f513a91916f19ae23c3e360662adc1c68d91c96d83dba5b7` |

---

## 4. Actual Verified Tool Versions

| Component | Workstation (Windows) | AWS EC2 Server (Ubuntu 24.04.1 LTS) |
|---|---|---|
| **AWS CLI** | `2.43.4` (`aws login` + Agent Toolkit) | — |
| **Terraform / Provider** | `1.10.5` (`hashicorp/aws v5.100.0`) | — |
| **Git / GitHub CLI** | `2.50.0.windows.1` / `gh 2.106.1` | `git 2.43.0` |
| **Docker / Buildx** | `29.2.0` (`Desktop 4.60.0`) | `29.10.1` / `Buildx v0.39.1` |
| **Jenkins / Java** | — | **Jenkins `2.580.3`** / OpenJDK `21.0.13.1` |
| **Kubernetes / Helm** | `kubectl v1.34.1` / `helm v3.16.4` | **`k3s v1.31.4+k3s1`** / `helm v3.16.4` |
| **Argo CD** | — | **`v2.13.3`** (Server + CLI, 7/7 pods) |
| **Monitoring Stack** | — | Prometheus + Alertmanager `0.35.1` + **Grafana `13.3.2`** + **Loki `3.6.20`** + **Grafana Alloy** |
| **Security & Testing** | `trivy 0.77.0`, `newman` + `htmlextra`, `uv 0.13.13` | `trivy 0.77.0`, `newman 6.2.3`, Node.js `v20.20.2`, Python `3.12.3` |
| **App Runtime Image** | — | `python:3.12-slim` (Debian 13.8 patched), Flask `3.1.0`, Gunicorn `23.0.0`, `prometheus-client 0.21.1` |

---

## 5. Service Endpoints & Secure Access Instructions

> **Note**: When stopped and restarted via `.\scripts\start-lab.ps1`, AWS assigns a fresh public IPv4 address (no Elastic IP cost while stopped) and the script automatically updates `allowed_cidr` if your home IP changes and prints the current URLs. During live validation, the EC2 IP was `13.61.141.73`.

### Recommended Single-Command Access (`scripts/open-lab.ps1`)
```powershell
# Opens one encrypted SSH tunnel for all 7 interfaces (Control Center, Jenkins, Argo CD, Grafana, DEV, QA, PRD)
# and launches http://localhost:8888 automatically (handles EC2 public IP changes dynamically)
.\scripts\open-lab.ps1
```

| Service | Direct URL (Operator `/32` IP Only) | Secure SSH Tunnel URL (Recommended) | Authentication Status |
|---|---|---|---|
| **DEV Application** | `http://<EC2_IP>:30080` (`/`, `/health`, `/version`, `/metrics`) | — | Public to `/32` operator IP |
| **QA Application** | `http://<EC2_IP>:30081` | — | Public to `/32` operator IP |
| **PRD Application** | `http://<EC2_IP>:30082` | — | Public to `/32` operator IP |
| **Centralized Control Center** | *(SSH tunnel only — strictly bound to `127.0.0.1:8888`, never exposed in SG)* | `http://localhost:8888` | Aggregated live status UI (`systemd/devops-dashboard.service`) |
| **Jenkins UI** | `http://<EC2_IP>:8080` | `http://localhost:8080` | Admin password rotated; `initialAdminPassword` deleted |
| **Argo CD UI** | `https://<EC2_IP>:30443` | `https://localhost:8443` | Admin password rotated (bcrypt); `argocd-initial-admin-secret` deleted |
| **Grafana UI** | *(SSH tunnel only — port 30300 not exposed in SG)* | `http://localhost:3000` (`/d/devops-platform-overview`, `/d/python-app-metrics`) | Out-of-band K8s secret `monitoring/grafana-admin-credentials` |

---

## 6. Complete Acceptance Test Results (100% Live Executed)

| Category | Acceptance Test | Live Verified Evidence |
|---|---|---|
| **IaC & AWS** | Terraform `fmt`, `validate`, `trivy config`, `plan`, `apply` | `23 added, 0 changed, 0 destroyed` in `eu-north-1`; `0` HIGH/CRITICAL IaC findings |
| **Server Bootstrap** | `bootstrap.sh`, systemd services, host resources | All tools installed & active; full stack uses `3.9 GiB / 7.6 GiB` RAM (`3.7 GiB` avail) & `16 GB / 38 GB` disk (`40%`) |
| **CI/CD Isolation** | Verify Jenkins cannot access Kubernetes | `sudo -u jenkins kubectl get nodes` -> **DENIED (`PASS`)** |
| **Jenkins CI** | 12-stage live Build #3 (`devops-app` commit `077fca1`) | **`SUCCESS` (`66.5s`)**, 12 archived artifacts, JUnit **`16/16` passed (`0` failed)**, Trivy FS/Image `0` CVEs, pushed private `sha256:4dd0fd88...`, auto-committed `722c538` to `devops-gitops` |
| **DEV Auto-Deploy** | GitOps automatic reconciliation after Jenkins commit | `devops-app-dev` auto-synced `1.0.3-077fca1`, `1/1 Running`, `http://13.61.141.73:30080/health` `200 OK` |
| **DEV -> QA Promo** | `scripts/promote.sh dev qa --push` (commit `93bc475`) | Exact same `sha256:4dd0fd88...` deployed to QA (`:30081`), Newman **`10/10` assertions passed** |
| **Bypass Prevention** | `promote.sh dev prd` & piped `promote.sh qa prd` | Both rejected (`exit 1` — direct DEV->PRD forbidden, interactive confirmation required) |
| **QA -> PRD Gate** | `promote.sh qa prd` (commit `1541927`) + Manual Argo CD sync | Stayed `OutOfSync` under `Manual` sync until explicit `argocd app sync devops-app-prd --prune`; **2/2 Running** replicas on `:30082`; Newman **`10/10` passed** |
| **GitOps Rollback** | `git revert 1541927` (`156355d`) & Roll-Forward (`605777e`) | PRD cleanly reverted to `1.0.0-ba88a59` and rolled forward to `1.0.3-077fca1`; all 3 envs aligned on identical digest |
| **Metrics & Dashboards** | Prometheus scrape + Grafana `13.3.2` datasources & dashboards | `up{job="devops-app"} == 1` for all 4 pods (`dev`/`qa`/`prd`); `http_requests_total` & `app_info` live; `Python App Metrics` + Kubernetes dashboards provisioned |
| **Centralized Logs** | Loki `3.6.20` + Grafana Alloy (replacing EOL Promtail) | Ingesting logs from all 6 namespaces (`argocd`, `dev`, `kube-system`, `monitoring`, `prd`, `qa`), including structured `devops_app` HTTP logs |
| **Controlled Alerting** | Trigger `DevopsAppUnavailable` on DEV & verify resolution | Transitioned `none -> pending -> firing` (`critical`) in Prometheus & `active` in Alertmanager; restored auto-sync -> DEV recovered & all 8 custom alert rules `inactive` (`p95 = 9.5ms`) |
| **Failure Gates** | 6 controlled failures + Jenkins Build #2 failure | Verified `exit 1` on Ruff, Bandit, Pytest, Newman, container crash, K8s `ErrImagePull` (PRD `100%` unaffected); failed Jenkins build prevented Docker push & GitOps commit |
| **Pod Recovery** | `kubectl -n dev delete pod ...` | ReplicaSet recreated & `Ready` in **6s**; `/health` `200 OK` |
| **Drift Self-Heal** | `kubectl -n dev scale deploy/devops-app --replicas=3` | Argo CD automatically reconciled DEV back to `replicas: 1` in **2s** |
| **Jenkins Outage** | `sudo systemctl stop jenkins` | DEV/QA/PRD all remained **`HTTP 200`** & Argo CD `Synced`; `systemctl start jenkins` recovered to `HTTP 200` in **2s** |
| **EC2 Reboot Recovery** | `aws ec2 reboot-instances` (new `boot_id` confirmed) | `docker`, `jenkins`, `k3s`, Argo CD (7/7), `dev`/`qa`/`prd`, and monitoring (8/8) recovered automatically; **`scripts/health-check.sh` -> `ALL HEALTH CHECKS PASSED`** |
| **Stop/Start & IP Rotation** | `scripts/stop-lab.ps1` -> `scripts/start-lab.ps1` -> `scripts/open-lab.ps1` | Verified real EC2 public IP rotation (`13.61.141.73` -> `51.20.67.231`); auto-discovered new IP, handled SSH host key safely, verified all 7 tunneled endpoints `HTTP 200` |
| **8 GiB RAM Optimization** | Monitoring resource limits & retention tuning (`prometheus`, `loki`, `alloy`) | Every monitoring container explicitly memory-capped; Loki `72h` compactor retention & Prometheus `5d`/`3GB` retention applied; live node RAM **`3.42 / 7.59 GiB` (`45%`, `4.17 GiB` avail, `0 GiB` swap)**, CPU **`6.9%`**, Disk **`40.1%`** |
| **Centralized Dashboard & Evidence** | `dashboard/server.py` (`127.0.0.1:8888`) + Grafana Overview + Live Screenshots | Verified `SYSTEM: HEALTHY`, all 10 telemetry panels live, and captured 5 live screenshots + JSON snapshot in [`docs/evidence/`](docs/evidence/) |
| **Argo CD RBAC & PRD Gate** | `argocd/argocd-rbac-cm.yaml` + project roles live check (`argocd admin settings rbac can --namespace argocd`) | `role:ci-observer` sync=`No`, `role:dev-deployer` DEV/QA=`Yes` & **PRD=`No`**, `role:prd-approver` PRD=`Yes`; Jenkins has zero `kubectl` and zero Argo CD creds |
| **Auto Trigger (Git Push)** | Controlled push (`devops-app` `7ccefcb`) with declarative `H/5 * * * *` SCM polling (no public webhook, no manual click) | Jenkins automatically triggered **Build `#4`** (`SUCCESS` in `57.0s`, digest `sha256:827c48a2a483...`), auto-committed `636b430` to `devops-gitops/overlays/dev` only; Argo CD auto-deployed **DEV** (`1.0.4-7ccefcb`) while **QA** & **PRD** remained untouched on `1.0.3-077fca1` |
| **State & IaC Hardening** | `scripts/backup-tfstate.ps1 -CleanPlan` + `terraform plan` (Task 3 & 4) | Stale `tfplan` deleted, NTFS ACL restricted strictly to local user, DPAPI-encrypted off-repo backup saved (`46.5 KB`), `m7i-flex.large` default & `0 to add, 0 to change, 4 to destroy` SG cleanup plan verified (held for approval) |
| **Security Audit** | AWS SG, IMDSv2, EBS, PodSecurity, Secrets | Zero `0.0.0.0/0` SG ingress; IMDSv2 `required`; EBS `Encrypted: true`; `PodSecurity: restricted` + `NetworkPolicy`; `uid=10001`, `readOnlyRootFilesystem=true`; Trivy secret scan `0` across all 3 repos |

### Captured Live Verification Evidence (`docs/evidence/`)
- [`01-centralized-control-center.png`](docs/evidence/01-centralized-control-center.png) — Live Centralized Control Center (`SYSTEM: HEALTHY`, DEV/QA/PRD versions & immutable `sha256` digests, Jenkins Build #3 `SUCCESS`, Argo CD `Synced/Healthy`, EC2 CPU/RAM/Disk, Prometheus metrics, and all 19 running k3s pods)
- [`02-prd-application.png`](docs/evidence/02-prd-application.png) — Live PRD Flask application (`1.0.3-077fca1`)
- [`03-jenkins-login.png`](docs/evidence/03-jenkins-login.png) — Live Jenkins LTS `2.580.3` (authentication enforced)
- [`04-grafana-login.png`](docs/evidence/04-grafana-login.png) — Live Grafana `13.3.2` (authentication enforced, tunneled only)
- [`05-argocd-login.png`](docs/evidence/05-argocd-login.png) — Live Argo CD `v2.13.3` (authentication enforced)
- [`live-control-center-status.json`](docs/evidence/live-control-center-status.json) — Structured live telemetry snapshot from `/api/status`
- Step-by-step live walkthrough: [`DEMO_GUIDE.md`](DEMO_GUIDE.md)

---

## 7. Security Limitations & Production Upgrade Path

1. **Single-Node Architecture**: Running 2 replicas in `prd` provides zero-downtime `RollingUpdate` (`maxUnavailable: 0`) and pod-crash resiliency, **not** multi-AZ host High Availability.
2. **Jenkins Docker Group Membership**: Allowing `jenkins` to talk to `/var/run/docker.sock` is root-equivalent on the build host; mitigated by zero Kubernetes credentials on Jenkins (production upgrade: dedicated rootless BuildKit / Kaniko builders).
3. **Self-Signed TLS / HTTP NodePorts**: Admin UIs should be accessed via the SSH tunnel above; production deployments should place an ALB/Ingress with ACM TLS certificates in front of workloads.
4. **GitHub Private Repo Branch Protection**: Unavailable on GitHub Free private repositories (upgrade to GitHub Pro or enforce via GitHub Rulesets on public/org plans).
5. **Local Terraform State**: Excluded via `.gitignore`; production teams should migrate to an encrypted S3 backend (`versions.tf`).

---

## 8. AWS Free Plan Credit Status & Cost Management (`eu-north-1`)

- **Verified AWS Plan**: `FREE` (`ACTIVE`, project `213005830810`, expires `2027-06-08`)
- **Verified Remaining Credits (Post-Deployment & Testing)**: **\$100.00 USD** *(well above the \$20 safety floor; Free Plan credits settle asynchronously with ~24h billing delay — expected deduction for this ~2-hour deployment/testing session is `< $0.30 USD`)*

| Resource | Running Rate (`eu-north-1`) | While EC2 is STOPPED (`stop-lab.ps1`) | Monthly Lab Usage (4h/d, 20d = 80h/mo) |
|---|---:|---:|---:|
| EC2 `m7i-flex.large` | ~\$0.1017/hr | **\$0.00/hr** | ~\$8.14 *(credits)* |
| Auto-assigned Public IPv4 | \$0.0050/hr | **\$0.00/hr** *(released on stop)* | ~\$0.40 *(credits)* |
| **40 GB `gp3` Encrypted EBS** | ~\$4.20/mo | **~\$4.20/mo (~\$0.14/day)** *(continues consuming credits while stopped)* | ~\$4.20 *(credits)* |
| VPC / Subnet / IGW / RT / SG / IAM | \$0.00 | **\$0.00** | \$0.00 |
| **Total Estimated Credit Usage** | **~\$0.1125/hr** | **~\$0.14/day** | **~\$12.74/mo** (**\$0.00** out-of-pocket on Free Plan) |

---

## 9. Lab Start, Stop & Teardown Instructions

### Stop EC2 Between Lab Sessions (Preserves All State & Halts Compute Burn)
```powershell
.\scripts\stop-lab.ps1
```

### Resume EC2 Later (Auto-Updates SG if Your Public IP Changed & Prints Fresh URLs)
```powershell
.\scripts\start-lab.ps1
```

### Permanent Teardown (Eliminates All Resources Including the 40 GB EBS Volume — Run Only When Ready)
```powershell
# Export temporary AWS CLI v2 login session credentials for Terraform
$c = & "$env:LOCALAPPDATA\Programs\Amazon\AWSCLIV2\aws.exe" configure export-credentials --format process | ConvertFrom-Json
$env:AWS_ACCESS_KEY_ID     = $c.AccessKeyId
$env:AWS_SECRET_ACCESS_KEY = $c.SecretAccessKey
$env:AWS_SESSION_TOKEN     = $c.SessionToken

cd devops-infrastructure
terraform plan -destroy
terraform destroy
```
