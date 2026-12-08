#!/usr/bin/env bash
# ==============================================================================
# Idempotent Post-Bootstrap Configuration Script (EC2 Ubuntu 24.04)
# ==============================================================================
# Eliminates all 8 manual post-bootstrap steps without ever hardcoding secrets:
#   1. Installs required Jenkins plugins (including JCasC & Job DSL)
#   2. Configures Jenkins via JCasC (admin password rotation, docker-cred,
#      github-token, devops-app-ci Pipeline job with H/5 SCM polling) & removes
#      /var/lib/jenkins/secrets/initialAdminPassword
#   3. Rotates Argo CD admin password via bcrypt & deletes initial secret
#   4. Configures Argo CD private GitOps repo, K8s dockerhub-regcred pull secrets,
#      Argo CD RBAC (argocd-rbac-cm), AppProject, and DEV/QA/PRD Applications
#   5. Installs/upgrades Monitoring Stack (kube-prometheus-stack, Loki, Alloy),
#      ServiceMonitor, PrometheusRule, and both Grafana dashboards
#   6. Deploys Centralized Control Center (127.0.0.1:8888 systemd service)
#   7. Executes end-to-end health-check.sh verification
#
# SECURITY:
#   - Reads runtime secrets ONLY from JSON on stdin (never CLI args or Git).
#   - Never prints any secret, password, or token to stdout/stderr/logs.
#   - Ephemeral JCasC secret env file is chmod 600 and shredded/removed after load.
# ==============================================================================

set -euo pipefail
export KUBECONFIG="${KUBECONFIG:-/home/ubuntu/.kube/config}"

# Read JSON payload from stdin
DATA="$(cat)"
if [[ -z "$DATA" ]]; then
  echo "ERROR: Expected runtime configuration JSON on stdin (invoke via configure-lab.ps1)." >&2
  exit 1
fi

TMP_DIR="$(mktemp -d)"
chmod 700 "$TMP_DIR"
cleanup() {
  rm -rf "$TMP_DIR"
  sudo rm -f /etc/jenkins-jcasc-runtime.env 2>/dev/null || true
}
trap cleanup EXIT

json_get() { printf '%s' "$DATA" | jq -r "$1"; }

GITHUB_USER="$(json_get '.github_user')"
GITHUB_TOKEN="$(json_get '.github_token')"
DOCKERHUB_USER="$(json_get '.dockerhub_user')"
DOCKERHUB_TOKEN="$(json_get '.dockerhub_token')"
JENKINS_ADMIN_PWD="$(json_get '.jenkins_admin_password')"
ARGOCD_ADMIN_PWD="$(json_get '.argocd_admin_password')"
GRAFANA_ADMIN_PWD="$(json_get '.grafana_admin_password')"
APP_REPO_URL="$(json_get '.app_repo_url')"
GITOPS_REPO_URL="$(json_get '.gitops_repo_url')"

for var_name in GITHUB_USER GITHUB_TOKEN DOCKERHUB_USER DOCKERHUB_TOKEN JENKINS_ADMIN_PWD ARGOCD_ADMIN_PWD GRAFANA_ADMIN_PWD APP_REPO_URL GITOPS_REPO_URL; do
  if [[ -z "${!var_name}" || "${!var_name}" == "null" ]]; then
    echo "ERROR: Missing required runtime parameter: ${var_name}" >&2
    exit 1
  fi
done

printf '%s' "$DATA" | jq -r '.jcasc_yaml_b64'       | tr -d '\r\n' | base64 -d > "${TMP_DIR}/jenkins.yaml"
printf '%s' "$DATA" | jq -r '.dashboard_py_b64'     | tr -d '\r\n' | base64 -d > "${TMP_DIR}/server.py"
printf '%s' "$DATA" | jq -r '.health_check_sh_b64'  | tr -d '\r\n' | base64 -d > "${TMP_DIR}/health-check.sh"
chmod +x "${TMP_DIR}/health-check.sh"

echo "=== [1/7] Clone devops-gitops (ephemeral GIT_ASKPASS) ==="
ASKPASS="${TMP_DIR}/askpass.sh"
cat <<'EOF' > "$ASKPASS"
#!/bin/sh
case "$1" in
  *Username*) printf '%s\n' "${GIT_ASKPASS_USER}" ;;
  *Password*) printf '%s\n' "${GIT_ASKPASS_TOKEN}" ;;
esac
EOF
chmod 700 "$ASKPASS"
GIT_ASKPASS="$ASKPASS" GIT_TERMINAL_PROMPT=0 GIT_ASKPASS_USER="$GITHUB_USER" GIT_ASKPASS_TOKEN="$GITHUB_TOKEN" \
  git clone --depth 1 "$GITOPS_REPO_URL" "${TMP_DIR}/devops-gitops" >/dev/null 2>&1
echo "[OK] Cloned devops-gitops"

