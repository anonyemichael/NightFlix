@echo off
title NightFlix with Integrated Movie Engine
echo ========================================================
echo   NightFlix + Integrated High-Speed Movie Engine
echo ========================================================

cd /d "%~dp0OneDrive\Desktop\movie_bot"
echo [*] Starting NightFlix Web and API Backend...
call start_web.bat

echo [*] Opening NightFlix in Browser...
timeout /t 3 >nul
start http://localhost:5173

echo [✓] NightFlix is running!
pause
