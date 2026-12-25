@echo off
REM Movie Bot - Global CLI Wrapper
REM This script allows you to run "movie bot" from anywhere

setlocal

REM Set the path to the Python script
set "SCRIPT_PATH=%~dp0..\services\backend\movie_bot.py"

REM Check if the script exists
if not exist "%SCRIPT_PATH%" (
    echo Error: movie_bot.py not found at %SCRIPT_PATH%
    pause
    exit /b 1
)

REM Run the Python script with all arguments
if exist "%~dp0..\services\backend\.venv\Scripts\python.exe" (
    "%~dp0..\services\backend\.venv\Scripts\python.exe" "%SCRIPT_PATH%" %*
) else (
    py "%SCRIPT_PATH%" %*
)

endlocal