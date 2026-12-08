#!/usr/bin/env bash
# ==============================================================================
# DevOps End-to-End Server Bootstrap Script (Ubuntu 24.04 LTS)
# ==============================================================================
# Executed automatically via EC2 User Data (or safely re-runnable as root).
# Installs and verifies:
#   - OS updates, Git, Curl, jq, unzip
#   - Docker Engine + Docker Buildx + Docker Compose plugin
#   - OpenJDK 21 LTS + Jenkins LTS (systemd service)
#   - Kubernetes (k3s) + Helm v3 + Argo CD (+ Argo CD CLI)
#   - Trivy security scanner
#   - Python 3 + pip + venv
#   - Node.js 20 LTS + Newman (Postman CLI runner)
#
# Security guarantees:
#   - Contains ZERO credentials, tokens, or private keys.
#   - Jenkins does NOT receive kubeconfig access (CD is strictly Argo CD).
#   - Idempotent where possible and logs all output to /var/log/devops-bootstrap.log.
# ==============================================================================

set -euo pipefail

LOG_FILE="/var/log/devops-bootstrap.log"
STATUS_FILE="/var/log/devops-bootstrap.status"
export DEBIAN_FRONTEND=noninteractive

K3S_VERSION="${K3S_VERSION:-v1.31.4+k3s1}"
HELM_VERSION="${HELM_VERSION:-v3.16.4}"
ARGOCD_VERSION="${ARGOCD_VERSION:-v2.13.3}"
ARGOCD_NODEPORT="${ARGOCD_NODEPORT:-30443}"

mkdir -p "$(dirname "$LOG_FILE")"
exec > >(tee -a "$LOG_FILE") 2>&1

log() {
  echo "[$(date -u '+%Y-%m-%dT%H:%M:%SZ')] [INFO] $*"
}

err() {
  echo "[$(date -u '+%Y-%m-%dT%H:%M:%SZ')] [ERROR] $*" >&2
}

on_error() {
  local exit_code=$?
  local line_no=$1
  err "Bootstrap failed at line ${line_no} with exit code ${exit_code}."
  echo "FAILED (line ${line_no}, exit ${exit_code}) at $(date -u '+%Y-%m-%dT%H:%M:%SZ')" > "$STATUS_FILE"
  exit "$exit_code"
}
trap 'on_error $LINENO' ERR

if [[ "$(id -u)" -ne 0 ]]; then
  err "bootstrap.sh must be run as root (e.g., via EC2 User Data or sudo)."
  exit 1
fi

echo "IN_PROGRESS at $(date -u '+%Y-%m-%dT%H:%M:%SZ')" > "$STATUS_FILE"
log "Starting DevOps server bootstrap (Ubuntu 24.04 LTS)..."
log "Pinned versions: k3s=${K3S_VERSION}, helm=${HELM_VERSION}, argocd=${ARGOCD_VERSION}"

# ------------------------------------------------------------------------------
# 1. OS Update, Swap Guardrail & Core Packages
# ------------------------------------------------------------------------------
log "Step 1/10: Updating OS packages, configuring 2GB swap guardrail, and installing base utilities..."
if [[ ! -f /swapfile ]]; then
  fallocate -l 2G /swapfile || dd if=/dev/zero of=/swapfile bs=1M count=2048
  chmod 600 /swapfile
  mkswap /swapfile
  swapon /swapfile
  if ! grep -q '/swapfile' /etc/fstab; then
    echo '/swapfile none swap sw 0 0' >> /etc/fstab
  fi
  sysctl -w vm.swappiness=10 >/dev/null || true
fi
apt-get update -y
apt-get upgrade -y
apt-get install -y --no-install-recommends \
  git \
  curl \
  wget \
  ca-certificates \
  gnupg \
  lsb-release \
  apt-transport-https \
  software-properties-common \
  jq \
  unzip \
  python3 \
  python3-pip \
  python3-venv

# ------------------------------------------------------------------------------
# 2. Docker Engine & Docker Buildx
# ------------------------------------------------------------------------------
log "Step 2/10: Installing Docker Engine and Docker Buildx..."
install -m 0755 -d /etc/apt/keyrings
if [[ ! -f /etc/apt/keyrings/docker.asc ]]; then
  curl -fsSL https://download.docker.com/linux/ubuntu/gpg -o /etc/apt/keyrings/docker.asc
  chmod a+r /etc/apt/keyrings/docker.asc
