Write-Host "=====================================================================" -ForegroundColor Cyan
Write-Host "                    Starting Coir Mill System                        " -ForegroundColor Cyan
Write-Host "=====================================================================" -ForegroundColor Cyan
Write-Host " Backend API:    https://api.am.veininfotech.com (Hostinger VPS)" -ForegroundColor Green
Write-Host " Cloud Database: Hostinger MariaDB (u528000132_ssms_db)" -ForegroundColor Green
Write-Host "=====================================================================" -ForegroundColor Cyan

# 1. Resolve Java Home (JDK 17)
$javaHome = "$env:USERPROFILE\scoop\apps\openjdk17\current"
if (-not (Test-Path $javaHome)) {
    $javaHome = "C:\Program Files\Android\Android Studio\jbr"
}
if (-not (Test-Path $javaHome)) {
    $javaHome = "C:\Program Files\Microsoft\jdk-17.0.21.21-hotspot"
}

# 2. Resolve Android SDK
$androidSdk = "$env:LOCALAPPDATA\Android\Sdk"
if (-not (Test-Path $androidSdk)) {
    $androidSdk = "C:\Users\LENOVO\AppData\Local\Android\Sdk"
}
$androidTools = "$androidSdk\platform-tools"
$androidEmulator = "$androidSdk\emulator"

# 3. Resolve Flutter & Scoop
$flutterBin = "C:\src\flutter\bin"
$scoopShims = "$env:USERPROFILE\scoop\shims"

# 4. Configure session environment
$env:JAVA_HOME = $javaHome
$env:ANDROID_HOME = $androidSdk
$env:ANDROID_SDK_ROOT = $androidSdk
$env:PATH = "$javaHome\bin;$flutterBin;$scoopShims;$androidTools;$androidEmulator;$env:PATH"

$root = $PSScriptRoot

Write-Host "Select execution target:" -ForegroundColor Yellow
Write-Host "  [1] Android Emulator (Google Phone - Medium_Phone_API_35)"
Write-Host "  [2] Google Chrome (Web Browser)"
Write-Host ""
Write-Host "  [3] (Optional) Local FastAPI Backend Only (for offline development)"
$choice = Read-Host "Enter choice [1 or 2] (Default is 1)"
if ([string]::IsNullOrWhiteSpace($choice)) { $choice = "1" }

if ($choice -eq "2") {
    Write-Host "Starting Frontend in Google Chrome..." -ForegroundColor Yellow
    Start-Process cmd.exe -ArgumentList "/k", "cd /d `"$root\frontend`" && flutter run -d chrome --web-port 3000 --dart-define=API_URL=https://api.am.veininfotech.com"
    Write-Host "Frontend opening in Chrome on port 3000 connected to Hostinger VPS!" -ForegroundColor Green
    exit
}

if ($choice -eq "3") {
    Write-Host "Starting Local Backend Server (FastAPI)..." -ForegroundColor Yellow
    $pyPath = "$env:LOCALAPPDATA\Programs\Python\Python312"
    $env:PATH = "$pyPath;$pyPath\Scripts;$env:PATH"
    Start-Process cmd.exe -ArgumentList "/k", "cd /d `"$root\backend`" && .\venv\Scripts\activate.bat && python -m uvicorn main:app --reload --host 0.0.0.0 --port 8000"
    Write-Host "Local Backend running on http://127.0.0.1:8000" -ForegroundColor Green
    exit
}

# Android Emulator Flow
Write-Host "[1/2] Checking Android Emulator..." -ForegroundColor Yellow
$adbExe = "$androidTools\adb.exe"
$emulatorExe = "$androidEmulator\emulator.exe"

$avdName = "Medium_Phone"
if (Test-Path "$env:USERPROFILE\.android\avd\Medium_Phone_API_35.ini") {
    $avdName = "Medium_Phone_API_35"
}

$adbDevices = & $adbExe devices 2>&1
$matchedEmulator = ""
if ($adbDevices -match "emulator-\d+\s+device") {
    $matchedEmulator = ($matches[0] -split '\s+')[0]
    Write-Host "[OK] Active Android Emulator already detected: $matchedEmulator" -ForegroundColor Green
} else {
    if (Test-Path $emulatorExe) {
        Write-Host "[INFO] Clearing stale lock files..." -ForegroundColor Cyan
        Remove-Item "$env:USERPROFILE\.android\avd\$avdName.avd\*.lock" -Force -ErrorAction SilentlyContinue
        
        Write-Host "[INFO] Launching Android Emulator ($avdName)..." -ForegroundColor Cyan
        Start-Process $emulatorExe -ArgumentList "-avd $avdName"
        
        Write-Host "[INFO] Waiting for emulator to connect to adb..." -ForegroundColor Cyan
        $retries = 0
        while ($retries -lt 25) {
            Start-Sleep -Seconds 3
            $retries++
            $adbDevices = & $adbExe devices 2>&1
            if ($adbDevices -match "emulator-\d+\s+device") {
                $matchedEmulator = ($matches[0] -split '\s+')[0]
                Write-Host "[OK] Android Emulator connected successfully: $matchedEmulator" -ForegroundColor Green
                break
            }
        }
    }
}

if (-not $matchedEmulator) {
    $matchedEmulator = "emulator-5554"
}

# Wait for Android OS initialization
Write-Host "[INFO] Waiting for Android OS to finish initializing..." -ForegroundColor Cyan
$bootRetries = 0
while ($bootRetries -lt 30) {
    $bootDone = (& $adbExe -s $matchedEmulator shell getprop sys.boot_completed 2>&1).Trim()
    if ($bootDone -eq "1") { break }
    Start-Sleep -Seconds 2
    $bootRetries++
}

# Optimize animations
& $adbExe -s $matchedEmulator shell "settings put global window_animation_scale 0; settings put global transition_animation_scale 0; settings put global animator_duration_scale 0" > $null 2>&1

Write-Host "[2/2] Starting Flutter App on Android Emulator ($matchedEmulator)..." -ForegroundColor Yellow
Start-Process cmd.exe -ArgumentList "/k", "cd /d `"$root\frontend`" && flutter run -d $matchedEmulator"

Write-Host "Frontend running on Android Emulator!" -ForegroundColor Green
Write-Host "Connected to Hostinger VPS Backend (https://api.am.veininfotech.com)!" -ForegroundColor Green
