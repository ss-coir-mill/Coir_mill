@echo off
setlocal enabledelayedexpansion
title Coir Mill - Web Launcher (Chrome)

echo =====================================================================
echo                Coir Mill System - Google Chrome
echo =====================================================================
echo  Backend:  https://api.am.veininfotech.com (Hostinger VPS)
echo  Database: Hostinger MariaDB (u528000132_ssms_db)
echo =====================================================================

REM 1. Configure Java Home (JDK 17)
if exist "%USERPROFILE%\scoop\apps\openjdk17\current" (
    set "JAVA_HOME=%USERPROFILE%\scoop\apps\openjdk17\current"
) else if exist "C:\Program Files\Android\Android Studio\jbr" (
    set "JAVA_HOME=C:\Program Files\Android\Android Studio\jbr"
) else if exist "C:\Program Files\Microsoft\jdk-17.0.21.21-hotspot" (
    set "JAVA_HOME=C:\Program Files\Microsoft\jdk-17.0.21.21-hotspot"
)

REM 2. Configure PATH
set "PATH=%JAVA_HOME%\bin;C:\src\flutter\bin;%USERPROFILE%\scoop\shims;%PATH%"

REM 3. Start Flutter Web in Google Chrome
echo Launching Flutter App in Google Chrome...
cd /d "%~dp0frontend"
start "Coir Mill - Frontend (Chrome)" cmd /k "flutter run -d chrome --web-port 3000 --dart-define=API_URL=https://api.am.veininfotech.com"

echo =====================================================================
echo System starting!
echo Flutter Web will automatically open in Google Chrome on port 3000.
echo Connected to Hostinger VPS Backend (https://api.am.veininfotech.com)
echo =====================================================================

