# DevOps End-to-End Project – Implementation Task Tracker

> **Legend:**
> - `[x]` **Completed & Verified** — Implemented and verified via real live execution on AWS EC2 (`eu-north-1`) and/or local workstation.
> - `[~]` **Implemented / Known Plan Limitation** — Implemented and verified where supported; external tier constraint noted explicitly.

---

## Phase 1: Project Initialization & GitHub Integration (`mizibizz78-alt`)
- [x] Workspace & tool audit; installed `terraform v1.10.5`, `trivy v0.77.0`, `gh v2.106.1`, `helm v3.16.4`, `uv 0.13.13`, `k3d v5.9.0`, `newman` + `htmlextra`
- [x] Upgraded AWS CLI to **v2.43.4** (`%LOCALAPPDATA%\Programs\Amazon\AWSCLIV2\aws.exe`), configured selected Region **`eu-north-1`**, authenticated via browser **`aws login --region eu-north-1`** (AWS project `213005830810`, `FREE` plan ACTIVE, **\$100.00 USD** credits expiring `2027-06-08`)
- [x] Installed **Agent Toolkit for AWS** (`aws configure agent-toolkit --yes --region us-east-1`): 28 default AWS skills installed (`~/.cline/skills` & `~/.agents/skills`), verified `136` catalog skills, configured `aws-mcp` (`AWS_MCP_PROXY_PROFILES="default"`) in `~/.cline/mcp.json` and VS Code Cline `cline_mcp_settings.json`, installed official `aws-starter-rules.md`
- [x] Generated local Ed25519 SSH key pair (`~/.ssh/devops-e2e` / `.pub`, private key never committed)
- [x] Created 3 private GitHub repositories under `mizibizz78-alt`, configured `origin` remotes, enabled Dependabot vulnerability alerts, verified `0` secrets via Trivy `0.77.0`, and pushed `main`:
  - `https://github.com/mizibizz78-alt/devops-infrastructure` (`0b83071`)
  - `https://github.com/mizibizz78-alt/devops-app` (`077fca1`)
  - `https://github.com/mizibizz78-alt/devops-gitops` (`1565248`)
- [~] GitHub branch protection on `main` (returned HTTP 403 on private repos — GitHub Free plan limitation; requires GitHub Pro or public repo visibility)

## Phase 2 & 3: AWS Infrastructure (Terraform) & EC2 Bootstrap (`eu-north-1`)
- [x] Migrated infrastructure from `eu-west-1` to **`eu-north-1`** and selected Free-Plan-eligible **`m7i-flex.large`** (2 vCPU, 8 GiB RAM, x86_64) in gitignored `terraform.tfvars`
- [x] Verified `terraform fmt`, `terraform init`, `terraform validate`, `trivy config` (`0` HIGH/CRITICAL findings), and `terraform plan -out=tfplan` (`23` to add, `0` to change, `0` to destroy)
- [x] Executed approved **`terraform apply "tfplan"`** (`23 added, 0 changed, 0 destroyed`):
  - VPC `vpc-0ea7aa5d876604676`, Subnet `subnet-0dfcb7f1541cfac2f` (`map_public_ip_on_launch = false`), IGW `igw-0ed9b072d7b39a3b6`, Route Table `rtb-0b4ea6229c7dd0d27`
  - Security Group `sg-0b99e0c91420e7075` (zero `0.0.0.0/0` inbound; strictly locked to `212.150.46.69/32`; scoped outbound ports `443/80/53/123`)
  - IAM Role `devops-e2e-lab-ec2-role`, Instance Profile `devops-e2e-lab-ec2-profile`, Key Pair `devops-e2e-lab-key`
  - EC2 Instance **`i-0ca6e056e022ae999`** (`m7i-flex.large`, Ubuntu 24.04.1 LTS `ami-086cdc5fb4423be9f`, Public IP `13.61.141.73`, IMDSv2 `required` / HopLimit `1`, encrypted 40 GB `gp3` EBS `vol-04a75fbf761f4d534`)
- [x] Established SSH connectivity and verified full `bootstrap.sh` installation (patched Jenkins 2026 APT GPG key & full `openjdk-21-jre` in `bootstrap.sh`, pushed `0b83071`):
  - Git `2.43.0`, Docker `29.10.1` + Buildx `v0.39.1`, OpenJDK `21.0.13.1`, Jenkins `2.580.3` (`active`/`enabled`), k3s `v1.31.4+k3s1` (`active`/`Ready`), Helm `v3.16.4`, Argo CD `v2.13.3` (7/7 pods `Running`) + CLI `v2.13.3`, Trivy `0.77.0`, Python `3.12.3`, Node.js `v20.20.2`, Newman `6.2.3`
