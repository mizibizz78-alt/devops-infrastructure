# DevOps End-to-End Project – Step-by-Step Demonstration Guide

This guide provides a complete, reproducible live demonstration of the entire AWS + Terraform + Jenkins CI + Docker + Trivy + Newman + Argo CD GitOps + k3s + Monitoring & Observability platform.

> **Security & Cost Rules**:
> - All administrative interfaces (Centralized Dashboard, Jenkins, Argo CD, Grafana) are accessed over a single encrypted SSH tunnel via `.\scripts\open-lab.ps1`.
> - Never expose Grafana or the Centralized Control Center publicly in AWS Security Groups.
> - Always run `.\scripts\stop-lab.ps1` after finishing a demo to preserve AWS Free Plan credits.

---

## Step 1: Start the AWS Lab Safely & Handle IP Changes (~1 min)

```powershell
.\scripts\start-lab.ps1
```

**What this demonstrates:**
1. Verifies AWS CLI v2 browser-based login (`aws login`) and checks the **AWS Free Plan** remaining credit balance (aborts automatically if credits drop to `<= $20`).
2. Starts EC2 `i-0ca6e056e022ae999` (`m7i-flex.large`, `eu-north-1`) and auto-discovers the newly assigned EC2 public IPv4 address.
3. Detects if your home/office public IP changed and automatically updates the AWS Security Group (`allowed_cidr = "<YOUR_IP>/32"`) via Terraform.
4. Waits for SSH, `docker`, `jenkins`, `k3s`, DEV (`:30080`), QA (`:30081`), PRD (`:30082`), and the Centralized Control Center (`:8888`) to report healthy.

---

## Step 2: Open All Interfaces Securely via One Command

```powershell
.\scripts\open-lab.ps1
```
*(Pass `-OpenAll` to automatically open Jenkins, Argo CD, Grafana, DEV, QA, and PRD tabs alongside the Centralized Control Center.)*

**Walk through the Centralized Project Control Center (`http://localhost:8888`):**
- **Overall System Health**: `SYSTEM: HEALTHY` (`docker`, `jenkins`, `k3s` all `active`).
- **DEV / QA / PRD Cards**: Live availability (`HTTP 200`), current app version (`1.0.3-077fca1`), Git commit (`077fca1`), **identical immutable `sha256` digest**, replica counts (`1/1`, `1/1`, `2/2`).
- **Latest Jenkins CI Pipeline**: Job `devops-app-ci`, latest build #, `SUCCESS`, commit SHA, duration.
- **Argo CD Sync & Health**: `devops-app-dev` & `devops-app-qa` (`Auto + Self-Heal`), `devops-app-prd` (`Manual Approval`), all `Synced` & `Healthy`.
- **EC2 Host Utilization**: Live CPU %, RAM (`~3.4 / 7.6 GiB`), 40 GB EBS disk (`40%`), swap (`0 GiB`).
- **Prometheus Live App Metrics**: Per-environment request rate (`req/s`), real HTTP p95 latency (`~9.5 ms`), `0%` 5xx error rate, and active alert status.
- **Kubernetes Pod Status**: Live pod table across `argocd`, `dev`, `qa`, `prd`, and `monitoring`.

---

## Step 3: Demonstrate End-to-End CI/CD on a New Code Commit

1. Make a small, visible change in `devops-app/` (for example, bump `APP_VERSION` or add a metadata field in `/version`) and push to `main`:
   ```powershell
   git -C devops-app commit -am "feat(demo): live end-to-end delivery demo"
   git -C devops-app push origin main
   ```
2. Open **Jenkins CI** (`http://localhost:8080/job/devops-app-ci/`):
   - Show SCM polling (`H/5 * * * *`) or click **Build Now**.
   - Walk through all **12 declarative stages**:
     `Checkout` → `Python Lint (Ruff)` → `SAST (Bandit)` → `Filesystem Scan (Trivy)` → `Unit Tests (Pytest)` → `Docker Build` → `Container Image Scan (Trivy)` → `Ephemeral Container Smoke & Newman API Tests` → `Push Private Docker Hub Image & Extract sha256 Digest` → `Update devops-gitops (DEV only)` → `Archive Reports`.
   - Highlight the **strict CI/CD boundary**: Jenkins has **zero `kubeconfig`** (`sudo -u jenkins kubectl get nodes` is denied).
