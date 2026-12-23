@echo off
setlocal enabledelayedexpansion
title Coir Mill - Android Emulator (Hostinger VPS)

echo =====================================================================
echo          Coir Mill - Android Emulator (Google Phone)
echo =====================================================================
echo  Backend:  https://api.am.veininfotech.com (Hostinger VPS)
echo  Database: Hostinger MariaDB (u528000132_ssms_db)
echo =====================================================================
echo.

REM 1. Configure Java Home (JDK 17)
if exist "%USERPROFILE%\scoop\apps\openjdk17\current" (
    set "JAVA_HOME=%USERPROFILE%\scoop\apps\openjdk17\current"
) else if exist "C:\Program Files\Android\Android Studio\jbr" (
    set "JAVA_HOME=C:\Program Files\Android\Android Studio\jbr"
) else if exist "C:\Program Files\Microsoft\jdk-17.0.21.21-hotspot" (
    set "JAVA_HOME=C:\Program Files\Microsoft\jdk-17.0.21.21-hotspot"
)

REM 2. Configure Android SDK
if exist "%LOCALAPPDATA%\Android\Sdk" (
    set "ANDROID_HOME=%LOCALAPPDATA%\Android\Sdk"
) else if exist "C:\Users\LENOVO\AppData\Local\Android\Sdk" (
    set "ANDROID_HOME=C:\Users\LENOVO\AppData\Local\Android\Sdk"
)
set "ANDROID_SDK_ROOT=%ANDROID_HOME%"

REM 3. Configure PATH
set "PATH=%JAVA_HOME%\bin;C:\src\flutter\bin;%USERPROFILE%\scoop\shims;%ANDROID_HOME%\platform-tools;%ANDROID_HOME%\emulator;%PATH%"

REM 4. Resolve AVD Name
cd /d "%~dp0"
set "AVD_NAME="
if exist "%USERPROFILE%\.android\avd\Medium_Phone_API_35.ini" (
    set "AVD_NAME=Medium_Phone_API_35"
) else if exist "%USERPROFILE%\.android\avd\Medium_Phone.ini" (
    set "AVD_NAME=Medium_Phone"
) else (
    for /f "tokens=*" %%a in ('"%ANDROID_HOME%\emulator\emulator.exe" -list-avds 2^>nul') do (
        if not defined AVD_NAME set "AVD_NAME=%%a"
    )
)
if not defined AVD_NAME set "AVD_NAME=Medium_Phone_API_35"

echo [1/2] Checking Android Emulator (!AVD_NAME!)...

REM Check if emulator is already running
set "EMULATOR_ID="
for /f "tokens=1" %%d in ('"%ANDROID_HOME%\platform-tools\adb.exe" devices 2^>nul ^| findstr /r "emulator-[0-9]*.*device"') do (
    set "EMULATOR_ID=%%d"
)

if defined EMULATOR_ID (
    echo [OK] Active Android Emulator detected: !EMULATOR_ID!
    goto ready_device
)

echo [INFO] Clearing stale lock files...
del /f /q "%USERPROFILE%\.android\avd\!AVD_NAME!.avd\*.lock" 2>nul

echo [INFO] Launching Android Emulator (!AVD_NAME!)...
start "Android Emulator" "%ANDROID_HOME%\emulator\emulator.exe" -avd !AVD_NAME!

echo [INFO] Waiting for emulator to connect to adb...
set /a RETRIES=0
:wait_adb
timeout /t 3 /nobreak > nul
set /a RETRIES+=1
for /f "tokens=1" %%d in ('"%ANDROID_HOME%\platform-tools\adb.exe" devices 2^>nul ^| findstr /r "emulator-[0-9]*.*device"') do (
    set "EMULATOR_ID=%%d"
)
if defined EMULATOR_ID goto wait_boot
if !RETRIES! geq 25 (
    echo [WARNING] Emulator took too long to connect. Checking for any connected Android device...
    goto ready_device
)
goto wait_adb

:wait_boot
echo [OK] Emulator connected (!EMULATOR_ID!). Waiting for Android system boot...
"%ANDROID_HOME%\platform-tools\adb.exe" -s !EMULATOR_ID! wait-for-device

echo [INFO] Waiting for Android OS to finish initializing...
set /a BOOT_RETRIES=0
:check_boot_completed
set "BOOT_DONE=0"
for /f "tokens=*" %%b in ('"%ANDROID_HOME%\platform-tools\adb.exe" -s !EMULATOR_ID! shell getprop sys.boot_completed 2^>nul') do (
    set "BOOT_DONE=%%b"
)
if "!BOOT_DONE!"=="1" goto ready_device
set /a BOOT_RETRIES+=1
if !BOOT_RETRIES! geq 30 goto ready_device
timeout /t 2 /nobreak > nul
goto check_boot_completed

:ready_device
if not defined EMULATOR_ID set "EMULATOR_ID=emulator-5554"

echo [INFO] Optimizing emulator UI animation speed...
"%ANDROID_HOME%\platform-tools\adb.exe" -s !EMULATOR_ID! shell "settings put global window_animation_scale 0; settings put global transition_animation_scale 0; settings put global animator_duration_scale 0" > nul 2>&1

echo [2/2] Starting Flutter App on Android Emulator (!EMULATOR_ID!)...
cd /d "%~dp0frontend"
start "Coir Mill - Frontend (Android)" cmd /k "flutter run -d !EMULATOR_ID!"

echo =====================================================================
echo System started successfully!
echo Frontend is launching on Android Emulator (!EMULATOR_ID!).
echo Connected to Hostinger VPS Backend (https://api.am.veininfotech.com)
echo =====================================================================
