<#
.SYNOPSIS
    Runs idempotent post-bootstrap configuration on the EC2 server with zero hardcoded secrets.
.DESCRIPTION
    Securely collects runtime credentials (GitHub PAT, Docker Hub token, and rotated admin passwords
    for Jenkins, Argo CD, and Grafana) at execution time and pipes them over encrypted SSH stdin to
    scripts/post-bootstrap.sh on the EC2 host. Never writes secrets to Git, User Data, or disk.
.EXAMPLE
    .\devops-infrastructure\scripts\configure-lab.ps1
#>

[CmdletBinding()]
param(
    [string]$Region = 'eu-north-1',
    [string]$SshKey = "$env:USERPROFILE\.ssh\devops-e2e",
    [string]$GitHubUser = '',
    [string]$DockerHubUser = '',
    [string]$AppRepoUrl = 'https://github.com/mizibizz78-alt/devops-app.git',
    [string]$GitOpsRepoUrl = 'https://github.com/mizibizz78-alt/devops-gitops.git'
)

$ErrorActionPreference = 'Stop'
$env:Path = [Environment]::GetEnvironmentVariable('Path', 'Machine') + ';' + [Environment]::GetEnvironmentVariable('Path', 'User')

$infraDir = Split-Path $PSScriptRoot -Parent

function Read-PlainSecret([string]$Prompt, [string]$EnvVar) {
    $fromEnv = [Environment]::GetEnvironmentVariable($EnvVar)
    if ($fromEnv) { return $fromEnv.Trim() }
    $sec = Read-Host -Prompt $Prompt -AsSecureString
    $bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($sec)
    try { return [Runtime.InteropServices.Marshal]::PtrToStringAuto($bstr).Trim() }
    finally { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr) }
}

function New-StrongPassword([string]$Prefix) {
    $bytes = New-Object byte[] 12
    [Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($bytes)
    return $Prefix + [Convert]::ToBase64String($bytes).Replace('+','A').Replace('/','B').Replace('=','') + '!9'
}

function Read-Utf8B64([string]$Path) {
    $raw = [IO.File]::ReadAllText((Resolve-Path $Path).Path, [Text.Encoding]::UTF8) -replace "`r`n","`n"
    return [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($raw))
}

if (-not $GitHubUser) {
    $GitHubUser = (& gh api user -q .login 2>$null).Trim()
    if (-not $GitHubUser) { $GitHubUser = (Read-Host "GitHub username").Trim() }
}
$ghToken = $env:GITHUB_TOKEN
if (-not $ghToken) { $ghToken = (& gh auth token 2>$null).Trim() }
if (-not $ghToken) { $ghToken = Read-PlainSecret "GitHub Personal Access Token (repo scope)" "GITHUB_TOKEN" }

if (-not $DockerHubUser) { $DockerHubUser = (Read-Host "Docker Hub username").Trim() }
$dhToken = Read-PlainSecret "Docker Hub Access Token" "DOCKERHUB_TOKEN"

$jenkinsPwd = if ($env:JENKINS_ADMIN_PASSWORD) { $env:JENKINS_ADMIN_PASSWORD } else { New-StrongPassword 'Jenk-' }
$argocdPwd  = if ($env:ARGOCD_ADMIN_PASSWORD)  { $env:ARGOCD_ADMIN_PASSWORD  } else { New-StrongPassword 'Argo-' }
$grafanaPwd = if ($env:GRAFANA_ADMIN_PASSWORD) { $env:GRAFANA_ADMIN_PASSWORD } else { New-StrongPassword 'Graf-' }

Push-Location $infraDir
try {
    $instanceId = (terraform output -raw instance_id).Trim()
    $publicIp = (aws ec2 describe-instances --region $Region --instance-ids $instanceId --query 'Reservations[0].Instances[0].PublicIpAddress' --output text).Trim()
    if (-not $publicIp -or $publicIp -eq 'None') {
        throw "EC2 instance $instanceId is not running. Start it first with .\devops-infrastructure\scripts\start-lab.ps1"
    }

    $payload = @{
        github_user            = $GitHubUser
        github_token           = $ghToken
        dockerhub_user         = $DockerHubUser
        dockerhub_token        = $dhToken
        jenkins_admin_password = $jenkinsPwd
        argocd_admin_password  = $argocdPwd
        grafana_admin_password = $grafanaPwd
        app_repo_url           = $AppRepoUrl
        gitops_repo_url        = $GitOpsRepoUrl
        jcasc_yaml_b64         = Read-Utf8B64 (Join-Path $PSScriptRoot 'jcasc\jenkins.yaml')
        dashboard_py_b64       = Read-Utf8B64 (Join-Path $infraDir 'dashboard\server.py')
        health_check_sh_b64    = Read-Utf8B64 (Join-Path $PSScriptRoot 'health-check.sh')
    } | ConvertTo-Json -Compress

    $remoteB64 = Read-Utf8B64 (Join-Path $PSScriptRoot 'post-bootstrap.sh')
    Write-Host "=== Running Idempotent Post-Bootstrap Configuration on $publicIp ===" -ForegroundColor Cyan
    $payload | & ssh -o StrictHostKeyChecking=accept-new -i $SshKey "ubuntu@$publicIp" "bash <(echo '$remoteB64' | base64 -d)"
    if ($LASTEXITCODE -ne 0) { throw "post-bootstrap.sh exited with code $LASTEXITCODE" }
    Write-Host "[OK] Post-bootstrap automation completed cleanly." -ForegroundColor Green
} finally {
    Pop-Location
}
