@echo off
rem blade - launcher for cmd.exe: runs the blade.ps1 next to this file with PowerShell 7.
rem To get the "blade" command in every console, run install.ps1.
setlocal
where pwsh >nul 2>nul
if errorlevel 1 (
  echo blade necesita PowerShell 7. Instalalo con:  winget install Microsoft.PowerShell
  exit /b 9009
)
pwsh -NoLogo -NoProfile -File "%~dp0blade.ps1" %*
exit /b %ERRORLEVEL%
