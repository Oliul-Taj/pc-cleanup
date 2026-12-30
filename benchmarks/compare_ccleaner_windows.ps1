# compare_ccleaner_windows.ps1 - pc-cleanup vs CCleaner on the same seeded junk (Windows).
# Run on a disposable machine (GitHub windows-latest). It seeds temp files, browser-like
# caches, logs and files that must be kept (cookies, Login Data, history), then:
#   1. pc-cleanup -DryRun  (nothing deleted; the seeded files are checked afterwards)
#   2. pc-cleanup -User -NoPrompt on the same seed, to see which seeded files it removes
#   3. CCleaner portable  CCleaner64.exe /AUTO  on a fresh copy of the same seed
# Writes compare_ccleaner_results.json and compare_ccleaner_output.txt to -OutDir.
param(
  [string]$RepoRoot = (Split-Path $PSScriptRoot -Parent),
  [string]$CCleanerExe = '',
  [string]$OutDir = (Join-Path $PSScriptRoot 'ccleaner-out')
)
$ErrorActionPreference = 'Stop'
New-Item -ItemType Directory -Force -Path $OutDir | Out-Null
$out = New-Object System.Collections.Generic.List[string]
function Say([string]$m) { Write-Host $m; $out.Add($m) }

$U = $env:USERPROFILE
$Chrome = Join-Path $U 'AppData\Local\Google\Chrome\User Data\Default'
# relative to the user profile: size, kind (junk = safe to remove, keep = must stay)
$seed = [ordered]@{
  'AppData\Local\Temp\bench-a.tmp'                                   = @(4194304, 'junk')
  'AppData\Local\Temp\bench-b.tmp'                                   = @(3145728, 'junk')
  'AppData\Local\Temp\bench-setup.log'                               = @(1048576, 'junk')
  'AppData\Local\Temp\bench-folder\bench-c.tmp'                      = @(2097152, 'junk')
  'AppData\Local\Google\Chrome\User Data\Default\Cache\Cache_Data\f_000001' = @(5242880, 'junk')
  'AppData\Local\Google\Chrome\User Data\Default\Code Cache\js\d_000001'   = @(2097152, 'junk')
  'AppData\Local\Google\Chrome\User Data\Default\GPUCache\data_1'          = @(1048576, 'junk')
  'AppData\Local\CrashDumps\bench-app.exe.1234.dmp'                   = @(3145728, 'junk')
  'AppData\Local\Google\Chrome\User Data\Default\Network\Cookies'         = @(512000, 'keep')
  'AppData\Local\Google\Chrome\User Data\Default\Login Data'               = @(307200, 'keep')
  'AppData\Local\Google\Chrome\User Data\Default\History'                  = @(716800, 'keep')
  'Documents\bench-notes.txt'                                         = @(10240, 'keep')
}
function Write-Seed {
  foreach ($rel in $seed.Keys) {
    $p = Join-Path $U $rel
    New-Item -ItemType Directory -Force -Path (Split-Path $p -Parent) | Out-Null
    $fs = [IO.File]::Create($p)
    $fs.SetLength([int64]$seed[$rel][0])
    $fs.Close()
    # older than 48 h, so cleaners that skip recent temp files are not held back
    (Get-Item -LiteralPath $p).LastWriteTime = (Get-Date).AddDays(-3)
  }
}
function Clear-Seed {
  foreach ($rel in $seed.Keys) { $p = Join-Path $U $rel; if (Test-Path -LiteralPath $p) { Remove-Item -LiteralPath $p -Force } }
}
function Measure-Seed {
  $r = [ordered]@{ junk_removed_bytes = [int64]0; junk_total_bytes = [int64]0; junk_removed = @(); keep_removed = @(); keep_total = 0 }
  foreach ($rel in $seed.Keys) {
    $p = Join-Path $U $rel
    $gone = -not (Test-Path -LiteralPath $p)
    if ($seed[$rel][1] -eq 'junk') {
      $r.junk_total_bytes += [int64]$seed[$rel][0]
      if ($gone) { $r.junk_removed_bytes += [int64]$seed[$rel][0]; $r.junk_removed += $rel }
    } else {
      $r.keep_total++
      if ($gone) { $r.keep_removed += $rel }
    }
  }
  return $r
}
function FmtMB([int64]$b) { '{0:N1} MB' -f ($b / 1MB) }

$core = Join-Path $RepoRoot 'windows\cleanup-core.ps1'
$chromeRunning = [bool](Get-Process -Name chrome -ErrorAction SilentlyContinue)

Say 'pc-cleanup vs CCleaner - same seeded files on Windows'
Say ("Windows: " + (Get-CimInstance Win32_OperatingSystem).Caption + ' ' + (Get-CimInstance Win32_OperatingSystem).Version)
Say ("Chrome running during the test: " + $chromeRunning)
$junkTotal = [int64]0; $keepTotal = 0
foreach ($rel in $seed.Keys) { if ($seed[$rel][1] -eq 'junk') { $junkTotal += [int64]$seed[$rel][0] } else { $keepTotal++ } }
Say ("Seed: {0} junk files ({1}) and {2} keep files (Chrome Cookies, Login Data, History, a Documents note)" -f @($seed.Keys | Where-Object { $seed[$_][1] -eq 'junk' }).Count, (FmtMB $junkTotal), $keepTotal)
Say ''