- [x] Verified strict CI/CD isolation: `sudo -u jenkins kubectl get nodes` denied (`PASS`)

## Phase 4 & 5: Application (`devops-app`) & Private Docker Hub (`mizibizz/hello-newapp`)
- [x] Ported `hello-newapp` Flask + 10 Prometheus metrics + env config (`APP_NAME`, `DEPARTMENT`, `APP_USERNAME`, `APP_ENV`, `APP_VERSION`, `GIT_SHA`) + `/health` + `/version` (`delivery: "gitops-argocd"`) + structured logging + unit tests + Postman collection
- [x] Verified `ruff check .` (0 errors), `bandit -r app.py -ll` (0 issues), `trivy fs` (0 vulns/secrets/misconfigs), `pytest --cov=app` (`6/6` passed, `81%`)
- [x] Hardened multi-stage `Dockerfile` (`python:3.12-slim` + Debian security upgrades, non-root `uid=10001(appuser)`, stdlib `HEALTHCHECK`, Gunicorn `--workers 1 --threads 4`): **Trivy image scan: `0` HIGH/CRITICAL CVEs (`exit 0`)**
- [x] Created **private** Docker Hub repository `mizibizz/hello-newapp` (`is_private=True`), published immutable images via Jenkins CI, and verified pull by `sha256` digest

## Phase 6 & 7: Live Jenkins CI Pipeline on EC2
- [x] Installed Jenkins plugins (`workflow-aggregator`, `git`, `github`, `credentials-binding`, `junit`, `ws-cleanup`, `timestamper`), configured `docker-cred` (`mizibizz`) and `github-token` (`mizibizz78-alt`), created `devops-app-ci` Pipeline job with `H/5 * * * *` SCM polling
- [x] Rotated Jenkins `admin` password via Groovy API (`new_pwd=200`, `old_pwd=401`) and deleted `/var/lib/jenkins/secrets/initialAdminPassword`
- [x] Executed live 12-stage declarative **Jenkins Build #3** on commit `077fca1`:
  - **`SUCCESS` (`66.5s`)**, **12 archived build reports** (`bandit`, `ruff`, `coverage.xml`, `junit-unit.xml`, `newman-junit.xml`, `newman-report.html`, `smoke-{health,version}.json`, `trivy-fs`, `trivy-image`), JUnit **`16 passed, 0 failed, 0 skipped`**
  - Automatically published `mizibizz/hello-newapp:077fca1@sha256:4dd0fd887fa49232f513a91916f19ae23c3e360662adc1c68d91c96d83dba5b7`
  - Automatically updated `devops-gitops/overlays/dev/kustomization.yaml` (commit `722c538`) without Jenkins ever touching Kubernetes

## Phase 8, 9, 10 & 11: Live Argo CD GitOps, Promotions & Rollback on EC2
- [x] Rotated Argo CD admin password via bcrypt & deleted `argocd-initial-admin-secret`; configured private `repo-devops-gitops` and `dockerhub-regcred` in `dev`, `qa`, `prd`
- [x] Deployed `AppProject/devops-app` and `Application`s for `dev`, `qa`, `prd` (`PodSecurity: restricted` enforced, `NetworkPolicy`, `ResourceQuota`, `readOnlyRootFilesystem: true`, `uid=10001`)
- [x] Verified **DEV automatic GitOps deployment** (`http://13.61.141.73:30080`): auto-synced commit `722c538` -> `1.0.3-077fca1`, `Synced/Healthy`
- [x] Verified **DEV -> QA promotion** (`scripts/promote.sh dev qa --push`, commit `93bc475`): exact same immutable digest deployed in QA (`http://13.61.141.73:30081`), Newman **`10/10` passed**
- [x] Verified **Approval Bypass Prevention**: `promote.sh dev prd` blocked (`exit 1`); piped non-TTY `promote.sh qa prd` blocked (`exit 1`)
- [x] Verified **QA -> PRD promotion & Manual Argo CD Approval Gate** (commit `1541927`): remained `OutOfSync` under `Manual` policy until explicit `argocd app sync devops-app-prd --prune` -> **2/2 Running** replicas on `http://13.61.141.73:30082`, Newman **`10/10` passed**
- [x] Verified **GitOps Rollback & Roll-Forward** on PRD: `git revert 1541927` (commit `156355d`) rolled PRD back cleanly to `1.0.0-ba88a59`; roll-forward commit `605777e` restored PRD to `1.0.3-077fca1` so all 3 environments run identical digest `sha256:4dd0fd88...`

