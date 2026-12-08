<#
.SYNOPSIS
    Hardens local Terraform state NTFS permissions and creates/restores DPAPI-encrypted backups.
.DESCRIPTION
    - Restricts NTFS ACLs on terraform.tfstate, terraform.tfstate.backup, and terraform.tfvars
      strictly to the current Windows user (disabling inherited permissions).
    - Removes stale binary tfplan files if -CleanPlan is specified.
    - Creates an encrypted backup outside the Git repository using Windows DPAPI
      (user-scoped encryption at %LOCALAPPDATA%\devops-e2e-state-backups\).
    - Supports -Restore <BackupFile> to decrypt and restore terraform.tfstate cleanly.
.EXAMPLE
    .\devops-infrastructure\scripts\backup-tfstate.ps1 -CleanPlan
.EXAMPLE
    .\devops-infrastructure\scripts\backup-tfstate.ps1 -Restore "$env:LOCALAPPDATA\devops-e2e-state-backups\terraform.tfstate.20261208.dpapi"
#>

[CmdletBinding()]
param(
    [string]$BackupDir = "$env:LOCALAPPDATA\devops-e2e-state-backups",
    [switch]$CleanPlan,
    [string]$Restore = ''
)

$ErrorActionPreference = 'Stop'
$infraDir = Split-Path $PSScriptRoot -Parent
$statePath = Join-Path $infraDir 'terraform.tfstate'

function Protect-FileAcl([string]$Path) {
    if (Test-Path $Path) {
        & icacls $Path /inheritance:r /grant:r "${env:USERNAME}:(F)" | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "icacls failed on $Path" }
        Write-Host "[OK] Restricted NTFS ACL strictly to ${env:USERNAME}: $(Split-Path $Path -Leaf)" -ForegroundColor Green
    }
}

if ($Restore) {
    if (-not (Test-Path $Restore)) { throw "Backup file not found: $Restore" }
    Add-Type -AssemblyName System.Security
    $encBytes = [IO.File]::ReadAllBytes($Restore)
    $plainBytes = [Security.Cryptography.ProtectedData]::Unprotect($encBytes, $null, [Security.Cryptography.DataProtectionScope]::CurrentUser)
    [IO.File]::WriteAllBytes($statePath, $plainBytes)
    Protect-FileAcl $statePath
    Write-Host "[OK] Restored decrypted Terraform state to $statePath" -ForegroundColor Green
    exit 0
}

if ($CleanPlan) {
    foreach ($p in @('tfplan', 'terraform.tfplan')) {
        $full = Join-Path $infraDir $p
        if (Test-Path $full) {
            Remove-Item $full -Force
            Write-Host "[OK] Removed stale plan artifact: $p" -ForegroundColor Yellow
        }
    }
}

foreach ($sensitive in @('terraform.tfstate', 'terraform.tfstate.backup', 'terraform.tfvars')) {
    Protect-FileAcl (Join-Path $infraDir $sensitive)
}

if (-not (Test-Path $statePath)) {
    Write-Warning "No local terraform.tfstate found at $statePath (nothing to back up)."
    exit 0
}

New-Item -ItemType Directory -Force -Path $BackupDir | Out-Null
Protect-FileAcl $BackupDir

Add-Type -AssemblyName System.Security
$plainBytes = [IO.File]::ReadAllBytes($statePath)
$encBytes = [Security.Cryptography.ProtectedData]::Protect($plainBytes, $null, [Security.Cryptography.DataProtectionScope]::CurrentUser)
$stamp = (Get-Date).ToUniversalTime().ToString('yyyyMMdd-HHmmssZ')
$outFile = Join-Path $BackupDir "terraform.tfstate.${stamp}.dpapi"
[IO.File]::WriteAllBytes($outFile, $encBytes)
Protect-FileAcl $outFile

Write-Host "[OK] Encrypted DPAPI state backup saved outside Git: $outFile ($([math]::Round((Get-Item $outFile).Length / 1KB, 1)) KB)" -ForegroundColor Green
