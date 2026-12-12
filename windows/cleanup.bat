@echo off
REM  cleanup - type "cleanup" in cmd or PowerShell (after install.bat), or double-click.
REM  No arguments = step by step: dry run first, then 1 (-User) / 2 (-All) / q.
REM  cleanup -DryRun | -User | -All [-NoPrompt] [-RebuildSearchIndex] [-NoChart]
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0cleanup-core.ps1" %*
REM keep the window open when started by double-click from Explorer
pause
