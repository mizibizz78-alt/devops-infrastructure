<#
.SYNOPSIS
    Stops the DevOps Lab EC2 instance in eu-north-1 to halt compute and Public IPv4
    credit burn while preserving all Jenkins, k3s, Argo CD, and Monitoring state on EBS.
.EXAMPLE
    .\scripts\stop-lab.ps1
#>

[CmdletBinding()]
param(
    [string]$Region = 'eu-north-1'
)

$ErrorActionPreference = 'Stop'
$env:Path = [Environment]::GetEnvironmentVariable('Path', 'Machine') + ';' + [Environment]::GetEnvironmentVariable('Path', 'User')

$infraDir = Split-Path $PSScriptRoot -Parent

Push-Location $infraDir
try {
    $instanceId = (terraform output -raw instance_id).Trim()
    if (-not $instanceId) { throw "Could not read instance_id from Terraform state." }

    Write-Host "=== 1. Stopping EC2 Instance $instanceId ($Region) ===" -ForegroundColor Cyan
    aws ec2 stop-instances --region $Region --instance-ids $instanceId | Out-Null
    aws ec2 wait instance-stopped --region $Region --instance-ids $instanceId

    $state = (aws ec2 describe-instances --region $Region --instance-ids $instanceId --query 'Reservations[0].Instances[0].State.Name' --output text).Trim()
    Write-Host "[OK] Instance $instanceId state: $state" -ForegroundColor Green

    Write-Host "=== 2. AWS Free Plan Credit Status ===" -ForegroundColor Cyan
    $ft = aws freetier get-account-plan-state --region us-east-1 | ConvertFrom-Json
    Write-Host ("Plan: {0} ({1}) | Remaining Credits: `${2:N2} {3}" -f $ft.accountPlanType, $ft.accountPlanStatus, $ft.accountPlanRemainingCredits.amount, $ft.accountPlanRemainingCredits.unit)

    Write-Host "`n=== Resources Continuing to Consume Credits While Stopped ===" -ForegroundColor Yellow
    Write-Host "  - EC2 Compute (m7i-flex.large) : `$0.00/hr (STOPPED)"
    Write-Host "  - Auto-assigned Public IPv4    : `$0.00/hr (released on stop; new IP assigned on start)"
    Write-Host "  - 40 GB gp3 Encrypted EBS      : ~`$4.20/month (~`$0.14/day) deducted from Free Plan credits"
    Write-Host "  - VPC / Subnet / IGW / SG / IAM: `$0.00/month"
    Write-Host "`nTo eliminate even EBS credit usage permanently, run 'terraform destroy' after explicit review." -ForegroundColor Cyan
} finally {
    Pop-Location
}
