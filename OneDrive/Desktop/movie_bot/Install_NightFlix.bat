@echo off
title NightFlix Installer
echo ========================================================
echo             Installing NightFlix to Desktop
echo ========================================================
echo.
powershell.exe -ExecutionPolicy Bypass -File "%~dp0web\frontend\scripts\install.ps1"
echo.
echo [DONE] NightFlix has been installed to your Desktop and Start Menu!
echo You can now launch NightFlix directly from the desktop shortcut.
echo.
pause
