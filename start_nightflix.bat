@echo off
title NightFlix with Integrated Movie Engine
echo ========================================================
echo   NightFlix + Integrated High-Speed Movie Engine
echo ========================================================

cd /d "%~dp0"
echo [*] Starting NightFlix Web and API Backend...
call scripts\start_web.bat

echo [*] Opening NightFlix in Browser...
timeout /t 3 >nul
start http://localhost:5173

echo [✓] NightFlix is running!
pause
