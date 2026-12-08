<#
.SYNOPSIS
    Opens all DevOps E2E Platform interfaces securely over a single encrypted SSH tunnel.
.DESCRIPTION
    - Auto-discovers the current EC2 public IPv4 address from AWS (handles IP changes after stop/start).
    - Optionally starts the EC2 instance if stopped (-AutoStart).
    - Opens one background encrypted SSH tunnel forwarding:
        * http://localhost:8888  -> Centralized Project Control Center (127.0.0.1:8888, never publicly exposed)
        * http://localhost:8080  -> Jenkins CI (127.0.0.1:8080)
        * https://localhost:8443 -> Argo CD GitOps UI (127.0.0.1:30443)
        * http://localhost:3000  -> Grafana Monitoring (127.0.0.1:30300, never publicly exposed)
        * http://localhost:30080 -> DEV Application (127.0.0.1:30080)
        * http://localhost:30081 -> QA Application (127.0.0.1:30081)
        * http://localhost:30082 -> PRD Application (127.0.0.1:30082)
    - Launches the Centralized Control Center in your default browser (or all UIs with -OpenAll).
    - Use .\scripts\open-lab.ps1 -Close to cleanly stop the background SSH tunnel.
.EXAMPLE
    .\scripts\open-lab.ps1
.EXAMPLE
    .\scripts\open-lab.ps1 -AutoStart -OpenAll
.EXAMPLE
    .\scripts\open-lab.ps1 -Close
#>

[CmdletBinding()]
param(
    [string]$Region = 'eu-north-1',
    [string]$SshKey = "$env:USERPROFILE\.ssh\devops-e2e",
    [switch]$AutoStart,
    [switch]$OpenAll,
    [switch]$NoBrowser,
    [switch]$Close
)

$ErrorActionPreference = 'Stop'
$env:Path = [Environment]::GetEnvironmentVariable('Path', 'Machine') + ';' + [Environment]::GetEnvironmentVariable('Path', 'User')

$infraDir = Split-Path $PSScriptRoot -Parent
$pidFile  = Join-Path $env:TEMP 'devops-e2e-ssh-tunnel.pid'

function Stop-ExistingTunnel {
    if (Test-Path $pidFile) {
        $oldPid = (Get-Content -Raw $pidFile).Trim()
        if ($oldPid -match '^\d+$') {
            $proc = Get-Process -Id ([int]$oldPid) -ErrorAction SilentlyContinue
            if ($proc -and $proc.ProcessName -eq 'ssh') {
                Stop-Process -Id $proc.Id -Force -ErrorAction SilentlyContinue
                Write-Host "[OK] Closed previous SSH tunnel (PID $oldPid)." -ForegroundColor Yellow
            }
        }
        Remove-Item $pidFile -Force -ErrorAction SilentlyContinue
    }
}

if ($Close) {
    Stop-ExistingTunnel
    Write-Host "SSH tunnel closed." -ForegroundColor Green
    exit 0
}

if (-not (Test-Path $SshKey)) {
    throw "SSH key not found at $SshKey."
}

