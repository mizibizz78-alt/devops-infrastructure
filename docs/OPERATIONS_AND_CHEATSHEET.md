# Troubleshooting, Teardown & Command Cheat Sheet

## 1. Troubleshooting Guide

| Symptom | Root Cause | Resolution |
|---|---|---|
| `ssh: Connection timed out` | Public IP changed after DHCP renewal | Update `allowed_cidr` in `terraform.tfvars` and run `terraform apply` |
| `bootstrap.sh` incomplete | Still downloading packages/k3s/Argo CD | Watch live progress: `tail -f /var/log/devops-bootstrap.log` |
| Jenkins `permission denied` on Docker | `jenkins` service wasn't restarted after `usermod -aG docker jenkins` | Run `sudo systemctl restart jenkins` |
| `kubectl` permission denied as `ubuntu` | `KUBECONFIG` not exported | Run `export KUBECONFIG=$HOME/.kube/config` |
| Argo CD shows `ImagePullBackOff` | Private Docker Hub repo or wrong `DOCKERHUB_REPO` | Verify repo is public or create `imagePullSecret` in target namespace |
| `ServiceMonitor` fails to apply | Phase 12 `kube-prometheus-stack` not installed yet | Install Prometheus Helm chart first (registers `monitoring.coreos.com/v1` CRDs) |
| High memory usage on `t3.large` | Loki + Prometheus + Jenkins simultaneous spike | Pause Loki/Promtail or upgrade `instance_type = "t3.xlarge"` |

## 2. Infrastructure Teardown (Requires Explicit User Approval)

> **WARNING**: Destroying Terraform infrastructure permanently deletes the EC2 instance, EBS volume, Jenkins build history, and k3s cluster state.

```powershell
# 1. Confirm you have pushed all desired Git changes first!
# 2. Preview destruction plan
cd devops-infrastructure
terraform plan -destroy

# 3. Destroy ONLY after explicit confirmation
terraform destroy
```

## 3. Useful Command Cheat Sheet

### Terraform
```powershell
terraform fmt -check -recursive
terraform init
terraform validate
terraform plan -out=tfplan
terraform output
```

### Local App & Tests
```powershell
cd devops-app
.\.venv\Scripts\ruff check .
.\.venv\Scripts\bandit -r app.py -ll
.\.venv\Scripts\pytest --cov=app
npx newman run postman/devops-app.postman_collection.json -e postman/local.postman_environment.json
```

### Kubernetes & Kustomize
```bash
kubectl kustomize devops-gitops/overlays/dev
kubectl get pods -A
kubectl -n prd rollout status deployment/devops-app
kubectl -n dev logs -l app.kubernetes.io/name=devops-app --tail=100
```

### Argo CD
```bash
argocd app list
argocd app get devops-app-dev
argocd app diff devops-app-prd
argocd app sync devops-app-prd
```

### Release Management & Operations
```bash
./scripts/health-check.sh
./scripts/promote.sh dev qa --push
./scripts/promote.sh qa prd --push
./scripts/rollback.sh prd --push
./scripts/cleanup.sh
```
