@echo off
title Coir Mill - Launcher

echo =====================================================================
echo                     Starting Coir Mill System
echo =====================================================================

REM Ensure Flutter, Java 17, Python 3.12, and Android SDK are in PATH
set "JAVA_HOME=C:\Program Files\Microsoft\jdk-17.0.21.21-hotspot"
set "PATH=%JAVA_HOME%\bin;C:\src\flutter\bin;C:\Users\LENOVO\AppData\Local\Programs\Python\Python312;C:\Users\LENOVO\AppData\Local\Programs\Python\Python312\Scripts;C:\Users\LENOVO\AppData\Local\Android\Sdk\platform-tools;C:\Users\LENOVO\AppData\Local\Android\Sdk\emulator;%PATH%"
set "ANDROID_HOME=C:\Users\LENOVO\AppData\Local\Android\Sdk"
set "ANDROID_SDK_ROOT=C:\Users\LENOVO\AppData\Local\Android\Sdk"

echo [1/3] Starting Backend API Server - FastAPI...
cd /d "%~dp0backend"
start "Coir Mill - Backend" cmd /k ".\venv\Scripts\activate.bat && python -m uvicorn main:app --reload --host 0.0.0.0 --port 8000"

echo [2/3] Checking Android Emulator (Medium_Phone)...
cd /d "%~dp0"
set TARGET_DEVICE=web

REM Check if emulator is already running and active
"%ANDROID_HOME%\platform-tools\adb.exe" devices 2>nul | findstr /r "emulator-[0-9]*.*device" > nul
if not errorlevel 1 (
    echo [OK] Active Android Emulator already detected!
    goto device_ready
)

REM If not running, clear any stale locks and launch the emulator in a visible window
if exist "%ANDROID_HOME%\emulator\emulator.exe" (
    echo [INFO] Clearing any stale lock files...
    del /f /q "%USERPROFILE%\.android\avd\Medium_Phone.avd\*.lock" 2>nul
    
    echo [INFO] Launching Android Emulator (Medium_Phone) in a visible window...
    start "Android Emulator" "%ANDROID_HOME%\emulator\emulator.exe" -avd Medium_Phone
    
    echo [INFO] Waiting for emulator to connect to adb...
    set /a RETRIES=0
    :wait_adb
    timeout /t 3 /nobreak > nul
    set /a RETRIES+=1
    "%ANDROID_HOME%\platform-tools\adb.exe" devices 2>nul | findstr /r "emulator-[0-9]*.*device" > nul
    if not errorlevel 1 goto wait_boot
    if %RETRIES% geq 10 goto check_any_device
    goto wait_adb

    :wait_boot
    echo [OK] Emulator connected! Waiting for Android system to boot...
    "%ANDROID_HOME%\platform-tools\adb.exe" wait-for-device
    goto device_ready
)

:check_any_device
REM Check if any physical Android phone is connected
"%ANDROID_HOME%\platform-tools\adb.exe" devices 2>nul | findstr /r "device$" > nul
if not errorlevel 1 goto device_ready

echo [INFO] Android Emulator or phone not detected.
echo [INFO] Defaulting to Web view in your browser.
goto start_frontend

:device_ready
echo [OK] Active Android device ready!
echo [INFO] Forwarding backend API port 8000 to device...
"%ANDROID_HOME%\platform-tools\adb.exe" reverse tcp:8000 tcp:8000 > nul 2>&1
echo [INFO] Optimizing emulator UI performance...
"%ANDROID_HOME%\platform-tools\adb.exe" shell "settings put global window_animation_scale 0; settings put global transition_animation_scale 0; settings put global animator_duration_scale 0" > nul 2>&1
set TARGET_DEVICE=android

:start_frontend
if "%TARGET_DEVICE%"=="android" (
    echo [3/3] Starting Frontend App on Android Emulator...
    cd /d "%~dp0frontend"
    start "Coir Mill - Frontend" cmd /k "flutter run -d emulator-5554"
) else (
    echo [3/3] Opening Coir Mill App in your default Browser...
    timeout /t 2 /nobreak > nul
    start http://localhost:8000/
)

echo =====================================================================
echo System started!
echo Backend API Docs: http://127.0.0.1:8000/docs
echo =====================================================================