Push-Location $infraDir
try {
    $instanceId = (terraform output -raw instance_id).Trim()
    if (-not $instanceId) { throw "Could not read instance_id from Terraform state." }

    $state = (aws ec2 describe-instances --region $Region --instance-ids $instanceId --query 'Reservations[0].Instances[0].State.Name' --output text).Trim()
    if ($state -ne 'running') {
        if ($AutoStart) {
            Write-Host "EC2 instance $instanceId is '$state' -> invoking start-lab.ps1..." -ForegroundColor Yellow
            & (Join-Path $PSScriptRoot 'start-lab.ps1') -Region $Region -SshKey $SshKey
        } else {
            Write-Warning "EC2 instance $instanceId is currently '$state'. Run '.\devops-infrastructure\scripts\start-lab.ps1' first (or pass -AutoStart)."
            exit 1
        }
    }

    $publicIp = (aws ec2 describe-instances --region $Region --instance-ids $instanceId --query 'Reservations[0].Instances[0].PublicIpAddress' --output text).Trim()
    if (-not $publicIp -or $publicIp -eq 'None') {
        throw "EC2 instance $instanceId has no public IPv4 address."
    }

    Stop-ExistingTunnel

    Write-Host "=== Opening Encrypted SSH Tunnel to $publicIp ($instanceId) ===" -ForegroundColor Cyan
    $sshArgs = @(
        '-N',
        '-o', 'ExitOnForwardFailure=yes',
        '-o', 'ServerAliveInterval=30',
        '-o', 'ServerAliveCountMax=3',
        '-o', 'StrictHostKeyChecking=accept-new',
        '-i', $SshKey,
        '-L', '127.0.0.1:8888:127.0.0.1:8888',
        '-L', '127.0.0.1:8080:127.0.0.1:8080',
        '-L', '127.0.0.1:8443:127.0.0.1:30443',
        '-L', '127.0.0.1:3000:127.0.0.1:30300',
        '-L', '127.0.0.1:30080:127.0.0.1:30080',
        '-L', '127.0.0.1:30081:127.0.0.1:30081',
        '-L', '127.0.0.1:30082:127.0.0.1:30082',
        "ubuntu@$publicIp"
    )
    $proc = Start-Process -FilePath 'ssh.exe' -ArgumentList $sshArgs -WindowStyle Hidden -PassThru
    Set-Content -Path $pidFile -Value $proc.Id -NoNewline

    # Wait until tunnel responds on localhost:8888 or localhost:30080
    $ready = $false
    for ($i = 1; $i -le 20; $i++) {
        if ($proc.HasExited) {
            throw "SSH tunnel exited unexpectedly (code $($proc.ExitCode)). Verify your public IP matches allowed_cidr via .\scripts\start-lab.ps1."
        }
        try {
            $resp = Invoke-WebRequest -Uri 'http://127.0.0.1:8888/api/health' -UseBasicParsing -TimeoutSec 2
            if ($resp.StatusCode -eq 200) { $ready = $true; break }
        } catch {
            Start-Sleep -Milliseconds 500
        }
    }

    if (-not $ready) {
        Write-Warning "Tunnel is active (PID $($proc.Id)), though Control Center on :8888 did not answer within 10s."
    } else {
        Write-Host "[OK] Secure SSH tunnel active (PID $($proc.Id)) -> Control Center verified HTTP 200!" -ForegroundColor Green
    }

    Write-Host "`n=== DevOps E2E Platform - Secure Localhost Interfaces ===" -ForegroundColor Green
    Write-Host "  Centralized Control Center : http://localhost:8888" -ForegroundColor Cyan
    Write-Host "  Jenkins CI                 : http://localhost:8080/job/devops-app-ci/"
    Write-Host "  Argo CD GitOps             : https://localhost:8443"
    Write-Host "  Grafana Overview           : http://localhost:3000/d/devops-platform-overview"
    Write-Host "  Grafana Python App Metrics : http://localhost:3000/d/python-app-metrics"
    Write-Host "  DEV Application            : http://localhost:30080"
    Write-Host "  QA  Application            : http://localhost:30081"
    Write-Host "  PRD Application            : http://localhost:30082"
    Write-Host "`nTo close the tunnel later: .\devops-infrastructure\scripts\open-lab.ps1 -Close" -ForegroundColor Yellow

    if (-not $NoBrowser) {
        Start-Process 'http://localhost:8888'
        if ($OpenAll) {
            Start-Process 'http://localhost:8080/job/devops-app-ci/'
            Start-Process 'https://localhost:8443'
            Start-Process 'http://localhost:3000/d/devops-platform-overview'
            Start-Process 'http://localhost:30080'
            Start-Process 'http://localhost:30081'
            Start-Process 'http://localhost:30082'
        }
    }
} finally {
    Pop-Location
}
