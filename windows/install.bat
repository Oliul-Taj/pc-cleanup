@echo off
REM  install.bat - makes "cleanup" work in every cmd / PowerShell window.
REM  Copies the tool to C:\Tools\cleanup, adds that folder to the system PATH,
REM  and adds a Cleanup entry to the Start Menu (no Desktop shortcut).
REM  Uninstall:  install.bat /uninstall
net session >nul 2>&1
if errorlevel 1 (
  if /i "%~1"=="/uninstall" (
    powershell -NoProfile -Command "Start-Process -FilePath '%~f0' -ArgumentList '/uninstall' -Verb RunAs"
  ) else (
    powershell -NoProfile -Command "Start-Process -FilePath '%~f0' -Verb RunAs"
  )
  exit /b
)
set "DEST=C:\Tools\cleanup"
if /i "%~1"=="/uninstall" goto uninstall
if not exist "%DEST%" mkdir "%DEST%"
copy /Y "%~dp0cleanup-core.ps1" "%DEST%\" >nul
if exist "%~dp0tracking-cleanup.ps1" copy /Y "%~dp0tracking-cleanup.ps1" "%DEST%\" >nul
if exist "%~dp0protect-cleanup.ps1" copy /Y "%~dp0protect-cleanup.ps1" "%DEST%\" >nul
if exist "%~dp0remove-ccleaner.ps1" copy /Y "%~dp0remove-ccleaner.ps1" "%DEST%\" >nul
if exist "%~dp0malware-fix.ps1" copy /Y "%~dp0malware-fix.ps1" "%DEST%\" >nul
if exist "%~dp0protect-rules.json" copy /Y "%~dp0protect-rules.json" "%DEST%\" >nul
if exist "%~dp0..\rules\protect-rules.json" copy /Y "%~dp0..\rules\protect-rules.json" "%DEST%\" >nul
copy /Y "%~dp0cleanup.cmd" "%DEST%\" >nul
if exist "%~dp0cleanup.bat" copy /Y "%~dp0cleanup.bat" "%DEST%\" >nul
if exist "%~dp0README.txt" copy /Y "%~dp0README.txt" "%DEST%\" >nul
powershell -NoProfile -ExecutionPolicy Bypass -Command "Get-ChildItem -LiteralPath '%DEST%' | Unblock-File; $d='%DEST%'; $p=[Environment]::GetEnvironmentVariable('Path','Machine'); if (($p -split ';') -notcontains $d) { [Environment]::SetEnvironmentVariable('Path', ($p.TrimEnd(';') + ';' + $d), 'Machine'); Write-Host ('Added ' + $d + ' to the system PATH') } else { Write-Host ('PATH already contains ' + $d) }"
echo.
echo Installed to %DEST%.  Open a NEW terminal (cmd or PowerShell) and type:  cleanup
REM  Start Menu entry (never a Desktop shortcut). Written by PowerShell so the
REM  backslashes in the path are kept and the file gets Windows CRLF line endings.
powershell -NoProfile -ExecutionPolicy Bypass -Command "$sm = Join-Path $env:ProgramData 'Microsoft\Windows\Start Menu\Programs\Cleanup.bat'; $t = '%DEST%\cleanup.bat'; [IO.File]::WriteAllText($sm, ('@echo off' + [char]13 + [char]10 + 'call "' + $t + '" %*' + [char]13 + [char]10), [Text.Encoding]::ASCII); Write-Host ('Start Menu entry: ' + $sm)"
pause
exit /b

:uninstall
powershell -NoProfile -ExecutionPolicy Bypass -Command "$d='%DEST%'; $p=[Environment]::GetEnvironmentVariable('Path','Machine'); $n=(($p -split ';') | Where-Object { $_ -and $_ -ne $d }) -join ';'; [Environment]::SetEnvironmentVariable('Path', $n, 'Machine'); Write-Host ('Removed ' + $d + ' from the system PATH')"
if exist "%DEST%" rmdir /s /q "%DEST%"
if exist "%ProgramData%\Microsoft\Windows\Start Menu\Programs\Cleanup.bat" del /q "%ProgramData%\Microsoft\Windows\Start Menu\Programs\Cleanup.bat"
echo Uninstalled.
pause
exit /b
