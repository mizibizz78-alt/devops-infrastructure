# Optional Local Ubuntu 24.04 VM & Local k3s Deployment

This directory provides **zero-cost local deployment options** when AWS is unavailable, while preserving the original AWS Terraform implementation in [`devops-infrastructure/`](../devops-infrastructure/) completely untouched.

## Option A: Local Ubuntu 24.04 VM (Reuses `devops-infrastructure/scripts/bootstrap.sh` Verbatim)

> **Host Requirement**: At least **20 GB free disk** and **6–8 GB free RAM** (for a full 40 GB virtual disk + Ubuntu 24.04 VM).

### Using Canonical Multipass (Recommended on Windows / macOS / Linux)
```powershell
# Install Multipass (Windows): winget install Canonical.Multipass
multipass launch 24.04 --name devops-e2e --cpus 2 --memory 6G --disk 25G
multipass transfer ..\devops-infrastructure\scripts\bootstrap.sh devops-e2e:/tmp/bootstrap.sh
multipass exec devops-e2e -- sudo bash /tmp/bootstrap.sh
multipass info devops-e2e
```

### Using Vagrant + VirtualBox
```powershell
cd local-vm
vagrant up
vagrant ssh
```

## Option B: Lightweight Local `k3s` (`k3d`) + Jenkins Stack (Runs on Docker Desktop, <3 GB Disk)

Ideal when host disk space is tight (<15 GB free). Runs the exact same pinned component versions:
- **Kubernetes**: Rancher **k3s** (`v1.31.4-k3s1`) via `k3d`
- **Continuous Deployment**: **Argo CD** `v2.13.3` reconciling `mizibizz78-alt/devops-gitops`
- **Continuous Integration**: **Jenkins LTS** (Docker container with Docker CLI, Trivy, Python 3, Node.js 20, Newman, **no kubeconfig**)
- **Observability**: **Prometheus + Grafana + Alertmanager + Loki + Grafana Alloy** via Helm

See [`local-k3s/setup-local-stack.ps1`](local-k3s/setup-local-stack.ps1) and [`local-k3s/Dockerfile.jenkins`](local-k3s/Dockerfile.jenkins).
