@echo off
rem ue - command line for the shared Unreal project launcher. Run "ue help". Put this folder on PATH to use it anywhere.
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0ue.ps1" %*
exit /b %ERRORLEVEL%