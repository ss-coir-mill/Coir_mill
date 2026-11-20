@echo off
setlocal enabledelayedexpansion
title Coir Mill - Master Launcher

echo =====================================================================
echo                    Coir Mill Management System
echo =====================================================================
echo.
echo  Cloud Backend:  https://coir-mill.onrender.com
echo  Cloud Database: Hostinger MySQL (srv1493.hstgr.io)
echo.
echo Please select how you want to run the application:
echo.
echo   [1] Android Emulator (Google Phone - Medium_Phone_API_35)
echo   [2] Google Chrome (Web Browser)
echo.
echo   [3] (Optional) Local FastAPI Backend Only (for offline development)
echo.
echo =====================================================================
set /p "CHOICE=Enter choice [1 or 2] (Press Enter for 1): "

if "%CHOICE%"=="" set CHOICE=1

if "%CHOICE%"=="1" (
    call "%~dp0run_android.bat"
) else if "%CHOICE%"=="2" (
    call "%~dp0run_chrome.bat"
) else if "%CHOICE%"=="3" (
    echo Starting Local Backend Server...
    cd /d "%~dp0backend"
    start "Coir Mill - Backend" cmd /k ".\venv\Scripts\activate.bat && python -m uvicorn main:app --reload --host 0.0.0.0 --port 8000"
) else (
    echo Invalid choice "%CHOICE%". Running Android Emulator...
    call "%~dp0run_android.bat"
)
