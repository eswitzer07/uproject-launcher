@echo off
rem Rebuilds ..\UProjectLauncher.exe from UProjectLauncher.cs with the C# compiler that ships with Windows (.NET Framework 4).
set CSC=%WINDIR%\Microsoft.NET\Framework64\v4.0.30319\csc.exe
if not exist "%CSC%" set CSC=%WINDIR%\Microsoft.NET\Framework\v4.0.30319\csc.exe
"%CSC%" /nologo /target:winexe /optimize+ /win32icon:"%~dp0..\Launcher.ico" /win32manifest:"%~dp0UProjectLauncher.manifest" /out:"%~dp0..\UProjectLauncher.exe" /r:System.Windows.Forms.dll "%~dp0UProjectLauncher.cs"