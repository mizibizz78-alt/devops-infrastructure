#!/usr/bin/env bash
# ==============================================================================
# Infrastructure & Application Health Check Script
# ==============================================================================
# Run directly on the EC2 DevOps server (or pass TARGET_HOST=<ip> remotely for
# HTTP endpoint checks).
# ==============================================================================

set -euo pipefail

TARGET_HOST="${1:-127.0.0.1}"
FAILURES=0

pass() { echo "[PASS] $*"; }
fail() { echo "[FAIL] $*" >&2; FAILURES=$((FAILURES + 1)); }

echo "=== DevOps End-to-End Health Check (host: ${TARGET_HOST}) ==="

# 1. Local systemd services (when executed on the EC2 host)
if [[ "$TARGET_HOST" == "127.0.0.1" || "$TARGET_HOST" == "localhost" ]]; then
  echo "--- Systemd Services ---"
  for svc in docker jenkins k3s; do
    if command -v systemctl >/dev/null 2>&1 && systemctl is-active --quiet "$svc"; then
      pass "Service '${svc}' is active (enabled: $(systemctl is-enabled "$svc" 2>/dev/null || echo unknown))"
    else
      fail "Service '${svc}' is NOT active"
    fi
  done

  echo "--- Kubernetes Cluster & Namespaces ---"
  if command -v kubectl >/dev/null 2>&1; then
    if kubectl get nodes 2>/dev/null | grep -q " Ready"; then
      pass "k3s node is Ready"
    else
      fail "k3s node is NOT Ready"
    fi

    for ns in argocd dev qa prd monitoring; do
      if kubectl get namespace "$ns" >/dev/null 2>&1; then
        ready_pods=$(kubectl -n "$ns" get pods --no-headers 2>/dev/null | grep -c "Running" || true)
        pass "Namespace '${ns}' exists (${ready_pods} Running pods)"
      else
        echo "[INFO] Namespace '${ns}' not created yet"
      fi
    done
  fi
fi

# 2. HTTP Endpoints Check (Jenkins, Argo CD, DEV/QA/PRD apps)
echo "--- HTTP / Application Endpoints ---"
check_http() {
  local name="$1"
  local url="$2"
  local extra_flags="${3:-}"
  if curl -fsS --max-time 5 ${extra_flags} "$url" >/dev/null 2>&1; then
    pass "${name} reachable (${url})"
  else
    fail "${name} UNREACHABLE (${url})"
  fi
}

check_http "Jenkins UI" "http://${TARGET_HOST}:8080/login"
check_http "Argo CD UI" "https://${TARGET_HOST}:30443/healthz" "-k"

for env_pair in "DEV:30080" "QA:30081" "PRD:30082"; do
  env_name="${env_pair%%:*}"
  port="${env_pair##*:}"
  if resp=$(curl -fsS --max-time 5 "http://${TARGET_HOST}:${port}/health" 2>/dev/null); then
    ver=$(curl -fsS --max-time 5 "http://${TARGET_HOST}:${port}/version" 2>/dev/null || echo "{}")
    pass "${env_name} app healthy on port ${port} -> ${resp} | version=${ver}"
  else
    fail "${env_name} app health check failed on port ${port}"
  fi
done

echo "============================================================"
if [[ "$FAILURES" -eq 0 ]]; then
  echo "ALL HEALTH CHECKS PASSED."
  exit 0
else
  echo "HEALTH CHECK COMPLETED WITH ${FAILURES} FAILURE(S)." >&2
  exit 1
fi
