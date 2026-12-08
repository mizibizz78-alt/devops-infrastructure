# Architectural Decisions & Implementation Log (`IMPLEMENTATION.md`)

## 1. Environment & Workspace Discovery (2026-12-08)

### Local Machine (Windows 11 / PowerShell 5.1)
| Tool | Status | Version / Path |
|---|---|---|
| Git | Installed | `2.50.0.windows.1` |
| Docker CLI | Installed (daemon stopped at discovery) | `29.2.0` |
| Python (`py` / `python`) | Installed | `3.14.0` (`pip 25.3`, `venv` available) |
| Node.js / npm | Installed | `v20.14.0` / `npm 9.9.4` |
| kubectl (with Kustomize) | Installed | `v1.34.1` (Kustomize `v5.7.1`) |
| OpenSSH (`ssh`, `ssh-keygen`) | Installed | Windows OpenSSH |
| Winget | Installed | Available for local CLI setup via `scripts/setup.ps1` |
| Terraform | Not installed | Automated installation included in `scripts/setup.ps1` |
| AWS CLI | Not installed | Automated installation included in `scripts/setup.ps1` |
| Helm / Trivy / Newman | Not installed globally | Installed in CI/EC2 bootstrap & `scripts/setup.ps1` |
| AWS credentials (`~/.aws`) | Not configured | Requires user configuration prior to `terraform plan`/`apply` |

### Course Reference Repositories Reviewed
1. **`elevy99927-demos/hello-newapp`**:
   - Flask + `prometheus_client` application serving HTML counters & App Info on `/` and Prometheus metrics on `/metrics` (port `8000`).
   - Defines 10 Prometheus metric instruments (Counter, Gauge, Summary, Histogram, Info, Enum, labeled Counter, Histogram with exemplars, Custom Collector `DatabaseCollector`, Gauge callback) plus a daemon thread `simulate_traffic()`.
   - Includes a starter `grafana-dashboard.json` tailored to these metrics.
   - Original `Dockerfile` used `alpine:3.19` as root with unpinned packages and unnecessary build tools (`git`, `unzip`, `jq`, `openssl`).
2. **`elevy99927-demos/gitops`**:
   - Uses a shared class repository structure (`systems/<department>/<env>/<user>.yaml`) with Argo CD `ApplicationSet`s.
   - **Decision**: Per project instructions ("Do not modify the central course repository without explicit authorization" and Section 9), we implement an independent `devops-gitops` repository using **Kustomize** (`base/` + `overlays/{dev,qa,prd}`) and dedicated Argo CD `AppProject` + per-environment `Application` manifests.
3. **`elevy99927/Jenkins-k8s` (`Part4-CICD/04-Jenkins/01-install`)**:
   - Documents installing Jenkins on Kubernetes with Helm (`jenkinsci/jenkins`) and exposing port `8080` / `50000`.
   - **Decision**: Per Section 3 ("Install a Java version compatible with Jenkins. Install Jenkins. Install Kubernetes using k3s. ... Configure services to start automatically after reboot."), the EC2 bootstrap script installs Jenkins LTS natively as a hardened `systemd` service on Ubuntu 24.04 with OpenJDK 21, while keeping Jenkins strictly isolated from Kubernetes credentials (Jenkins never runs `kubectl apply` or `helm upgrade`; it only updates the GitOps repo). We also document the Helm-on-k3s alternative and Docker socket security considerations.

---

## 2. Pinned & Compatible Tool Versions

| Component | Version / Constraint | Rationale |
|---|---|---|
| Ubuntu Server AMI | `24.04 LTS` (Noble Numbat) | Latest Canonical LTS supported through 2029 |
| Terraform | `>= 1.9.0, < 2.0.0` | Modern HCL, `import`/`check` support, native validation |
| Terraform AWS Provider | `~> 5.80` | Current stable AWS provider supporting gp3, IMDSv2 |
| EC2 Instance Type | `t3.large` (default, configurable) | 2 vCPU / 8 GiB RAM fits Jenkins + Docker + k3s + Argo CD + Prometheus/Grafana |
| EBS Root Volume | `40 GB gp3`, KMS/AWS-managed encrypted | Fast IOPS baseline (3000 IOPS), encrypted at rest |
| Docker Engine + Buildx | Official Docker CE apt repository | Consistent multi-stage builds & OCI metadata |
| Java Runtime (Jenkins) | OpenJDK 21 LTS (`openjdk-21-jre-headless`) | Officially supported LTS JVM for Jenkins 2.479+ |
| Jenkins | Latest LTS (`debian-stable`) | Long-term stability & security patches |
| Kubernetes | `k3s` (`v1.31.4+k3s1`, configurable) | Low memory overhead single-node K8s with built-in CoreDNS & local-path storage |
| Helm | `v3.16.4` | Compatible with K8s 1.31 & kube-prometheus-stack |
| Argo CD | `v2.13.3` | Stable GitOps controller with Kustomize v5 support |
| Trivy | Official Aqua Security apt repo | Filesystem + container image vulnerability & secret scanning |
| Python (App & Container) | `python:3.12-slim` (Docker) / `3.12+` | Lightweight Debian-based image, zero musl wheel compilation issues |
| Flask / prometheus-client / Gunicorn | `Flask==3.1.0`, `prometheus-client==0.21.1`, `gunicorn==23.0.0` | Pinned dependencies for reproducible builds |
| Node.js / Newman | Node.js `20.x` LTS, `newman`, `newman-reporter-htmlextra` | Stable API test execution in Jenkins |
| Monitoring Helm Charts | `kube-prometheus-stack` `67.x`, `loki` `6.x` (SingleBinary), `promtail` `6.x` | Proven compatibility with k3s and Grafana dashboards |

