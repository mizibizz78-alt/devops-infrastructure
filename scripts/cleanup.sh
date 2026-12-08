#!/usr/bin/env bash
# ==============================================================================
# Build & Local Artifact Cleanup Script
# ==============================================================================
# Removes ONLY temporary build artifacts, stopped smoke containers, and dangling
# Docker images/build cache. NEVER destroys AWS/Terraform infrastructure.
# ==============================================================================

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "${SCRIPT_DIR}/../.." && pwd)"

echo "=== Cleaning Temporary Build Resources ==="

# 1. Remove temporary smoke test containers if Docker daemon is reachable
if command -v docker >/dev/null 2>&1 && docker info >/dev/null 2>&1; then
  echo "Removing stopped devops-smoke containers..."
  smoke_ids=$(docker ps -aq --filter "name=devops-smoke-" || true)
  if [[ -n "$smoke_ids" ]]; then
    docker rm -f $smoke_ids
  fi
  echo "Pruning dangling Docker images and build cache older than 24h..."
  docker image prune -f
  docker builder prune -f --filter "until=24h"
else
  echo "[INFO] Docker daemon not running; skipping Docker cleanup."
fi

# 2. Clean temporary test/lint/coverage reports in devops-app
APP_DIR="${ROOT_DIR}/devops-app"
if [[ -d "$APP_DIR" ]]; then
  rm -rf \
    "${APP_DIR}/reports" \
    "${APP_DIR}/.pytest_cache" \
    "${APP_DIR}/.ruff_cache" \
    "${APP_DIR}/htmlcov" \
    "${APP_DIR}/.coverage" \
    "${APP_DIR}/gitops-work"
  echo "[OK] Cleaned temporary build/test reports in devops-app."
fi

echo "Cleanup completed. (AWS/Terraform infrastructure was NOT modified.)"