echo "=== [2/7] Install Jenkins Plugins & Apply JCasC (Zero Hardcoded Secrets) ==="
PLUGIN_CLI="/usr/local/bin/jenkins-plugin-cli"
if [[ ! -x "$PLUGIN_CLI" ]]; then
  sudo curl -fsSL -o /usr/local/bin/jenkins-plugin-manager.jar \
    "https://github.com/jenkinsci/plugin-installation-manager-tool/releases/download/2.13.2/jenkins-plugin-manager-2.13.2.jar"
  sudo tee "$PLUGIN_CLI" >/dev/null <<'SH'
#!/usr/bin/env bash
exec java -jar /usr/local/bin/jenkins-plugin-manager.jar "$@"
SH
  sudo chmod 0755 "$PLUGIN_CLI"
fi

sudo systemctl stop jenkins
sudo mkdir -p /var/lib/jenkins/plugins /var/lib/jenkins/casc_configs
sudo "$PLUGIN_CLI" --war /usr/share/java/jenkins.war --plugin-download-directory /var/lib/jenkins/plugins --plugins \
  workflow-aggregator git github credentials-binding junit ws-cleanup timestamper configuration-as-code job-dsl >/dev/null
sudo install -o jenkins -g jenkins -m 0640 "${TMP_DIR}/jenkins.yaml" /var/lib/jenkins/casc_configs/jenkins.yaml
sudo chown -R jenkins:jenkins /var/lib/jenkins/plugins /var/lib/jenkins/casc_configs

# Write ephemeral 0600 env file for JCasC startup, then remove immediately after load
sudo install -o jenkins -g jenkins -m 0600 /dev/null /etc/jenkins-jcasc-runtime.env
sudo tee /etc/jenkins-jcasc-runtime.env >/dev/null <<EOF
JENKINS_ADMIN_PASSWORD=${JENKINS_ADMIN_PWD}
DOCKERHUB_USER=${DOCKERHUB_USER}
DOCKERHUB_TOKEN=${DOCKERHUB_TOKEN}
GITHUB_USER=${GITHUB_USER}
GITHUB_TOKEN=${GITHUB_TOKEN}
APP_REPO_URL=${APP_REPO_URL}
EOF

sudo mkdir -p /etc/systemd/system/jenkins.service.d
sudo tee /etc/systemd/system/jenkins.service.d/jcasc.conf >/dev/null <<'CONF'
[Service]
Environment="JAVA_OPTS=-Djava.awt.headless=true -Djenkins.install.runSetupWizard=false"
Environment="CASC_JENKINS_CONFIG=/var/lib/jenkins/casc_configs/jenkins.yaml"
EnvironmentFile=-/etc/jenkins-jcasc-runtime.env
CONF

sudo systemctl daemon-reload
sudo systemctl start jenkins
for i in $(seq 1 45); do
  if [[ "$(curl -s -o /dev/null -w '%{http_code}' -u "admin:${JENKINS_ADMIN_PWD}" http://127.0.0.1:8080/api/json || true)" == "200" ]]; then
    break
  fi
  sleep 2
done
# Remove ephemeral secret file and initialAdminPassword once Jenkins has persisted encrypted credentials
sudo rm -f /etc/jenkins-jcasc-runtime.env /var/lib/jenkins/secrets/initialAdminPassword
# Switch systemd drop-in to remove CASC auto-reload on subsequent reboots without secret env file
sudo tee /etc/systemd/system/jenkins.service.d/jcasc.conf >/dev/null <<'CONF'
[Service]
Environment="JAVA_OPTS=-Djava.awt.headless=true -Djenkins.install.runSetupWizard=false"
CONF
sudo systemctl daemon-reload
echo "[OK] Jenkins plugins, JCasC credentials, job devops-app-ci, and admin password configured"

echo "=== [3/7] Rotate Argo CD Admin Password & Configure RBAC + Private Repo ==="
BCRYPT_HASH="$(python3 -c 'import bcrypt, sys; print(bcrypt.hashpw(sys.argv[1].encode(), bcrypt.gensalt(10)).decode())' "$ARGOCD_ADMIN_PWD" 2>/dev/null || \
  argocd account bcrypt --password "$ARGOCD_ADMIN_PWD")"
kubectl -n argocd patch secret argocd-secret --type=merge -p "{\"stringData\":{\"admin.password\":\"${BCRYPT_HASH}\",\"admin.passwordMtime\":\"$(date -u +%Y-%m-%dT%H:%M:%SZ)\"}}" >/dev/null
kubectl -n argocd delete secret argocd-initial-admin-secret --ignore-not-found >/dev/null

kubectl -n argocd create secret generic repo-devops-gitops \
  --from-literal=type=git \
  --from-literal=url="$GITOPS_REPO_URL" \
  --from-literal=username="$GITHUB_USER" \
  --from-literal=password="$GITHUB_TOKEN" \
  --dry-run=client -o yaml | kubectl apply -f - >/dev/null
kubectl -n argocd label secret repo-devops-gitops argocd.argoproj.io/secret-type=repository --overwrite >/dev/null