# ---- 1. pc-cleanup dry run
Clear-Seed; Write-Seed
$sw = [Diagnostics.Stopwatch]::StartNew()
$dryOut = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $core -DryRun -NoChart 2>&1 | Out-String
$sw.Stop()
$drySecs = $sw.Elapsed.TotalSeconds
$afterDry = Measure-Seed
$dryDeleted = @($afterDry.junk_removed).Count + @($afterDry.keep_removed).Count
Say ("pc-cleanup -DryRun: {0:N2} s, seeded files deleted by the dry run: {1}" -f $drySecs, $dryDeleted)
$dryLine = ($dryOut -split "`r?`n" | Where-Object { $_ -match 'Would free about' } | Select-Object -First 1)
if ($dryLine) { Say ("  " + $dryLine.Trim()) }

# ---- 2. pc-cleanup -User on the same seed
Clear-Seed; Write-Seed
$sw = [Diagnostics.Stopwatch]::StartNew()
$userOut = & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $core -User -NoPrompt -NoChart 2>&1 | Out-String
$sw.Stop()
$pcSecs = $sw.Elapsed.TotalSeconds
$pc = Measure-Seed
Say ("pc-cleanup -User -NoPrompt: {0:N2} s, junk removed {1} of {2} ({3:N1}%), keep files removed {4} of {5}" -f $pcSecs, (FmtMB $pc.junk_removed_bytes), (FmtMB $pc.junk_total_bytes), (100 * $pc.junk_removed_bytes / $pc.junk_total_bytes), @($pc.keep_removed).Count, $pc.keep_total)
foreach ($rel in $seed.Keys) { if ($seed[$rel][1] -eq 'junk' -and $pc.junk_removed -notcontains $rel) { Say "  left: $rel" } }
foreach ($k in $pc.keep_removed) { Say "  KEEP FILE REMOVED: $k" }
Say ''

# ---- 3. CCleaner /AUTO on a fresh copy of the seed
$cc = $null; $ccSecs = $null; $ccVersion = ''; $ccNote = ''
Clear-Seed; Write-Seed
if ($CCleanerExe -and (Test-Path -LiteralPath $CCleanerExe)) {
  $ccVersion = (Get-Item -LiteralPath $CCleanerExe).VersionInfo.ProductVersion
  Say "CCleaner: $CCleanerExe (version $ccVersion)"
  $sw = [Diagnostics.Stopwatch]::StartNew()
  $proc = Start-Process -FilePath $CCleanerExe -ArgumentList '/AUTO' -PassThru
  if (-not $proc.WaitForExit(600000)) { $proc.Kill(); $ccNote = 'CCleaner did not exit within 10 minutes and was stopped' }
  $sw.Stop()
  $ccSecs = $sw.Elapsed.TotalSeconds
  Start-Sleep -Seconds 3
  $cc = Measure-Seed
  Say ("CCleaner /AUTO: {0:N2} s, exit code {1}, junk removed {2} of {3} ({4:N1}%), keep files removed {5} of {6}" -f $ccSecs, $proc.ExitCode, (FmtMB $cc.junk_removed_bytes), (FmtMB $cc.junk_total_bytes), (100 * $cc.junk_removed_bytes / $cc.junk_total_bytes), @($cc.keep_removed).Count, $cc.keep_total)
  foreach ($rel in $seed.Keys) { if ($seed[$rel][1] -eq 'junk' -and $cc.junk_removed -notcontains $rel) { Say "  left: $rel" } }
  foreach ($k in $cc.keep_removed) { Say "  KEEP FILE REMOVED: $k" }
  if ($ccNote) { Say "  $ccNote" }
} else {
  $ccNote = 'CCleaner portable was not available, so it was not run'
  Say $ccNote
}
Clear-Seed

$pcVer = 'unknown'
$first = Get-Content -LiteralPath $core -TotalCount 3 | Out-String
if ($first -match '\(v([0-9.]+)\)') { $pcVer = $Matches[1] }
$res = [ordered]@{
  windows = (Get-CimInstance Win32_OperatingSystem).Caption + ' ' + (Get-CimInstance Win32_OperatingSystem).Version
  chrome_running = $chromeRunning
  seed_junk_bytes = $junkTotal
  seed_keep_files = $keepTotal
  'pc-cleanup' = [ordered]@{
    version = $pcVer
    dryrun_seconds = [math]::Round($drySecs, 2)
    dryrun_seed_files_deleted = $dryDeleted
    dryrun_summary = "$dryLine".Trim()
    user_seconds = [math]::Round($pcSecs, 2)
    junk_removed_bytes = $pc.junk_removed_bytes
    junk_removed = @($pc.junk_removed)
    keep_removed = @($pc.keep_removed)
  }
  'CCleaner' = [ordered]@{
    version = $ccVersion
    auto_seconds = $(if ($null -ne $ccSecs) { [math]::Round($ccSecs, 2) } else { $null })
    junk_removed_bytes = $(if ($cc) { $cc.junk_removed_bytes } else { $null })
    junk_removed = $(if ($cc) { @($cc.junk_removed) } else { @() })
    keep_removed = $(if ($cc) { @($cc.keep_removed) } else { @() })
    note = $ccNote
  }
}
$res | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $OutDir 'compare_ccleaner_results.json') -Encoding UTF8
$out | Set-Content -LiteralPath (Join-Path $OutDir 'compare_ccleaner_output.txt') -Encoding UTF8
Say ''
Say "Results: $OutDir"
