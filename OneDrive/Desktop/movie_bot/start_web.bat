@echo off
REM Start the React Frontend in the background
cd /d "%~dp0web\frontend"
start "" /b npm run dev

REM Start the FastAPI Backend in the background
cd /d "%~dp0"
start "" /b python -m uvicorn web.backend.api:app --host 127.0.0.1 --port 8000
