<#
.SYNOPSIS
    Prepares the local Windows development environment for the DevOps End-to-End project.
.DESCRIPTION
    Checks required CLI tools (Git, Terraform, AWS CLI, Docker, Python, Node.js,
    kubectl, Helm, Trivy, Newman), optionally installs missing tools via winget/npm,
    and optionally generates a local Ed25519 SSH key pair for AWS EC2 access.
.PARAMETER InstallMissing
    Install missing tools automatically using winget / npm.
.PARAMETER GenerateSshKey
    Generate ~/.ssh/devops-e2e Ed25519 key pair if it does not already exist.
.EXAMPLE
    .\scripts\setup.ps1
    .\scripts\setup.ps1 -InstallMissing -GenerateSshKey
#>

[CmdletBinding()]
param(
    [switch]$InstallMissing,
    [switch]$GenerateSshKey
)

$ErrorActionPreference = 'Stop'

Write-Host "=== DevOps End-to-End Local Environment Check ===" -ForegroundColor Cyan

$toolMatrix = @(
    @{ Name = 'git';       WingetId = 'Git.Git';                 Desc = 'Git SCM' },
    @{ Name = 'gh';        WingetId = 'GitHub.cli';              Desc = 'GitHub CLI' },
    @{ Name = 'terraform'; WingetId = 'Hashicorp.Terraform';     Desc = 'Terraform IaC' },
    @{ Name = 'aws';       WingetId = 'Amazon.AWSCLI';           Desc = 'AWS CLI v2' },
    @{ Name = 'docker';    WingetId = 'Docker.DockerDesktop';    Desc = 'Docker Desktop' },
    @{ Name = 'python';    WingetId = 'Python.Python.3.12';      Desc = 'Python 3' },
    @{ Name = 'node';      WingetId = 'OpenJS.NodeJS.LTS';       Desc = 'Node.js LTS' },
    @{ Name = 'kubectl';   WingetId = 'Kubernetes.kubectl';      Desc = 'Kubernetes CLI' },
    @{ Name = 'helm';      WingetId = 'Helm.Helm';               Desc = 'Helm v3' },
    @{ Name = 'trivy';     WingetId = 'AquaSecurity.Trivy';      Desc = 'Trivy Security Scanner' }
)

$missing = @()
foreach ($tool in $toolMatrix) {
    $cmd = Get-Command $tool.Name -ErrorAction SilentlyContinue
    if ($cmd) {
        Write-Host ("[OK]      {0,-12} -> {1}" -f $tool.Name, $cmd.Source) -ForegroundColor Green
    } else {
        Write-Host ("[MISSING] {0,-12} ({1})" -f $tool.Name, $tool.Desc) -ForegroundColor Yellow
        $missing += $tool
    }
}

$newmanCmd = Get-Command newman -ErrorAction SilentlyContinue
if ($newmanCmd) {
    Write-Host ("[OK]      {0,-12} -> {1}" -f 'newman', $newmanCmd.Source) -ForegroundColor Green
} else {
    Write-Host ("[MISSING] {0,-12} (Postman CLI Runner - install via npm i -g newman)" -f 'newman') -ForegroundColor Yellow
}

if ($InstallMissing) {
    if (-not (Get-Command winget -ErrorAction SilentlyContinue)) {
        Write-Error "winget is not available. Please install missing tools manually."
    }

    foreach ($tool in $missing) {
        Write-Host "Installing $($tool.Desc) ($($tool.WingetId))..." -ForegroundColor Cyan
        winget install -e --id $tool.WingetId --accept-source-agreements --accept-package-agreements
    }

    if (-not $newmanCmd -and (Get-Command npm -ErrorAction SilentlyContinue)) {
        Write-Host "Installing Newman globally via npm..." -ForegroundColor Cyan
        npm install -g newman newman-reporter-htmlextra
    }
}

# Check AWS credentials without printing secrets
$awsConfigDir = Join-Path $env:USERPROFILE '.aws'
if (Test-Path $awsConfigDir) {
    Write-Host "[OK]      AWS config directory found at $awsConfigDir" -ForegroundColor Green
} else {
    Write-Host "[ACTION]  AWS credentials not configured. Run 'aws configure' or 'aws sso login'." -ForegroundColor Yellow
}

# Check / optionally create local SSH key pair
$sshDir = Join-Path $env:USERPROFILE '.ssh'
$keyPath = Join-Path $sshDir 'devops-e2e'
if (Test-Path "$keyPath.pub") {
    Write-Host "[OK]      SSH public key exists at $keyPath.pub" -ForegroundColor Green
} elseif ($GenerateSshKey) {
    New-Item -ItemType Directory -Force -Path $sshDir | Out-Null
    Write-Host "Generating Ed25519 SSH key pair at $keyPath ..." -ForegroundColor Cyan
    ssh-keygen -t ed25519 -f $keyPath -C "devops-e2e" -N '""'
    Write-Host "[OK]      SSH key generated. Never commit $keyPath to Git." -ForegroundColor Green
} else {
    Write-Host "[ACTION]  SSH key not found at $keyPath.pub. Re-run with -GenerateSshKey or run:" -ForegroundColor Yellow
    Write-Host "          ssh-keygen -t ed25519 -f `"$keyPath`" -C `"devops-e2e`""
}

Write-Host "`nNext steps:" -ForegroundColor Cyan
Write-Host "  1. Open a new terminal so updated PATH entries take effect."
Write-Host "  2. Configure AWS credentials: aws configure (or AWS SSO / temporary STS tokens)."
Write-Host "  3. Copy devops-infrastructure\terraform.tfvars.example -> terraform.tfvars and set allowed_cidr."