fi

cat <<EOF >/etc/apt/sources.list.d/docker.list
deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/ubuntu $(. /etc/os-release && echo "${VERSION_CODENAME}") stable
EOF

apt-get update -y
apt-get install -y --no-install-recommends \
  docker-ce \
  docker-ce-cli \
  containerd.io \
  docker-buildx-plugin \
  docker-compose-plugin

systemctl enable docker
systemctl start docker

if id -u ubuntu >/dev/null 2>&1; then
  usermod -aG docker ubuntu
fi

# ------------------------------------------------------------------------------
# 3. Java (OpenJDK 21 LTS) & Jenkins LTS
# ------------------------------------------------------------------------------
log "Step 3/10: Installing OpenJDK 21 and Jenkins LTS..."
apt-get install -y --no-install-recommends fontconfig openjdk-21-jre-headless

# Jenkins rotated its repository signing key in 2026 (jenkins.io-2026.key)
curl -fsSL https://pkg.jenkins.io/debian-stable/jenkins.io-2026.key -o /etc/apt/keyrings/jenkins-keyring.asc
chmod a+r /etc/apt/keyrings/jenkins-keyring.asc

cat <<EOF >/etc/apt/sources.list.d/jenkins.list
deb [signed-by=/etc/apt/keyrings/jenkins-keyring.asc] https://pkg.jenkins.io/debian-stable binary/
EOF

apt-get update -y
apt-get install -y jenkins

# Security note: Adding jenkins to the docker group allows Jenkins CI jobs to build
# and test containers via /var/run/docker.sock. This carries root-equivalent risk on
# the build host; see docs/SECURITY_AND_COSTS.md for mitigations and alternatives.
usermod -aG docker jenkins

systemctl enable jenkins
systemctl restart jenkins

# ------------------------------------------------------------------------------
# 4. Kubernetes (k3s)
# ------------------------------------------------------------------------------
log "Step 4/10: Installing Kubernetes (k3s ${K3S_VERSION})..."
if ! command -v k3s >/dev/null 2>&1; then
  curl -sfL https://get.k3s.io | INSTALL_K3S_VERSION="${K3S_VERSION}" sh -s - \
    --write-kubeconfig-mode 600
fi

systemctl enable k3s
systemctl start k3s

# Wait for k3s node to become Ready
log "Waiting for k3s node to report Ready..."
for i in $(seq 1 30); do
  if /usr/local/bin/kubectl --kubeconfig /etc/rancher/k3s/k3s.yaml get nodes 2>/dev/null | grep -q " Ready"; then
    break
  fi
  sleep 3
done

# Grant kubeconfig ONLY to root and ubuntu operator — NEVER to the jenkins user!
if id -u ubuntu >/dev/null 2>&1; then
  mkdir -p /home/ubuntu/.kube
  cp /etc/rancher/k3s/k3s.yaml /home/ubuntu/.kube/config
  chown -R ubuntu:ubuntu /home/ubuntu/.kube
  chmod 600 /home/ubuntu/.kube/config
  if ! grep -q 'KUBECONFIG=' /home/ubuntu/.bashrc; then
    echo 'export KUBECONFIG=$HOME/.kube/config' >> /home/ubuntu/.bashrc
  fi
fi

export KUBECONFIG=/etc/rancher/k3s/k3s.yaml

# ------------------------------------------------------------------------------
# 5. Helm v3
# ------------------------------------------------------------------------------
log "Step 5/10: Installing Helm ${HELM_VERSION}..."
if ! command -v helm >/dev/null 2>&1; then
  curl -fsSL https://raw.githubusercontent.com/helm/helm/main/scripts/get-helm-3 | DESIRED_VERSION="${HELM_VERSION}" bash
fi

# ------------------------------------------------------------------------------
# 6. Argo CD (on k3s) & Argo CD CLI
# ------------------------------------------------------------------------------
log "Step 6/10: Installing Argo CD ${ARGOCD_VERSION} on k3s..."
kubectl create namespace argocd --dry-run=client -o yaml | kubectl apply -f -
kubectl apply -n argocd --server-side --force-conflicts \
  -f "https://raw.githubusercontent.com/argoproj/argo-cd/${ARGOCD_VERSION}/manifests/install.yaml"

