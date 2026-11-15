@echo off
title NightFlix
cd /d "%~dp0"
start "" "%~dp0web\frontend\dist-electron\win-unpacked\NightFlix.exe"
exit
