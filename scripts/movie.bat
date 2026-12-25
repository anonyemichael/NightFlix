@echo off
setlocal

set "SCRIPT_PATH=%~dp0..\services\backend\movie_bot.py"

if not exist "%SCRIPT_PATH%" (
    echo Error: movie_bot.py not found at %SCRIPT_PATH%
    exit /b 1
)

if exist "%~dp0..\services\backend\.venv\Scripts\python.exe" (
    "%~dp0..\services\backend\.venv\Scripts\python.exe" "%SCRIPT_PATH%" %*
) else (
    py "%SCRIPT_PATH%" %*
)
endlocal