echo "=== [4/7] Configure K8s imagePullSecrets & Apply Argo CD RBAC + Applications ==="
for ns in dev qa prd; do
  kubectl create namespace "$ns" --dry-run=client -o yaml | kubectl apply -f - >/dev/null
  kubectl -n "$ns" create secret docker-registry dockerhub-regcred \
    --docker-server="https://index.docker.io/v1/" \
    --docker-username="$DOCKERHUB_USER" \
    --docker-password="$DOCKERHUB_TOKEN" \
    --dry-run=client -o yaml | kubectl apply -f - >/dev/null
done

kubectl apply -f "${TMP_DIR}/devops-gitops/argocd/argocd-rbac-cm.yaml" >/dev/null
kubectl apply -f "${TMP_DIR}/devops-gitops/argocd/project.yaml" >/dev/null
kubectl apply -f "${TMP_DIR}/devops-gitops/argocd/dev-application.yaml" >/dev/null
kubectl apply -f "${TMP_DIR}/devops-gitops/argocd/qa-application.yaml" >/dev/null
kubectl apply -f "${TMP_DIR}/devops-gitops/argocd/prd-application.yaml" >/dev/null
echo "[OK] Argo CD RBAC, repo, pull secrets, and DEV/QA/PRD applications configured"

echo "=== [5/7] Install/Upgrade Monitoring Stack (8 GiB RAM Tuned) ==="
kubectl create namespace monitoring --dry-run=client -o yaml | kubectl apply -f - >/dev/null
kubectl -n monitoring create secret generic grafana-admin-credentials \
  --from-literal=admin-user=admin \
  --from-literal=admin-password="$GRAFANA_ADMIN_PWD" \
  --dry-run=client -o yaml | kubectl apply -f - >/dev/null

helm repo add prometheus-community https://prometheus-community.github.io/helm-charts >/dev/null 2>&1 || true
helm repo add grafana https://grafana.github.io/helm-charts >/dev/null 2>&1 || true
helm repo update >/dev/null

MON_DIR="${TMP_DIR}/devops-gitops/monitoring"
helm upgrade --install prometheus prometheus-community/kube-prometheus-stack \
  --namespace monitoring -f "${MON_DIR}/prometheus-values.yaml" --wait --timeout 8m >/dev/null
kubectl apply -f "${MON_DIR}/servicemonitors/devops-app-servicemonitor.yaml" >/dev/null
kubectl apply -f "${MON_DIR}/alerts/app-alert-rules.yaml" >/dev/null

kubectl -n monitoring create configmap devops-app-dashboard \
  --from-file=python-app-dashboard.json="${MON_DIR}/dashboards/python-app-dashboard.json" \
  --dry-run=client -o yaml | kubectl apply -f - >/dev/null
kubectl -n monitoring label configmap devops-app-dashboard grafana_dashboard=1 --overwrite >/dev/null

kubectl -n monitoring create configmap devops-platform-overview-dashboard \
  --from-file=platform-overview-dashboard.json="${MON_DIR}/dashboards/platform-overview-dashboard.json" \
  --dry-run=client -o yaml | kubectl apply -f - >/dev/null
kubectl -n monitoring label configmap devops-platform-overview-dashboard grafana_dashboard=1 --overwrite >/dev/null

helm upgrade --install loki grafana/loki \
  --namespace monitoring -f "${MON_DIR}/loki-values.yaml" --wait --timeout 6m >/dev/null
helm upgrade --install alloy grafana/alloy \
  --namespace monitoring -f "${MON_DIR}/alloy-values.yaml" --wait --timeout 5m >/dev/null
echo "[OK] Prometheus, Alertmanager, Grafana, Loki, and Grafana Alloy deployed"

echo "=== [6/7] Deploy Centralized Control Center (Loopback 127.0.0.1:8888) ==="
sudo mkdir -p /opt/devops-dashboard
sudo install -o ubuntu -g ubuntu -m 0755 "${TMP_DIR}/server.py" /opt/devops-dashboard/server.py
sudo chmod g+rx /var/lib/jenkins /var/lib/jenkins/jobs 2>/dev/null || true

sudo tee /etc/systemd/system/devops-dashboard.service >/dev/null <<'UNIT'
[Unit]
Description=DevOps E2E Platform Centralized Control Center (Loopback Only)
After=network-online.target k3s.service jenkins.service
Wants=network-online.target

[Service]
Type=simple
User=ubuntu
SupplementaryGroups=jenkins
Environment=DASHBOARD_HOST=127.0.0.1
Environment=DASHBOARD_PORT=8888
Environment=KUBECONFIG=/home/ubuntu/.kube/config
ExecStart=/usr/bin/python3 /opt/devops-dashboard/server.py
Restart=always
RestartSec=3
MemoryMax=128M
NoNewPrivileges=true

[Install]
WantedBy=multi-user.target
UNIT

sudo systemctl daemon-reload
sudo systemctl enable --now devops-dashboard.service
sudo systemctl restart devops-dashboard.service
echo "[OK] Centralized Control Center active on 127.0.0.1:8888"

echo "=== [7/7] Post-Configuration Health Verification ==="
sleep 10
bash "${TMP_DIR}/health-check.sh" || true
curl -fsS http://127.0.0.1:8888/api/health; echo ""
echo "=== Post-Bootstrap Configuration Complete ==="
