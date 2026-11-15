$InstallDir = "$env:LOCALAPPDATA\Programs\NightFlix"
$SourceDir = "C:\Users\CARLVYN\Desktop\NightFlix\OneDrive\Desktop\movie_bot\web\frontend\dist-electron\win-unpacked"
$DesktopShortcut = "C:\Users\CARLVYN\Desktop\NightFlix.lnk"
$StartMenuDir = "$env:APPDATA\Microsoft\Windows\Start Menu\Programs"
$StartMenuShortcut = "$StartMenuDir\NightFlix.lnk"

Write-Host "Installing NightFlix to $InstallDir..."

# 1. Ensure target directory exists
if (-not (Test-Path $InstallDir)) {
    New-Item -ItemType Directory -Path $InstallDir -Force | Out-Null
}

# 2. Copy application files
Write-Host "Copying application binaries and resources..."
Copy-Item -Path "$SourceDir\*" -Destination $InstallDir -Recurse -Force

# 3. Create Desktop Shortcut
Write-Host "Creating Desktop shortcut at $DesktopShortcut..."
$WshShell = New-Object -ComObject WScript.Shell
$Shortcut = $WshShell.CreateShortcut($DesktopShortcut)
$Shortcut.TargetPath = "$InstallDir\NightFlix.exe"
$Shortcut.WorkingDirectory = $InstallDir
$Shortcut.IconLocation = "$InstallDir\NightFlix.exe,0"
$Shortcut.Description = "NightFlix - Watch & Download Movies, Anime & Series"
$Shortcut.Save()

# 4. Create Start Menu Shortcut
if (Test-Path $StartMenuDir) {
    Write-Host "Creating Start Menu shortcut at $StartMenuShortcut..."
    $SmShortcut = $WshShell.CreateShortcut($StartMenuShortcut)
    $SmShortcut.TargetPath = "$InstallDir\NightFlix.exe"
    $SmShortcut.WorkingDirectory = $InstallDir
    $SmShortcut.IconLocation = "$InstallDir\NightFlix.exe,0"
    $SmShortcut.Description = "NightFlix - Watch & Download Movies, Anime & Series"
    $SmShortcut.Save()
}

# 5. Create Uninstaller script
$UninstallScript = @"
@echo off
title NightFlix Uninstaller
echo Uninstalling NightFlix...
taskkill /F /IM NightFlix.exe 2>nul
del /F /Q "$DesktopShortcut" 2>nul
del /F /Q "$StartMenuShortcut" 2>nul
reg delete "HKCU\Software\Microsoft\Windows\CurrentVersion\Uninstall\NightFlix" /f 2>nul
echo Removing installed files...
timeout /t 2 /nobreak >nul
rmdir /S /Q "$InstallDir" 2>nul
echo NightFlix has been successfully uninstalled.
pause
"@
Set-Content -Path "$InstallDir\Uninstall.bat" -Value $UninstallScript -Force

# 6. Register in Windows Registry (Add/Remove Programs)
$RegPath = "HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall\NightFlix"
if (-not (Test-Path $RegPath)) {
    New-Item -Path $RegPath -Force | Out-Null
}
Set-ItemProperty -Path $RegPath -Name "DisplayName" -Value "NightFlix"
Set-ItemProperty -Path $RegPath -Name "DisplayVersion" -Value "0.0.4"
Set-ItemProperty -Path $RegPath -Name "Publisher" -Value "NightFlix"
Set-ItemProperty -Path $RegPath -Name "DisplayIcon" -Value "$InstallDir\NightFlix.exe,0"
Set-ItemProperty -Path $RegPath -Name "InstallLocation" -Value $InstallDir
Set-ItemProperty -Path $RegPath -Name "UninstallString" -Value "`"$InstallDir\Uninstall.bat`""

Write-Host "NightFlix installed successfully on Desktop and Start Menu!"
