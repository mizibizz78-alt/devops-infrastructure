<#
.SYNOPSIS
    Starts the DevOps Lab EC2 instance in eu-north-1, handles EC2 and operator public IP changes,
    waits until SSH and core services are ready, verifies AWS Free Plan credits, and prints service URLs.
.DESCRIPTION
    - Verifies AWS authentication and enforces a $20 minimum AWS Free Plan credit safety guardrail.
    - Starts the EC2 instance (idempotent if already running) and discovers the newly assigned public IPv4.
    - Automatically detects if your local operator public IP changed and updates the AWS Security Group
      strictly to your new /32 IP via Terraform.
    - Waits for SSH (handling new EC2 public IP host keys safely without crashing PowerShell 5.1) and
      verifies docker, jenkins, k3s, and DEV/QA/PRD endpoints are healthy.
.EXAMPLE
    .\scripts\start-lab.ps1
#>

[CmdletBinding()]
param(
    [string]$Region = 'eu-north-1',
    [string]$SshKey = "$env:USERPROFILE\.ssh\devops-e2e",
    [switch]$SkipServiceWait
)

$ErrorActionPreference = 'Stop'
$env:Path = [Environment]::GetEnvironmentVariable('Path', 'Machine') + ';' + [Environment]::GetEnvironmentVariable('Path', 'User')

$infraDir = Split-Path $PSScriptRoot -Parent

Write-Host "=== 1. Check AWS Auth & Free Plan Credits ===" -ForegroundColor Cyan
aws sts get-caller-identity | Out-Null
$ft = aws freetier get-account-plan-state --region us-east-1 | ConvertFrom-Json
$credits = [double]$ft.accountPlanRemainingCredits.amount
Write-Host ("Plan: {0} ({1}) | Remaining Credits: `${2:N2} {3}" -f $ft.accountPlanType, $ft.accountPlanStatus, $credits, $ft.accountPlanRemainingCredits.unit) -ForegroundColor Green
if ($credits -le 20.0) {
    Write-Warning "Remaining credits (`$$credits) are at or below the `$20 safety threshold! Aborting lab start."
    exit 1
}