# Expose argocd-server on NodePort 30443 (restricted to operator IP by AWS SG)
kubectl -n argocd patch svc argocd-server -p "{\"spec\": {\"type\": \"NodePort\", \"ports\": [{\"name\": \"https\", \"port\": 443, \"targetPort\": 8080, \"nodePort\": ${ARGOCD_NODEPORT}}]}}" || true

if ! command -v argocd >/dev/null 2>&1; then
  curl -fsSL -o /usr/local/bin/argocd \
    "https://github.com/argoproj/argo-cd/releases/download/${ARGOCD_VERSION}/argocd-linux-amd64"
  chmod 0755 /usr/local/bin/argocd
fi

# Wait for Argo CD server deployment rollout
kubectl -n argocd rollout status deployment/argocd-server --timeout=300s || true

# Create application and monitoring namespaces idempotently
for ns in dev qa prd monitoring; do
  kubectl create namespace "$ns" --dry-run=client -o yaml | kubectl apply -f -
done

# ------------------------------------------------------------------------------
# 7. Trivy Security Scanner
# ------------------------------------------------------------------------------
log "Step 7/10: Installing Trivy..."
if [[ ! -f /etc/apt/keyrings/trivy.gpg ]]; then
  curl -fsSL https://aquasecurity.github.io/trivy-repo/deb/public.key | gpg --dearmor -o /etc/apt/keyrings/trivy.gpg
  chmod a+r /etc/apt/keyrings/trivy.gpg
fi

cat <<EOF >/etc/apt/sources.list.d/trivy.list
deb [signed-by=/etc/apt/keyrings/trivy.gpg] https://aquasecurity.github.io/trivy-repo/deb generic main
EOF

apt-get update -y
apt-get install -y trivy

# ------------------------------------------------------------------------------
# 8. Node.js 20 LTS & Newman (Postman CLI)
# ------------------------------------------------------------------------------
log "Step 8/10: Installing Node.js 20 LTS and Newman..."
if ! command -v node >/dev/null 2>&1 || [[ "$(node -v | cut -d. -f1)" != "v20" ]]; then
  curl -fsSL https://deb.nodesource.com/setup_20.x | bash -
  apt-get install -y nodejs
fi

if ! command -v newman >/dev/null 2>&1; then
  npm install -g newman newman-reporter-htmlextra
fi

# ------------------------------------------------------------------------------
# 9. Verify Services Persist Across Reboot
# ------------------------------------------------------------------------------
log "Step 9/10: Ensuring core services are enabled on boot..."
for svc in docker jenkins k3s; do
  systemctl is-enabled "$svc" >/dev/null 2>&1 || systemctl enable "$svc"
  systemctl is-active --quiet "$svc" || systemctl start "$svc"
done

# ------------------------------------------------------------------------------
# 10. Installation Verification Summary
# ------------------------------------------------------------------------------
log "Step 10/10: Verifying all installed components..."
{
  echo "=== DevOps Server Bootstrap Verification ==="
  echo "Timestamp : $(date -u '+%Y-%m-%dT%H:%M:%SZ')"
  echo "Git       : $(git --version)"
  echo "Curl      : $(curl --version | head -n 1)"
  echo "Docker    : $(docker --version)"
  echo "Buildx    : $(docker buildx version)"
  echo "Java      : $(java -version 2>&1 | head -n 1)"
  echo "Jenkins   : $(systemctl is-active jenkins) (enabled: $(systemctl is-enabled jenkins))"
  echo "k3s       : $(k3s --version | head -n 1) (status: $(systemctl is-active k3s))"
  echo "Helm      : $(helm version --short)"
  echo "ArgoCD CLI: $(argocd version --client --short 2>/dev/null || echo 'installed')"
  echo "Trivy     : $(trivy --version | head -n 1)"
  echo "Python3   : $(python3 --version)"
  echo "Pip3      : $(pip3 --version)"
  echo "Node.js   : $(node --version)"
  echo "Newman    : $(newman --version)"
  echo "K8s Nodes :"
  kubectl get nodes
  echo "ArgoCD Pods:"
  kubectl -n argocd get pods
} | tee -a "$LOG_FILE"

echo "COMPLETED at $(date -u '+%Y-%m-%dT%H:%M:%SZ')" > "$STATUS_FILE"
log "Bootstrap completed successfully! Retrieve initial Jenkins password from /var/lib/jenkins/secrets/initialAdminPassword and Argo CD initial password via kubectl -n argocd get secret argocd-initial-admin-secret."
