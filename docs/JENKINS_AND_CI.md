# Jenkins Setup, Credentials & 12-Stage CI Pipeline

## 1. Initial Jenkins Setup on EC2

Jenkins LTS is installed and enabled automatically by `bootstrap.sh` on port `8080` with OpenJDK 21.

```bash
# Retrieve initial administrator unlock password via SSH
sudo cat /var/lib/jenkins/secrets/initialAdminPassword
```

1. Open Jenkins via SSH tunnel (`http://localhost:8080`) or `http://<EC2_IP>:8080`.
2. Unlock Jenkins using the password above.
3. Install **Suggested Plugins**, then install any missing plugins from **Manage Jenkins -> Plugins**:
   - `Pipeline` (`workflow-aggregator`)
   - `Git` (`git`)
   - `GitHub` (`github`)
   - `Credentials Binding` (`credentials-binding`)
   - `JUnit` (`junit`)
   - `Workspace Cleanup` (`ws-cleanup`)
4. Create a dedicated admin user and delete/disable default passwords.

> **Alternative**: The course repository (`elevy99927/Jenkins-k8s/tree/main/Part4-CICD/04-Jenkins/01-install`) also documents deploying Jenkins on Kubernetes via Helm (`helm install jenkins jenkinsci/jenkins`). On a single EC2 `t3.large`, native systemd Jenkins avoids DinD privileged-pod overhead while keeping kubeconfig completely isolated from the `jenkins` OS user.

## 2. Docker Hub & GitHub Setup

### Docker Hub
1. Sign in to [hub.docker.com](https://hub.docker.com) and create repository `<your-dockerhub-user>/hello-newapp`.
2. Go to **Account Settings -> Personal Access Tokens -> Generate new token** with **Read & Write** scope.

### GitHub
1. Create three repositories under your GitHub account: `devops-infrastructure`, `devops-app`, `devops-gitops`.
2. Push your local repos after reviewing `git status` to verify no secrets are present.
3. Create a **Fine-Grained Personal Access Token** scoped ONLY to `devops-app` (read) and `devops-gitops` (Contents: Read & Write).

## 3. Configure Jenkins Credentials

Go to **Manage Jenkins -> Credentials -> System -> Global credentials -> Add Credentials**:

| Credential ID | Kind | Username | Password / Secret |
|---|---|---|---|
| `docker-cred` | Username with password | `<your-dockerhub-username>` | Docker Hub Access Token |
| `github-token` | Username with password | `<your-github-username>` | GitHub Fine-Grained PAT |

Jenkins automatically masks both secrets in build console logs, and `Jenkinsfile` uses `docker login --password-stdin` and an ephemeral `GIT_ASKPASS` script so tokens never appear in shell history or `.git/config`.

## 4. Create the Pipeline Job

1. Click **New Item** -> Name: `devops-app-ci` -> Type: **Pipeline** (or **Multibranch Pipeline**).
2. Under **Build Triggers**:
   - **Private/IP-restricted Jenkins (default)**: Enable **Poll SCM** with schedule `H/5 * * * *` (safe when AWS Security Group blocks public GitHub webhook IPs).
   - **Webhook option**: If using an HTTPS reverse proxy/webhook relay, enable **GitHub hook trigger for GITScm polling** and configure a webhook secret in GitHub -> Settings -> Webhooks.
3. Under **Pipeline**:
   - Definition: `Pipeline script from SCM`
   - SCM: `Git`, Repository URL: `https://github.com/<your-org>/devops-app.git`, Credentials: `github-token`, Branch: `*/main`, Script Path: `Jenkinsfile`.
4. Save and click **Build with Parameters**, setting `DOCKERHUB_REPO` and `GITOPS_REPO_URL`.

## 5. CI Pipeline Stages (`devops-app/Jenkinsfile`)

| # | Stage | Tool / Action | Failure Gate |
|---|---|---|---|
| 1 | Checkout | Git checkout, capture branch, short/full SHA, `1.0.<BUILD>-<SHA>` | SCM failure |
| 2 | Install Dependencies | Isolated workspace `.venv`, install `requirements-dev.txt` | Dependency install error |
| 3 | Code Quality | `ruff check .` -> `reports/ruff-report.txt` | Any lint violation |
| 4 | SAST | `bandit -r app.py -ll` + `trivy fs --scanners vuln,secret,misconfig` | Medium/High Bandit or High/Critical Trivy |
| 5 | Unit Tests | `pytest --junitxml=... --cov=app` + Jenkins JUnit publish | Any failing unit test |
| 6 | Docker Build | Multi-stage build tagged `<repo>:<short-sha>` with OCI labels | Build failure |
| 7 | Container Scan | `trivy image --severity CRITICAL,HIGH --ignore-unfixed` | Policy-violating CVE |
| 8 | Smoke Tests | Ephemeral container on `127.0.0.1::<ephemeral>`, checks `/health`, `/version`, `/`, `/metrics` | Unhealthy / timeout |
| 9 | Postman API Tests | `newman run` + JUnit & HTML reports | Any failed assertion |
| 10 | Docker Push | `docker login --password-stdin`, push `<repo>:<short-sha>`, extract immutable `sha256` digest | Auth / push failure |
| 11 | GitOps Update | Clone `devops-gitops` via `GIT_ASKPASS`, update `overlays/dev/kustomization.yaml` digest, commit & push with 3x rebase retry | Git conflict / push error |
| 12 | Post-Build Actions | Remove smoke container, `docker logout`, archive `reports/**`, remove `.venv` & `gitops-work` | Runs `always` |

## 6. Security Implications of Docker Socket Access
Granting the `jenkins` user access to `/var/run/docker.sock` is functionally **equivalent to root access on the build host** (a malicious build script could mount `/` into a privileged container). Mitigations applied and recommended:
- Jenkins runs on a dedicated build host with **no kubeconfig** and least-privilege IAM.
- Only trusted repository maintainers can edit `Jenkinsfile` (branch protection + PR reviews).
- For multi-tenant or enterprise environments, replace host Docker socket access with isolated ephemeral build agents using **Kaniko**, **BuildKit rootless**, or **Podman** without privileged sockets.