## Phase 12: Live Monitoring & Observability Stack on EC2
- [x] Deployed **`kube-prometheus-stack`** (Prometheus, Alertmanager `0.35.1`, Grafana `13.3.2`, Operator, kube-state-metrics, node-exporter), **Loki `3.6.20`** (SingleBinary), and **Grafana Alloy** (replacing EOL Promtail) — all **8/8 pods `Running`**
- [x] Verified Prometheus scraping `up{job="devops-app"} == 1` across all 4 pods (`dev` x1, `qa` x1, `prd` x2) with live `http_requests_total` and `app_info` metrics
- [x] Verified Grafana `13.3.2` (`database: ok`) datasources (`Prometheus`, `Loki`, `Alertmanager`) and provisioned **`Python App Metrics`** (`uid: python-app-metrics`) + Kubernetes dashboards
- [x] Verified Loki log ingestion via Grafana Alloy across all 6 namespaces (`argocd`, `dev`, `kube-system`, `monitoring`, `prd`, `qa`) including structured `devops_app` JSON/KV logs
- [x] Fixed Prometheus `exported_endpoint` relabel filter for `DevopsAppHighResponseLatency` (`p95 = 9.5ms`, zero false positives) and added `DevopsAppUnavailable` (`devops-gitops` commits `6a63482` & `1565248`)
- [x] Verified **Controlled Alert Firing & Resolution**: paused `devops-app-dev` auto-sync and scaled DEV to 0 -> `DevopsAppUnavailable` transitioned `none -> pending -> firing` (`severity: critical`) in Prometheus and appeared `active` in Alertmanager -> restored auto-sync -> DEV self-healed and alert resolved cleanly (`0` active alerts across all 8 custom rules)

## Phase 13, 14 & 15: Failure Testing, Reboot Recovery, Security Audit & Cost Protection
- [x] Executed & verified 6 controlled CI/K8s failure gates: Ruff lint (`exit 1`), Bandit SAST (`exit 1`), Pytest (`exit 1`), Newman API (`exit 1`), container crash (`exit 1`), K8s `ErrImagePull` (PRD unaffected `100%`), plus Jenkins Build #2 failure proving failed CI never pushes Docker images or updates GitOps
- [x] Verified **Pod Deletion Auto-Recovery** in live EC2 `dev` (recreated & `Ready` in **6s**, `/health` `200 OK`)
- [x] Verified **Argo CD Manual Drift Self-Heal** in live EC2 `dev` (scaled to 3 -> reconciled back to `1` in **2s**)
- [x] Verified **Jenkins Outage Resilience** on live EC2 (`systemctl stop jenkins` -> DEV/QA/PRD all stayed `HTTP 200`, Argo CD `Synced` -> restarted Jenkins, recovered to `HTTP 200` in **2s**)
- [x] Verified **Live EC2 Reboot Recovery** (`aws ec2 reboot-instances`, new kernel `boot_id` confirmed): `docker`, `jenkins`, `k3s`, Argo CD (7/7), `dev`/`qa`/`prd`, and monitoring (8/8) recovered automatically; `scripts/health-check.sh` reported **`ALL HEALTH CHECKS PASSED`**
- [x] Completed final security & credit audit (`FREE` plan ACTIVE, **\$100.00 USD** remaining credits, zero `0.0.0.0/0` SG ingress, IMDSv2 enforced, encrypted EBS, `0` secrets across all 3 Git repos via Trivy `0.77.0`)
- [x] Tuned monitoring resource requests, limits, and retention for 8 GiB RAM (`prometheus` `5d`/`3GB`/`768Mi`, `loki` `72h` compactor/`384Mi`, `alloy` `256Mi`, explicit limits on `operator`, `kube-state-metrics`, `node-exporter`, Grafana sidecars -> live RAM **`3.42 / 7.59 GiB` (`45%`), `0 GiB` swap**)
- [x] Built & deployed **Centralized Control Center** (`dashboard/server.py`, `devops-dashboard.service`, loopback-only `127.0.0.1:8888`) + Grafana **`DevOps Platform Overview`** dashboard (`uid: devops-platform-overview`)
- [x] Created and live-verified **`scripts/open-lab.ps1`** (single encrypted SSH tunnel for all 7 interfaces, all `HTTP 200`), verified **`stop-lab.ps1` -> `start-lab.ps1`** EC2 public IP rotation (`13.61.141.73` -> `51.20.67.231`), and created **[`DEMO_GUIDE.md`](DEMO_GUIDE.md)**
- [x] Captured live verification screenshots (`docs/evidence/01`–`05*.png`) & JSON telemetry snapshot (`docs/evidence/live-control-center-status.json`), updated [`FINAL_ACCEPTANCE_REPORT.md`](FINAL_ACCEPTANCE_REPORT.md), and stopped EC2 via `scripts/stop-lab.ps1` to preserve AWS Free Plan credits