---

## 3. Key Architectural Decisions

### ADR-001: Three Separate Git Repositories
- `devops-infrastructure`: Terraform IaC + EC2 bootstrap script.
- `devops-app`: Application source, unit tests, Postman collection, Dockerfile, declarative Jenkinsfile.
- `devops-gitops`: Kustomize manifests (`base/`, `overlays/{dev,qa,prd}`), Argo CD manifests (`argocd/`), and monitoring Helm values (`monitoring/`).
- **Why**: Enforces separation of concerns between cloud provisioning, application CI, and declarative CD state (GitOps).

### ADR-002: Single-Process Multi-Threaded WSGI (`gunicorn --workers 1 --threads 4`)
- `hello-newapp` uses `prometheus_client`'s default in-process `REGISTRY` and a background `simulate_traffic()` thread.
- Running multiple Gunicorn worker processes without `PROMETHEUS_MULTIPROC_DIR` causes inconsistent `/metrics` scrapes and duplicate traffic threads.
- **Decision**: Run `gunicorn --workers 1 --threads 4 --bind 0.0.0.0:8000 app:app`, and initialize the background traffic thread cleanly once (controlled by `ENABLE_TRAFFIC_SIMULATION=true`, disabled during unit tests).

### ADR-003: Strict CI/CD Boundary (Jenkins Never Touches Kubernetes)
- Jenkins has **no `kubeconfig`** and **no cluster credentials**.
- Jenkins builds, scans, tests, pushes an immutable Docker image, extracts its `sha256` digest, updates `devops-gitops/overlays/dev/kustomization.yaml` with the image digest (`newTag` + `digest`), commits with the app commit SHA, and pushes with retry/rebase handling for concurrent builds.
- Argo CD reconciles the GitOps repo to Kubernetes (`dev` auto-sync + self-heal + prune; `qa` auto-sync upon promotion commit; `prd` manual sync approval OR PR-gated auto-sync — we configure `prd` with `manual` sync in Argo CD + Git promotion approval for defense-in-depth).

### ADR-004: Build Once, Deploy Many (Immutable Digests)
- Every build tags the image with the short Git commit SHA (`<dockerhub-user>/<appname>:<short-sha>`), pushes it to Docker Hub, and resolves the immutable registry digest (`sha256:...`).
- Promotions from `dev` -> `qa` -> `prd` (`scripts/promote.sh`) copy the exact `newTag` and `digest` from the source overlay's `kustomization.yaml` to the target overlay without rebuilding the container image.
- Rollbacks (`scripts/rollback.sh`) use `git revert` on `devops-gitops` so audit history is preserved and Argo CD automatically reconciles back to the prior state.

### ADR-005: Security & Single-EC2 Architectural Limitations
- **Inbound Restrictions**: AWS Security Group locks SSH (22), Jenkins (8080), Argo CD (30443/port-forward), and app NodePorts (30080-30082) strictly to `var.allowed_cidr` (the user's public `/32` IP). SSH tunneling is recommended as the primary administrative access method.
- **No Secrets in Git or User Data**: `terraform.tfvars`, `*.tfstate`, `*.pem`, `.env` are gitignored. User Data never embeds AWS keys, GitHub tokens, or Docker Hub passwords.
- **Single-EC2 HA Limitation**: Although `prd` runs `replicas: 2` with `RollingUpdate` (`maxUnavailable: 0`, `maxSurge: 1`) for zero-downtime application rollouts and pod-level resiliency, running all pods on a single EC2 node does **not** provide infrastructure-level High Availability (AZ failure or EC2 host failure affects all replicas). Production enterprise workloads require multi-AZ managed Kubernetes (e.g., Amazon EKS) across multiple worker nodes.
- **Docker Socket on Jenkins**: Adding `jenkins` to the `docker` group grants root-equivalent access on the build host. This risk is explicitly documented alongside mitigations (dedicated build-only host, short-lived ephemeral agents, rootless Docker/Kaniko/BuildKit alternatives).
