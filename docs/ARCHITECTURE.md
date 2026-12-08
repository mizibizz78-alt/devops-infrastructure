# Architecture & Infrastructure Design

## 1. End-to-End Delivery Lifecycle (Build Once, Deploy Many)

1. **Code Commit**: Developer pushes changes to `devops-app` on GitHub.
2. **CI Quality & Security Gates (Jenkins)**:
   - Checks out code and generates build version `1.0.<BUILD>-<SHA>`.
   - Runs **Ruff** linting, **Bandit** Python SAST, **Trivy** filesystem/secret scan, and **Pytest** unit tests.
   - Builds a non-root, multi-stage Docker image tagged with `<short-sha>` and OCI metadata.
   - Runs **Trivy** container image vulnerability scan.
   - Starts an ephemeral container on a random loopback port and executes **smoke tests** and **Postman/Newman API tests**.
   - Publishes the verified image to **Docker Hub** and extracts its immutable `sha256` digest.
   - Updates `devops-gitops/overlays/dev/kustomization.yaml` with the image digest and commits via `GIT_ASKPASS`.
   - **Jenkins never holds kubeconfig or runs `kubectl`/`helm`.**
3. **GitOps Continuous Deployment (Argo CD -> k3s)**:
   - Argo CD watches `devops-gitops` and automatically reconciles **DEV** (`prune: true`, `selfHeal: true`).
   - Controlled promotions (`scripts/promote.sh dev qa` and `scripts/promote.sh qa prd`) copy the **exact immutable digest** across overlays without rebuilding.
   - **PRD** requires explicit approval in `promote.sh` AND manual sync confirmation in Argo CD.
   - Rollbacks (`scripts/rollback.sh <env>`) execute `git revert`, preserving full audit history.
4. **Observability**:
   - `kube-prometheus-stack` scrapes Kubernetes node/pod metrics and `devops-app` `/metrics` across `dev`, `qa`, and `prd` via `ServiceMonitor`.
   - `Grafana` visualizes cluster and application dashboards; `Alertmanager` evaluates `PrometheusRule` alerts; `Loki + Promtail` aggregates pod logs.

## 2. AWS Infrastructure Architecture

```mermaid
flowchart TB
    Op["Operator Workstation (<YOUR_IP>/32)"]
    subgraph AWS["AWS VPC (10.20.0.0/16)"]
      IGW["Internet Gateway"]
      subgraph Sub["Public Subnet (10.20.1.0/24)"]
        SG["Security Group (Inbound restricted to <YOUR_IP>/32)"]
        EC2["Ubuntu 24.04 LTS EC2 (t3.large, 40 GB Encrypted gp3, IMDSv2)"]
        subgraph Host["EC2 Services"]
          Docker["Docker Engine + Buildx"]
          Jenkins["Jenkins LTS (:8080) + Trivy + Newman"]
          K3S["k3s Cluster (Argo CD :30443, DEV :30080, QA :30081, PRD :30082, Grafana :30300)"]
        end
      end
    end
    Op -->|"SSH :22 (Recommended Tunnel) / Restricted Ports"| IGW --> SG --> EC2
    EC2 --> Docker
    EC2 --> Jenkins
    EC2 --> K3S
```

## 3. Architectural Limitations
- **Single-Node EC2 & High Availability**: Running 2 replicas in `prd` provides zero-downtime `RollingUpdate` deployments (`maxUnavailable: 0`) and pod-crash recovery, **not** infrastructure-level High Availability. An EC2 hardware or AZ outage impacts all services simultaneously. Production enterprise deployments should use multi-AZ Amazon EKS, RDS/external state, and dedicated CI runners.
- **Single-Cluster Environment Isolation**: `dev`, `qa`, and `prd` share one k3s cluster separated by Namespaces, `ResourceQuota`, `NetworkPolicy`, Pod Security Standards (`restricted`), and Argo CD `AppProject` rules. Enterprise deployments typically isolate `prd` in a dedicated AWS account and cluster.
