# remove-ccleaner.ps1
# Removes remaining Windows scheduled tasks, services, Run keys, and uninstall
# registry entries left behind by CCleaner / Piriform after file removal.
# Run once in Windows from an elevated PowerShell (Run as administrator):
#   powershell -NoProfile -ExecutionPolicy Bypass -File "C:\Program Files\Cleanup\remove-ccleaner.ps1"
# Safe to run more than once.

$ErrorActionPreference = 'Continue'
$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) {
  Write-Host 'Please run this script as administrator (right-click PowerShell -> Run as administrator).' -ForegroundColor Yellow
  exit 1
}

Write-Host '=== 1. Unregister CCleaner / Piriform scheduled tasks ===' -ForegroundColor Cyan
$tasks = Get-ScheduledTask -ErrorAction SilentlyContinue | Where-Object {
  $_.TaskName -match 'CCleaner|Piriform' -or $_.TaskPath -match 'Piriform|CCleaner'
}
if ($tasks) {
  foreach ($t in $tasks) {
    try {
      Unregister-ScheduledTask -TaskName $t.TaskName -TaskPath $t.TaskPath -Confirm:$false -ErrorAction Stop
      Write-Host "  Removed task: $($t.TaskPath)$($t.TaskName)" -ForegroundColor Green
    } catch { Write-Host "  Could not remove task $($t.TaskName): $($_.Exception.Message)" -ForegroundColor Yellow }
  }
} else { Write-Host '  No CCleaner/Piriform scheduled tasks registered.' }

Write-Host '=== 2. Stop and delete CCleaner / Piriform services ===' -ForegroundColor Cyan
$svcs = Get-Service -ErrorAction SilentlyContinue | Where-Object {
  $_.Name -match 'CCleaner|Piriform' -or $_.DisplayName -match 'CCleaner|Piriform'
}
if ($svcs) {
  foreach ($s in $svcs) {
    try {
      if ($s.Status -ne 'Stopped') { Stop-Service -Name $s.Name -Force -ErrorAction SilentlyContinue }
      & sc.exe delete $s.Name | Out-Null
      Write-Host "  Removed service: $($s.Name) ($($s.DisplayName))" -ForegroundColor Green
    } catch { Write-Host "  Could not remove service $($s.Name): $($_.Exception.Message)" -ForegroundColor Yellow }
  }
} else { Write-Host '  No CCleaner/Piriform services found.' }

Write-Host '=== 3. Remove CCleaner / Piriform Run keys ===' -ForegroundColor Cyan
$runKeys = @(
  'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run',
  'HKLM:\Software\Microsoft\Windows\CurrentVersion\Run',
  'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Run'
)
foreach ($rk in $runKeys) {
  if (-not (Test-Path -LiteralPath $rk)) { continue }
  $props = Get-ItemProperty -LiteralPath $rk -ErrorAction SilentlyContinue
  foreach ($p in $props.PSObject.Properties) {
    if ($p.Name -match '^PS') { continue }
    if ($p.Name -match 'CCleaner|Piriform' -or ([string]$p.Value) -match 'CCleaner|Piriform') {
      Remove-ItemProperty -LiteralPath $rk -Name $p.Name -ErrorAction SilentlyContinue
      Write-Host "  Removed Run key: $rk\$($p.Name)" -ForegroundColor Green
    }
  }
}

Write-Host '=== 4. Remove CCleaner uninstall & software registry entries ===' -ForegroundColor Cyan
$uninstRoots = @(
  'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall',
  'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall',
  'HKCU:\Software\Microsoft\Windows\CurrentVersion\Uninstall'
)
foreach ($ur in $uninstRoots) {
  if (-not (Test-Path -LiteralPath $ur)) { continue }
  foreach ($sub in Get-ChildItem -LiteralPath $ur -ErrorAction SilentlyContinue) {
    $dn = (Get-ItemProperty -LiteralPath $sub.PSPath -Name DisplayName -ErrorAction SilentlyContinue).DisplayName
    if ($sub.PSChildName -match 'CCleaner|Piriform' -or $dn -match 'CCleaner|Piriform') {
      Remove-Item -LiteralPath $sub.PSPath -Recurse -Force -ErrorAction SilentlyContinue
      Write-Host "  Removed uninstall key: $($sub.PSPath) ($dn)" -ForegroundColor Green
    }
  }
}
foreach ($sk in @('HKCU:\Software\Piriform', 'HKLM:\SOFTWARE\Piriform', 'HKLM:\SOFTWARE\WOW6432Node\Piriform')) {
  if (Test-Path -LiteralPath $sk) {
    Remove-Item -LiteralPath $sk -Recurse -Force -ErrorAction SilentlyContinue
    Write-Host "  Removed software key: $sk" -ForegroundColor Green
  }
}

Write-Host '=== 5. Remove any leftover CCleaner folders ===' -ForegroundColor Cyan
$leftovers = @(
  "$env:ProgramFiles\CCleaner",
  "$env:ProgramFiles\Piriform",
  "$env:ProgramFiles\Common Files\Piriform",
  "${env:ProgramFiles(x86)}\CCleaner",
  "$env:ProgramData\Piriform",
  "$env:ProgramData\CCleaner",
  "$env:APPDATA\CCleaner",
  "$env:LOCALAPPDATA\CCleaner"
)
foreach ($lp in $leftovers) {
  if ($lp -and (Test-Path -LiteralPath $lp)) {
    Remove-Item -LiteralPath $lp -Recurse -Force -ErrorAction SilentlyContinue
    Write-Host "  Removed leftover folder: $lp" -ForegroundColor Green
  }
}

Write-Host "`nDone. CCleaner tasks, services, Run keys, and uninstall entries have been cleaned." -ForegroundColor Green
