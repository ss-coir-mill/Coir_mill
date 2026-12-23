<#
.SYNOPSIS
    Safe Hostinger-only release stager & deployer for SSMS (zero GitHub or Render dependencies).

.DESCRIPTION
    Packages local backend/ and frontend/ source (plus an optional built Android APK),
    generates a SHA-256 checksum file, uploads the release bundle directly over SSH/SCP
    to /opt/ssms/releases/staged/ on Hostinger VPS (189.72.151.174), and either triggers
    /usr/local/sbin/ssms-safe-update deploy <bundle> or leaves it staged for in-app Update Now.
#>
param (
    [Parameter(Mandatory = $false)]
    [string]$HostingerHost = "189.72.151.174",

    [Parameter(Mandatory = $false)]
    [string]$Username = "root",

    [Parameter(Mandatory = $false)]
    [string]$SshKeyPath = "$env:USERPROFILE\.ssh\id_ed25519_ssms",

    [Parameter(Mandatory = $false)]
    [string]$ApkPath = "frontend\build\app\outputs\flutter-apk\app-release.apk",

    [Parameter(Mandatory = $false)]
    [switch]$StageOnly,

    [Parameter(Mandatory = $false)]
    [switch]$UploadApk
)

$ErrorActionPreference = "Stop"
$RepoRoot = $PSScriptRoot
Set-Location $RepoRoot

if (-not (Test-Path $SshKeyPath)) {
    throw "SSH key not found at '$SshKeyPath'. Configure key-based SSH before staging to Hostinger."
}

$Timestamp = Get-Date -Format "yyyyMMdd_HHmmss"
$BundleName = "ssms_release_$Timestamp.tar.gz"
$StageWork = Join-Path $env:TEMP "ssms_stage_$Timestamp"
$BundlePath = Join-Path $env:TEMP $BundleName
$ShaPath = "$BundlePath.sha256"

Write-Host "==========================================================" -ForegroundColor Cyan
Write-Host " SSMS Hostinger-Only Release Packager & Deployer" -ForegroundColor Cyan
Write-Host " Target: $Username@$HostingerHost (/opt/ssms/releases/staged/)" -ForegroundColor Cyan
Write-Host "==========================================================" -ForegroundColor Cyan

New-Item -ItemType Directory -Force -Path "$StageWork\backend", "$StageWork\frontend" | Out-Null

try {
    Write-Host "`n[1/4] Preparing clean source bundle (excluding venv, caches, uploads, secrets)..." -ForegroundColor Yellow
    robocopy "$RepoRoot\backend" "$StageWork\backend" /E /NFL /NDL /NJH /NJS /NP /XD venv .venv __pycache__ .pytest_cache uploads backups /XF *.pyc *.pyo *.env reset_execution_log.json | Out-Null
    if ($LASTEXITCODE -ge 8) { throw "robocopy backend failed with exit code $LASTEXITCODE" }

    robocopy "$RepoRoot\frontend" "$StageWork\frontend" /E /NFL /NDL /NJH /NJS /NP /XD build .dart_tool .gradle android\.gradle /XF *.log | Out-Null
    if ($LASTEXITCODE -ge 8) { throw "robocopy frontend failed with exit code $LASTEXITCODE" }

    if ($UploadApk -or (Test-Path $ApkPath)) {
        if (-not (Test-Path $ApkPath)) {
            throw "Requested -UploadApk, but APK was not found at '$ApkPath'."
        }
        Copy-Item -Force $ApkPath "$StageWork\SSMS_Account_Manager.apk"
        Write-Host " Included Android APK: $ApkPath" -ForegroundColor Green
    }

    tar -czf $BundlePath -C $StageWork .
    if ($LASTEXITCODE -ne 0) { throw "Failed to create tar.gz bundle." }

    $Hash = (Get-FileHash -Algorithm SHA256 $BundlePath).Hash.ToLowerInvariant()
    "$Hash  $BundleName" | Set-Content -Encoding Ascii -NoNewline $ShaPath
    Add-Content -Encoding Ascii -Path $ShaPath -Value "`n"

    Write-Host "`n[2/4] Uploading bundle + SHA-256 to Hostinger /opt/ssms/releases/staged/..." -ForegroundColor Yellow
    ssh -i $SshKeyPath -o BatchMode=yes "${Username}@${HostingerHost}" "mkdir -p /opt/ssms/releases/staged /opt/ssms/releases/apk && chown -R ssms:ssms /opt/ssms/releases"
    if ($LASTEXITCODE -ne 0) { throw "Failed preparing remote staging directory." }

    scp -i $SshKeyPath -o BatchMode=yes $BundlePath $ShaPath "${Username}@${HostingerHost}:/opt/ssms/releases/staged/"
    if ($LASTEXITCODE -ne 0) { throw "SCP upload failed." }

    ssh -i $SshKeyPath -o BatchMode=yes "${Username}@${HostingerHost}" "chown ssms:ssms /opt/ssms/releases/staged/${BundleName} /opt/ssms/releases/staged/${BundleName}.sha256"

    if ($StageOnly) {
        Write-Host "`n[3/4] Staged release '$BundleName' on Hostinger." -ForegroundColor Green
        Write-Host " You can now trigger 'Update Now' from SSMS (SuperAdmin) or run:" -ForegroundColor Gray
        Write-Host "   /usr/local/sbin/ssms-safe-update deploy $BundleName" -ForegroundColor White
    }
    else {
        Write-Host "`n[3/4] Executing Hostinger safe deploy & verification..." -ForegroundColor Yellow
        ssh -i $SshKeyPath -o BatchMode=yes -o ServerAliveInterval=20 -o ServerAliveCountMax=12 "${Username}@${HostingerHost}" "/usr/local/sbin/ssms-safe-update deploy ${BundleName}"
        if ($LASTEXITCODE -ne 0) { throw "Hostinger ssms-safe-update deploy failed (automatic rollback protects production)." }
    }

    Write-Host "`n[4/4] Verifying Hostinger public health..." -ForegroundColor Yellow
    $health = Invoke-RestMethod -Uri "https://api.am.veininfotech.com/health" -TimeoutSec 10
    Write-Host " API Health: $($health | ConvertTo-Json -Compress)" -ForegroundColor Green
}
finally {
    if (Test-Path $StageWork) { Remove-Item -Recurse -Force $StageWork }
    if (Test-Path $BundlePath) { Remove-Item -Force $BundlePath }
    if (Test-Path $ShaPath) { Remove-Item -Force $ShaPath }
}