3. Open **Argo CD** (`https://localhost:8443`) and **DEV** (`http://localhost:30080/version`):
   - `devops-app-dev` detects the new commit in `mizibizz78-alt/devops-gitops` and auto-syncs within seconds.
   - Refresh `http://localhost:8888` to confirm **DEV** updated to the new version & immutable `sha256` digest while **QA** and **PRD** remain untouched on the previous version!

---

## Step 4: Demonstrate Immutable Environment Promotion & Approval Gates

1. **DEV → QA Promotion (No Image Rebuild)**:
   ```bash
   ./scripts/promote.sh dev qa --push
   ```
   - Copies the exact immutable `sha256` digest from `overlays/dev` to `overlays/qa`.
   - Argo CD auto-syncs `devops-app-qa`; verify identical digest at `http://localhost:30081/version` and in the Centralized Control Center.

2. **Demonstrate Bypass Prevention**:
   ```bash
   ./scripts/promote.sh dev prd
   # Expected: exit 1 (Direct DEV -> PRD promotion is forbidden)
   ```

3. **QA → PRD Promotion (Interactive Confirmation + Manual Argo CD Sync)**:
   ```bash
   ./scripts/promote.sh qa prd --push
   # Type PROMOTE-PRD when prompted
   ```
   - Open **Argo CD** (`https://localhost:8443`): `devops-app-prd` turns **`OutOfSync`** because PRD enforces a **Manual Sync Policy**.
   - Click **Sync → Synchronize** in Argo CD (or run `argocd app sync devops-app-prd --prune`) to approve production rollout.
   - Verify **2/2 Running** zero-downtime replicas at `http://localhost:30082/version` running the exact same digest as DEV and QA.

---

## Step 5: Demonstrate GitOps Rollback (Pure Git Audit Trail)

```bash
cd devops-gitops
git revert --no-edit HEAD
git push origin main
```
- In Argo CD, `devops-app-prd` detects the revert commit (`OutOfSync`).
- Approve sync in Argo CD -> PRD cleanly reverts to the previous immutable digest with full Git history.
- Revert the revert commit to roll forward again.

---

## Step 6: Demonstrate Observability (Prometheus, Grafana, Loki, Alloy & Alerts)

1. Open **Grafana** (`http://localhost:3000`):
   - **DevOps Platform Overview** (`/d/devops-platform-overview`): DEV/QA/PRD availability, EC2 CPU/RAM/disk gauges, deployed `app_info` versions, request rate, real p95 latency, 5xx error rate.
   - **Python App Metrics** (`/d/python-app-metrics`): All 10 Prometheus metric types from `devops-app`.
   - **Explore → Loki**: Query `{namespace="prd", app="devops-app"}` to view live structured logs shipped by **Grafana Alloy** (replacing EOL Promtail).
2. **Optional Live Alert Demo**:
   - Temporarily disable auto-sync on `devops-app-dev` and scale `dev` to `0` replicas -> within ~45s `DevopsAppUnavailable` fires (`critical`) in Prometheus & Alertmanager -> re-enable auto-sync -> Argo CD self-heals DEV and the alert resolves automatically.

---

## Step 7: Demonstrate Kubernetes & GitOps Resiliency

- **Pod Self-Healing**: Delete a `dev` pod (`kubectl -n dev delete pod -l app.kubernetes.io/name=devops-app`) -> recreated & `Ready` in ~6s.
- **Drift Self-Healing**: Manually scale `dev` (`kubectl -n dev scale deploy/devops-app --replicas=3`) -> Argo CD reverts `replicas` back to `1` in ~2s.
- **Jenkins Outage Isolation**: `sudo systemctl stop jenkins` -> DEV/QA/PRD stay `HTTP 200` and Argo CD stays `Synced` -> `sudo systemctl start jenkins` restores Jenkins in ~2s.

---

## Step 8: Close Tunnel & Stop EC2 to Protect AWS Free Plan Credits

```powershell
.\scripts\open-lab.ps1 -Close
.\scripts\stop-lab.ps1
```
- Halts EC2 compute (`$0.00/hr`) and releases the public IPv4 (`$0.00/hr`).
- Preserves all Jenkins jobs, k3s cluster state, Argo CD apps, Grafana dashboards, and Prometheus/Loki volumes on the encrypted 40 GB `gp3` EBS volume (~`$4.20/mo` / ~`$0.14/day` from Free Plan credits).
- Run `terraform destroy` inside `devops-infrastructure/` only when you want permanent teardown of all AWS resources.
