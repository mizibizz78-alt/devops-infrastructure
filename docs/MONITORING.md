# Monitoring, Alerting & Centralized Logging (Phase 12)

> Implement this phase **after** the core CI/CD & GitOps workflow (DEV -> QA -> PRD) is verified and healthy.

## 1. Install Prometheus & Grafana (`kube-prometheus-stack`)

```bash
# 1. Create the Grafana admin secret out-of-band (NEVER commit passwords to Git)
kubectl create namespace monitoring --dry-run=client -o yaml | kubectl apply -f -
kubectl -n monitoring create secret generic grafana-admin-credentials \
  --from-literal=admin-user=admin \
  --from-literal=admin-password='<STRONG_GRAFANA_PASSWORD>'

# 2. Add Helm repositories
helm repo add prometheus-community https://prometheus-community.github.io/helm-charts
helm repo add grafana https://grafana.github.io/helm-charts
helm repo update

# 3. Install kube-prometheus-stack with right-sized single-node values
helm upgrade --install prometheus prometheus-community/kube-prometheus-stack \
  --namespace monitoring \
  -f devops-gitops/monitoring/prometheus-values.yaml \
  --wait --timeout 10m
```

## 2. Configure Application Metrics Scraping & Alerting Rules

```bash
# Apply ServiceMonitor (scrapes /metrics across dev, qa, prd)
kubectl apply -f devops-gitops/monitoring/servicemonitors/devops-app-servicemonitor.yaml

# Apply PrometheusRule (AppDown, HighErrorRate, HighLatency, CrashLoop, Node CPU/Mem/Disk)
kubectl apply -f devops-gitops/monitoring/alerts/app-alert-rules.yaml

# Provision the Python Application Grafana Dashboard via ConfigMap sidecar
kubectl -n monitoring create configmap devops-app-dashboard \
  --from-file=python-app-dashboard.json=devops-gitops/monitoring/dashboards/python-app-dashboard.json \
  --dry-run=client -o yaml | \
  kubectl label --local -f - grafana_dashboard=1 -o yaml | \
  kubectl apply -f -
```

## 3. Centralized Logging with Loki & Grafana Alloy (Optional if RAM Permits)

> **Note**: Promtail reached End-of-Life and is replaced by **Grafana Alloy** (`grafana/alloy`), which collects Kubernetes pod logs natively via `loki.source.kubernetes` and ships them to Loki.

Check available node memory first (`kubectl top nodes` or `free -h`). On a `t3.large` (8 GiB RAM), SingleBinary Loki + Grafana Alloy fits comfortably (~400 MiB total):

```bash
helm upgrade --install loki grafana/loki \
  --namespace monitoring \
  -f devops-gitops/monitoring/loki-values.yaml \
  --wait

helm upgrade --install alloy grafana/alloy \
  --namespace monitoring \
  -f devops-gitops/monitoring/alloy-values.yaml \
  --wait
```

## 4. Access Dashboards Securely

Use SSH port-forwarding (`http://localhost:3000` via `ssh -L 3000:127.0.0.1:30300 ...`) or:
```bash
kubectl -n monitoring port-forward svc/prometheus-grafana 3000:80
kubectl -n monitoring port-forward svc/prometheus-kube-prometheus-prometheus 9090:9090
```

Built-in & imported dashboards cover:
- **Node & Cluster**: Node availability, CPU, memory, disk utilization, pod health, container restarts (`Kubernetes / Compute Resources / Cluster`, `Node Exporter / Nodes`).
- **Application**: HTTP request rates, error rates, p50/p90/p99 latency, active connections, DB pool metrics, app state (`Python App Metrics`).
- **Logs**: Grafana -> Explore -> `Loki` -> `{namespace="dev"}` / `{namespace="prd"}`.
