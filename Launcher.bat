@echo off
rem Opens the UProject Launcher window. Optional: Launcher.bat -Project <name>
rem Prefers UProjectLauncher.exe (own icon, no console); falls back to PowerShell directly.
if exist "%~dp0UProjectLauncher.exe" (
    start "" "%~dp0UProjectLauncher.exe" %*
) else (
    start "" powershell -NoProfile -STA -ExecutionPolicy Bypass -WindowStyle Hidden -File "%~dp0LauncherGui.ps1" %*
)
