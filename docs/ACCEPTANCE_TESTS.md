# End-to-End Acceptance Test Plan

Use this runbook to verify every infrastructure, CI, CD, and monitoring acceptance criterion.

## 1. Infrastructure Tests
| # | Test | Verification Command / Action | Expected Result |
|---|---|---|---|
| I-1 | Terraform provisioning | `terraform apply tfplan` | All 15+ AWS resources created cleanly with outputs |
| I-2 | SSH access | `ssh -i ~/.ssh/devops-e2e ubuntu@<IP> "hostname"` | Connects cleanly without password prompt |
| I-3 | SG blocks unauthorized IP | Attempt SSH/HTTP from a different public IP (e.g., mobile network) | Connection times out |
| I-4 | Core services active | `./scripts/health-check.sh` on EC2 | `docker`, `jenkins`, `k3s` active; Argo CD pods `Running` |
| I-5 | Reboot persistence | `sudo reboot` on EC2, wait 90s, re-run `./scripts/health-check.sh` | All services & k3s pods automatically recover |

## 2. Continuous Integration (Jenkins) Tests
| # | Test | Action | Expected Result |
|---|---|---|---|
| CI-1 | Git Push triggers CI | Push a harmless comment edit to `devops-app` | Jenkins job starts automatically (webhook or SCM poll) |
| CI-2 | Lint gate | Introduce an unused import (`import sys`) in `app.py` and push | Stage 3 (`Ruff`) fails; image is NOT built or pushed |
| CI-3 | Security gate | Add a test secret pattern or Bandit issue (`eval("1")`) | Stage 4 (`SAST`) fails; image is NOT published |
| CI-4 | Unit test gate | Break an assertion in `tests/test_app.py` | Stage 5 (`Unit Tests`) fails; image is NOT published |
| CI-5 | Smoke test gate | Break `/health` response status (e.g., 500) | Stage 8 (`Smoke Tests`) fails; Stage 10 skipped |
| CI-6 | Postman/Newman gate | Change `/version` JSON key name | Stage 9 (`Postman API Tests`) fails; Stage 10 skipped |
| CI-7 | Happy path publish | Push valid commit to `main` | Stages 1–12 succeed; image pushed to Docker Hub with `<sha>` & digest |
| CI-8 | GitOps auto-update | Check `git log -n 1` in `devops-gitops` | Commit `ci(dev): deploy ...` updates `overlays/dev/kustomization.yaml` |

## 3. Continuous Deployment (Argo CD & GitOps) Tests
| # | Test | Action | Expected Result |
|---|---|---|---|
| CD-1 | DEV sync | Wait <= 3m (or click Refresh in Argo CD) after CI-8 | `devops-app-dev` transitions to `Synced` & `Healthy` |
| CD-2 | Correct version & env | `curl http://<IP>:30080/version` | Matches new `git_sha` and `environment: "dev"` |
| CD-3 | Pod self-recovery | `kubectl -n dev delete pod -l app.kubernetes.io/name=devops-app` | Kubernetes recreates pod automatically within seconds |
| CD-4 | Drift self-heal | `kubectl -n dev scale deploy/devops-app --replicas=3` | Argo CD `selfHeal` restores `replicas: 1` automatically |
| CD-5 | DEV -> QA promotion | `./scripts/promote.sh dev qa --push` + Newman against `:30081` | Same `sha256` digest runs in QA (`environment: "qa"`) |
| CD-6 | QA -> PRD promotion | `./scripts/promote.sh qa prd --push` + manual Sync in Argo CD | Same `sha256` digest runs in PRD (`replicas: 2`, `environment: "prd"`) |
| CD-7 | GitOps rollback | `./scripts/rollback.sh prd --push` + Sync in Argo CD | Previous version & digest restored; `/version` confirms |
| CD-8 | CI outage resilience | `sudo systemctl stop jenkins` on EC2; `curl http://<IP>:30082/health` | PRD/QA/DEV apps stay 100% online (`sudo systemctl start jenkins` after) |

## 4. Monitoring Tests
| # | Test | Action | Expected Result |
|---|---|---|---|
| M-1 | Prometheus targets | Check Prometheus UI -> Status -> Targets | `node-exporter`, `kube-state-metrics`, and `devops-app` (dev/qa/prd) are `UP` |
| M-2 | Grafana dashboards | Open Grafana (`http://localhost:3000`) | Cluster & `Python App Metrics` dashboards display live data |
| M-3 | Controlled alert trigger | `kubectl -n dev scale deploy/devops-app --replicas=0` (temporarily pause auto-sync on dev) | `DevopsAppDown` alert transitions `Pending` -> `Firing` after 1m; re-enable auto-sync to resolve |