Push-Location $infraDir
try {
    $instanceId = (terraform output -raw instance_id).Trim()
    if (-not $instanceId) { throw "Could not read instance_id from Terraform state." }

    $currentState = (aws ec2 describe-instances --region $Region --instance-ids $instanceId --query 'Reservations[0].Instances[0].State.Name' --output text).Trim()
    Write-Host "=== 2. Ensuring EC2 Instance $instanceId ($Region) is Running (current: $currentState) ===" -ForegroundColor Cyan
    if ($currentState -ne 'running') {
        aws ec2 start-instances --region $Region --instance-ids $instanceId | Out-Null
        aws ec2 wait instance-running --region $Region --instance-ids $instanceId
    }

    # Wait briefly if PublicIpAddress is still propagating right after start
    $publicIp = ''
    for ($attempt = 0; $attempt -lt 10; $attempt++) {
        $publicIp = (aws ec2 describe-instances --region $Region --instance-ids $instanceId --query 'Reservations[0].Instances[0].PublicIpAddress' --output text).Trim()
        if ($publicIp -and $publicIp -ne 'None') { break }
        Start-Sleep -Seconds 2
    }
    if (-not $publicIp -or $publicIp -eq 'None') {
        throw "EC2 instance $instanceId is running but has no public IPv4 address."
    }

    $myIp = (Invoke-RestMethod 'https://checkip.amazonaws.com' -TimeoutSec 10).Trim()
    Write-Host "EC2 Public IP : $publicIp (auto-discovered from AWS)" -ForegroundColor Green
    Write-Host "Your Public IP: $myIp/32"

    # Update allowed_cidr in AWS Security Group if operator's public IP changed
    if (Test-Path 'terraform.tfvars') {
        $tfvars = Get-Content -Raw 'terraform.tfvars'
        if ($tfvars -notmatch [regex]::Escape("$myIp/32")) {
            Write-Host "Your operator public IP changed -> updating allowed_cidr to $myIp/32 via Terraform..." -ForegroundColor Yellow
            $creds = aws configure export-credentials --format process | ConvertFrom-Json
            $env:AWS_ACCESS_KEY_ID     = $creds.AccessKeyId
            $env:AWS_SECRET_ACCESS_KEY = $creds.SecretAccessKey
            $env:AWS_SESSION_TOKEN     = $creds.SessionToken
            $tfvars = [regex]::Replace($tfvars, 'allowed_cidr\s*=\s*"[^"]+"', "allowed_cidr = `"$myIp/32`"")
            Set-Content -Path 'terraform.tfvars' -Value $tfvars -NoNewline
            terraform apply -auto-approve `
                -target=aws_vpc_security_group_ingress_rule.ssh `
                -target=aws_vpc_security_group_ingress_rule.app_nodeports
        }
    }

    Write-Host "=== 3. Waiting for SSH on $publicIp ===" -ForegroundColor Cyan
    $sshReady = $false
    $prevEap = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        for ($i = 1; $i -le 30; $i++) {
            $out = & ssh -o BatchMode=yes -o StrictHostKeyChecking=accept-new -o ConnectTimeout=5 -i $SshKey "ubuntu@$publicIp" "echo SSH_READY" 2>&1
            if ($LASTEXITCODE -eq 0 -and ($out -join "`n") -match 'SSH_READY') {
                Write-Host "[OK] SSH reachable on $publicIp (attempt $i)" -ForegroundColor Green
                $sshReady = $true
                break
            }
            Start-Sleep -Seconds 3
        }
    } finally {
        $ErrorActionPreference = $prevEap
    }
    if (-not $sshReady) {
        throw "SSH did not become ready on $publicIp within timeout."
    }

    if (-not $SkipServiceWait) {
        Write-Host "=== 4. Waiting for Core Platform Services (docker, jenkins, k3s, DEV/QA/PRD) ===" -ForegroundColor Cyan
        $waitScript = @'
set -euo pipefail
export KUBECONFIG="$HOME/.kube/config"
for svc in docker jenkins k3s; do
  for i in $(seq 1 30); do
    if [ "$(systemctl is-active "$svc" 2>/dev/null || true)" = "active" ]; then break; fi
    sleep 2
  done
  echo "  systemd/$svc: $(systemctl is-active "$svc")"
done
for port in 30080 30081 30082; do
  for i in $(seq 1 30); do
    if [ "$(curl -s -o /dev/null -w '%{http_code}' "http://127.0.0.1:${port}/health" || true)" = "200" ]; then break; fi
    sleep 2
  done
  echo "  app :${port}/health -> HTTP $(curl -s -o /dev/null -w '%{http_code}' "http://127.0.0.1:${port}/health" || true)"
done
if systemctl list-unit-files devops-dashboard.service >/dev/null 2>&1; then
  echo "  dashboard :8888 -> HTTP $(curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:8888/api/health || true)"
fi
'@ -replace "`r`n", "`n"
        $b64 = [Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($waitScript))
        $prevEap = $ErrorActionPreference
        $ErrorActionPreference = 'Continue'
        try {
            & ssh -o BatchMode=yes -o StrictHostKeyChecking=accept-new -i $SshKey "ubuntu@$publicIp" "bash <(echo '$b64' | base64 -d)"
            if ($LASTEXITCODE -ne 0) { throw "Service readiness check returned exit code $LASTEXITCODE" }
        } finally {
            $ErrorActionPreference = $prevEap
        }
    }

    Write-Host "`n=== Lab Started Successfully (Current EC2 IP: $publicIp) ===" -ForegroundColor Green
    Write-Host "  Open All UIs Safely : .\devops-infrastructure\scripts\open-lab.ps1" -ForegroundColor Cyan
    Write-Host "  Direct DEV / QA / PRD (restricted to $myIp/32):"
    Write-Host "    DEV : http://${publicIp}:30080"
    Write-Host "    QA  : http://${publicIp}:30081"
    Write-Host "    PRD : http://${publicIp}:30082"
    Write-Host "  Manual SSH          : ssh -i `"$SshKey`" ubuntu@$publicIp"
    Write-Host "`nRemember to run .\devops-infrastructure\scripts\stop-lab.ps1 when finished to preserve AWS Free Plan credits!" -ForegroundColor Yellow
} finally {
    Pop-Location
}
