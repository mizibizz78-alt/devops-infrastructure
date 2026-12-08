<#
.SYNOPSIS
    Spins up the complete zero-cost local DevOps & GitOps stack (k3s via k3d,
    Argo CD v2.13.3, and Jenkins LTS) using the user's already-authenticated
    GitHub CLI and Docker Desktop sessions without storing secrets in Git.
#>

[CmdletBinding()]
param(
    [string]$ClusterName = 'devops-e2e',
    [string]$GitHubUser  = 'mizibizz78-alt',
    [string]$DockerUser  = 'mizibizz'
)

$ErrorActionPreference = 'Stop'
$bin = "$env:LOCALAPPDATA\Programs\devops-bin"
if (Test-Path $bin) { $env:Path = "$env:Path;$bin" }

Write-Host "=== 1. Ensure k3s (k3d) Cluster '$ClusterName' ===" -ForegroundColor Cyan
if (-not (k3d cluster list 2>$null | Select-String $ClusterName)) {
    k3d cluster create $ClusterName `
        --image rancher/k3s:v1.31.4-k3s1 `
        --servers 1 --agents 0 `
        --k3s-arg '--disable=traefik@server:0' `
        -p '30080:30080@server:0' `
        -p '30081:30081@server:0' `
        -p '30082:30082@server:0' `
        -p '30443:30443@server:0' `
        -p '30300:30300@server:0' `
        --wait
}
kubectl get nodes -o wide

Write-Host "=== 2. Ensure Argo CD v2.13.3 ===" -ForegroundColor Cyan
kubectl create namespace argocd --dry-run=client -o yaml | kubectl apply -f -
kubectl apply -n argocd --server-side --force-conflicts `
    -f 'https://raw.githubusercontent.com/argoproj/argo-cd/v2.13.3/manifests/install.yaml'
kubectl -n argocd patch svc argocd-server -p '{"spec":{"type":"NodePort","ports":[{"name":"https","port":443,"targetPort":8080,"nodePort":30443}]}}'
kubectl -n argocd rollout status deployment/argocd-server --timeout=300s

Write-Host "=== 3. Configure Private Registry Pull Secrets & Argo CD GitHub Repo Secret ===" -ForegroundColor Cyan
$dockerCred = ('https://index.docker.io/v1/' | docker-credential-desktop get) | ConvertFrom-Json
$ghToken = (gh auth token).Trim()

foreach ($ns in @('dev', 'qa', 'prd', 'monitoring')) {
    kubectl create namespace $ns --dry-run=client -o yaml | kubectl apply -f -
}
foreach ($ns in @('dev', 'qa', 'prd')) {
    kubectl -n $ns create secret docker-registry dockerhub-regcred `
        --docker-server='https://index.docker.io/v1/' `
        --docker-username="$($dockerCred.Username)" `
        --docker-password="$($dockerCred.Secret)" `
        --dry-run=client -o yaml | kubectl apply -f - | Out-Null
}

kubectl -n argocd create secret generic repo-devops-gitops `
    --from-literal=type=git `
    --from-literal=url="https://github.com/$GitHubUser/devops-gitops.git" `
    --from-literal=username="$GitHubUser" `
    --from-literal=password="$ghToken" `
    --dry-run=client -o yaml | kubectl apply -f - | Out-Null
kubectl -n argocd label secret repo-devops-gitops argocd.argoproj.io/secret-type=repository --overwrite | Out-Null

Write-Host "=== 4. Apply Argo CD Project & Applications ===" -ForegroundColor Cyan
$root = Resolve-Path "$PSScriptRoot\..\.."
kubectl apply -f "$root\devops-gitops\argocd\project.yaml"
kubectl apply -f "$root\devops-gitops\argocd\dev-application.yaml"
kubectl apply -f "$root\devops-gitops\argocd\qa-application.yaml"
kubectl apply -f "$root\devops-gitops\argocd\prd-application.yaml"

Write-Host "[OK] Local k3s + Argo CD stack ready!" -ForegroundColor Green
Write-Host "  Argo CD UI : https://127.0.0.1:30443"
Write-Host "  DEV App    : http://127.0.0.1:30080"
Write-Host "  QA  App    : http://127.0.0.1:30081"
Write-Host "  PRD App    : http://127.0.0.1:30082"
