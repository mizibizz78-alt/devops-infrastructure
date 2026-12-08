# Kubernetes, Argo CD & GitOps Release Management

## 1. Initial Argo CD Configuration on k3s

Argo CD (`v2.13.3`) is installed automatically by `bootstrap.sh` into the `argocd` namespace and exposed on NodePort `30443`.

```bash
# 1. Retrieve initial admin password
ARGOCD_INIT_PWD=$(kubectl -n argocd get secret argocd-initial-admin-secret \
  -o jsonpath="{.data.password}" | base64 -d)
echo "$ARGOCD_INIT_PWD"

# 2. Log in via Argo CD CLI and immediately replace the default password
argocd login 127.0.0.1:30443 --insecure --username admin --password "$ARGOCD_INIT_PWD"
argocd account update-password --current-password "$ARGOCD_INIT_PWD"

# 3. Remove the initial password secret once rotated
kubectl -n argocd delete secret argocd-initial-admin-secret

# 4. Register your GitOps repository (if private, pass --username and --password <GITHUB_PAT>)
argocd repo add https://github.com/<your-org>/devops-gitops.git
```

## 2. Deploy Argo CD Project & Environment Applications

Before applying, update `https://github.com/your-org/devops-gitops.git` in `devops-gitops/argocd/*.yaml` to your actual GitOps repo URL, and push `devops-gitops` to GitHub.

```bash
kubectl apply -f devops-gitops/argocd/project.yaml
kubectl apply -f devops-gitops/argocd/dev-application.yaml
kubectl apply -f devops-gitops/argocd/qa-application.yaml
kubectl apply -f devops-gitops/argocd/prd-application.yaml

# Verify status
argocd app list
kubectl get pods -n dev -n qa -n prd
```

## 3. Environment Promotion (Build Once, Deploy Many)

The **exact immutable image digest** tested in CI and verified in DEV is promoted without rebuilding:

### DEV -> QA
```bash
./scripts/promote.sh dev qa --push
```
Then run Newman API verification directly against QA:
```bash
newman run devops-app/postman/devops-app.postman_collection.json \
  -e devops-app/postman/local.postman_environment.json \
  --env-var "baseUrl=http://<EC2_IP>:30081" \
  --env-var "expectedEnv=qa"
```

### QA -> PRD (Approval Required)
```bash
# Prompts interactively for 'PROMOTE-PRD' confirmation
./scripts/promote.sh qa prd --push
```
Because `devops-app-prd` enforces **manual sync** in Argo CD:
1. Open Argo CD UI (`https://localhost:8443` via SSH tunnel).
2. Inspect the live diff on `devops-app-prd`.
3. Click **Sync** (or run `argocd app sync devops-app-prd`) to authorize the rolling production deployment.
4. Verify zero-downtime rollout and health:
   ```bash
   kubectl -n prd rollout status deployment/devops-app
   curl -fsS http://<EC2_IP>:30082/version
   ```

## 4. GitOps Rollback (via `git revert`)

Never use `kubectl edit` or `kubectl rollout undo` for permanent rollbacks (Argo CD Self Heal will revert manual cluster drift!). Always roll back through Git:

```bash
# Reverts the latest commit touching overlays/<env>/kustomization.yaml
./scripts/rollback.sh prd --push

# For PRD (manual sync), authorize sync in Argo CD:
argocd app sync devops-app-prd
```
