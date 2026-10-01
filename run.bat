@echo off
echo ==== Starting Backend ====
cd backend
start cmd /k ".\venv\Scripts\activate && uvicorn main:app --reload --host 127.0.0.1 --port 8000"

echo ==== Starting Frontend ====
cd ..
echo Checking for running emulator...
call flutter devices | findstr "emulator" > nul
if "%ERRORLEVEL%"=="0" (
    echo Emulator is already running.
) else (
    echo Launching Emulator...
    call flutter emulators --launch Medium_Phone_API_35
    echo Waiting for emulator to boot...
    timeout /t 10 /nobreak
)
cd frontend
start cmd /k "flutter run -d android"