## Final Phase: Reproducibility, Automation & Security Hardening (Audit Closure)
- [x] **Task 1 (100% Version Control Coverage)**: Moved `dashboard/`, `scripts/`, `docs/` (including sanitized `docs/evidence/`), `local-vm/`, and all root guides/reports into `devops-infrastructure/` and moved `promote.sh`/`rollback.sh` into `devops-gitops/scripts/`; updated all relative paths; verified all 3 repos clean & synced with `0` secrets
- [x] **Task 2 (Post-Bootstrap Automation)**: Created zero-secret JCasC (`scripts/jcasc/jenkins.yaml`), idempotent `scripts/post-bootstrap.sh`, and local orchestrator `scripts/configure-lab.ps1` automating all 8 former manual steps
- [x] **Task 3 (Terraform State Protection)**: Removed stale `tfplan`, restricted NTFS ACLs strictly to the local user (`icacls`), created DPAPI-encrypted off-repo backup (`scripts/backup-tfstate.ps1` -> `46.5 KB` encrypted `.dpapi` backup), verified `.gitignore` coverage, evaluated Terraform `1.10.5` native S3 locking (`use_lockfile = true`, `< $0.01/mo` Free Plan credits), and documented recovery + `terraform import` in [`docs/STATE_RECOVERY.md`](docs/STATE_RECOVERY.md) & [`backend.tf.example`](backend.tf.example) *(S3 bucket creation held pending explicit approval)*
- [x] **Task 4 (Infrastructure Cleanup)**: Changed default `instance_type` to `m7i-flex.large` (`eu-north-1`), disabled direct admin/ingress ports (`8080`, `30443`, `80`, `443`) by default in `variables.tf`/`security.tf`, added `lifecycle { ignore_changes = [ami, associate_public_ip_address, user_data] }` preventing accidental EC2 replacement while stopped, and verified `terraform plan` = **`0 to add, 0 to change, 4 to destroy`** *(held pending explicit approval)*
- [x] **Task 5 (Production Approval Enforcement)**: Deployed & live-verified Argo CD RBAC (`devops-gitops/argocd/argocd-rbac-cm.yaml` + project roles): `role:ci-observer` denied sync (`No`), `role:dev-deployer` allowed DEV/QA (`Yes`) and explicitly denied PRD (`No`), `role:prd-approver` allowed PRD (`Yes`); verified Jenkins has neither `kubectl` nor Argo CD credentials
- [x] **Task 6 (Trigger Reliability – Live Controlled Git Push Test)**: Enabled declarative `triggers { pollSCM('H/5 * * * *') }` in `devops-app/Jenkinsfile` and pushed commit `7ccefcb` without clicking Build Now -> Jenkins `H/5` SCM polling automatically launched **Build `#4`** (`SUCCESS` in `57.0s`, digest `sha256:827c48a2a483...`), auto-committed `636b430` to `devops-gitops/overlays/dev` only, and Argo CD automatically deployed **DEV** (`1.0.4-7ccefcb`) while **QA** and **PRD** remained untouched on `1.0.3-077fca1`
- [x] **Task 7 (Clean-Room Reproducibility Guide)**: Authored [`CLEAN_ROOM_DEPLOYMENT.md`](CLEAN_ROOM_DEPLOYMENT.md) covering all 11 end-to-end steps from a blank workspace and the 3 GitHub repositories
