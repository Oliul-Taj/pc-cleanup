@echo off
REM  cleanup - type "cleanup" in cmd or PowerShell (after install.bat), or double-click.
REM  No arguments = step by step: dry run first, then 1 (-User) / 2 (-All) / q.
REM  cleanup -DryRun | -User | -All | -Tracking | -Protect [-Apply] [-NoPrompt] [-NoChart]
set "PS=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"
if exist "%SystemRoot%\sysnative\WindowsPowerShell\v1.0\powershell.exe" set "PS=%SystemRoot%\sysnative\WindowsPowerShell\v1.0\powershell.exe"
"%PS%" -NoProfile -ExecutionPolicy Bypass -File "%~dp0cleanup-core.ps1" %*
