@echo off
REM  Cleanup.bat - one-click launcher (self-elevates through UAC, uses 64-bit PowerShell)
set "PS=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
if exist "%SystemRoot%\sysnative\WindowsPowerShell\v1.0\powershell.exe" set "PS=%SystemRoot%\sysnative\WindowsPowerShell\v1.0\powershell.exe"
net session >nul 2>&1
if %errorlevel% neq 0 (
  "%PS%" -NoProfile -Command "Start-Process -FilePath '%PS%' -Verb RunAs -ArgumentList '-NoProfile -ExecutionPolicy Bypass -File "%~dp0cleanup-core.ps1" %*'"
  exit /b
)
"%PS%" -NoProfile -ExecutionPolicy Bypass -File "%~dp0cleanup-core.ps1" %*
pause
