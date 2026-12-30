<#
  cleanup-core.ps1 - safe, free, open-source Windows system-drive (C:) cleanup  (v2.3)
  A no-bloat alternative to CCleaner: no installer, no ads, no telemetry. Windows 10 / 11.

  cleanup              step by step: dry run first, then choose 1 / 2 / q
  cleanup -DryRun      only show what WOULD be freed, delete nothing
  cleanup -User        1) only YOUR caches, temp, junk and Recycle Bin (no admin needed)
  cleanup -All         2) same as -User PLUS system leftovers as admin: Windows Update cache,
                          DISM component store, Delivery Optimization, error reports,
                          installer caches; asks Y/N before every big or optional item
  extra switches:  -NoPrompt (answer No to all questions)  -RebuildSearchIndex  -NoChart

  tracking cleanup (v2.1, see tracking-cleanup.ps1 next to this file):
  cleanup -Tracking                 preview browser / AI-app tracking data and telemetry settings
  cleanup -Tracking -Apply          delete that tracking data and turn telemetry settings off
  cleanup -Tracking -UndoTracking   restore the settings changed by the last -Apply
  cleanup -ScanDrive D              report only: large folders and risk spots on another drive

  AI-spyware & malware protection (v2.3, see protect-cleanup.ps1 next to this file):
  cleanup -Protect                  dry run: scan for browser stealers, spyware, bad tasks/hooks
  cleanup -Protect -Apply           preview first, ask Y/N, then block/quarantine (with backup)
  cleanup -Protect -UndoProtect     restore items changed by the last -Protect -Apply

  v2.3:
  cleanup -Unblock                  remove hosts blocks that cleanup added (asks Y/N, backup kept)
  cleanup -DevMode on               allow extension developer mode in Chrome, Edge, Brave (for debugging)
  cleanup -DevMode off              disallow extension developer mode again
  cleanup -DevMode status           show the current setting

  Neither option deletes personal files (documents, photos, downloads you didn't approve)
  or core Windows files. Never touched: saved passwords, cookies, logins, history,
  extensions, bank/finance apps, Prefetch (deleting it slows Windows) and the font cache.
  After every run: before/after ring chart + biggest folders, drawn in this console.
#>
param([switch]$DryRun, [switch]$User, [switch]$All, [switch]$NoPrompt, [switch]$RebuildSearchIndex,
      [switch]$NoChart, [switch]$Elevated, [switch]$Tracking, [switch]$Apply, [switch]$UndoTracking,
      [string]$ScanDrive, [switch]$Protect, [switch]$UndoProtect, [string]$ProtectRoot,
      [switch]$MalwareFix, [switch]$RemoveCCleaner, [switch]$Unblock, [string]$DevMode)
$ErrorActionPreference = 'SilentlyContinue'
try { [Console]::OutputEncoding = [Text.Encoding]::UTF8 } catch {}
$Interactive = -not ($DryRun -or $User -or $All)
$Dry  = -not ($User -or $All)
$Sys  = [bool]$All -or $Dry          # dry run also estimates the system part
$IsAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
$Me = $PSCommandPath

# -All needs admin: relaunch elevated (new window) and stop here
if ($All -and -not $IsAdmin) {
  $a = "-NoProfile -ExecutionPolicy Bypass -File `"$Me`" -All -Elevated"
  if ($NoPrompt) { $a += ' -NoPrompt' }; if ($RebuildSearchIndex) { $a += ' -RebuildSearchIndex' }; if ($NoChart) { $a += ' -NoChart' }
  Write-Host "Asking for administrator rights (a new window opens)..." -ForegroundColor Yellow
  Start-Process powershell.exe -Verb RunAs -ArgumentList $a -Wait; exit
}

# ---------------------------------------------------------------- helpers
function Fmt([double]$b) { if ($b -ge 1GB) { '{0:N1} GB' -f ($b/1GB) } elseif ($b -ge 1MB) { '{0:N0} MB' -f ($b/1MB) } else { '{0:N0} KB' -f ($b/1KB) } }
function SizeOf($p) {
  if (-not (Test-Path -LiteralPath $p)) { return [int64]0 }
  $i = Get-Item -LiteralPath $p -Force
  if ($i -is [IO.FileInfo]) { return [int64]$i.Length }
  [int64](Get-ChildItem -LiteralPath $p -Recurse -Force -File | Measure-Object Length -Sum).Sum }
# fast folder size for the chart (robocopy list mode, no copying)
function DirSize($p) {
  $o = & robocopy.exe $p NULL /L /S /NJH /BYTES /NFL /NDL /NC /XJ /R:0 /W:0 2>$null
  $l = $o | Where-Object { $_ -match '^\s*Bytes\s*:' } | Select-Object -First 1
  if ($l -match ':\s*(\d+)') { [int64]$Matches[1] } else { SizeOf $p } }
function FreeC { [int64](Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='C:'").FreeSpace }
function SizeC { [int64](Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='C:'").Size }
function Section($t) { Write-Host "`n== $t ==" -ForegroundColor Cyan }
$script:Total = [int64]0
$script:Freed = @{}
$Home0 = $env:USERPROFILE
function Bucket($p) {
  if ($p.StartsWith("$Home0\", 'OrdinalIgnoreCase')) { '~\' + ($p.Substring($Home0.Length + 1) -split '\\')[0] }
  else { 'C:\' + (($p -replace '^[A-Za-z]:\\','') -split '\\')[0] } }
function Count($label, $paths, [int64]$s) {
  if ($s -le 0) { return }
  $script:Total += $s
  $k = Bucket ([string]@($paths)[0]); if ($script:Freed.ContainsKey($k)) { $script:Freed[$k] += $s } else { $script:Freed[$k] = $s }
  '  {0,-50} {1,10}' -f $Label, (Fmt $s) | Write-Host }
# Clean LABEL PATHS [-Whole]: empties folders (or deletes them / files); locked files are skipped
function Clean([string]$Label, [string[]]$Paths, [switch]$Whole) {
  $ex = @($Paths | Where-Object { $_ -and (Test-Path -LiteralPath $_) })
  if ($ex.Count -eq 0) { return }
  $s = [int64]0; foreach ($p in $ex) { $s += SizeOf $p }
  Count $Label $ex $s
  if (-not $Dry) { foreach ($p in $ex) {
    if ($Whole -or (Get-Item -LiteralPath $p -Force) -is [IO.FileInfo]) { Remove-Item -LiteralPath $p -Recurse -Force }
    else { Get-ChildItem -LiteralPath $p -Force | Remove-Item -Recurse -Force } } }
}
function Ask($q) { if ($Dry -or $NoPrompt) { return $false }; (Read-Host "  -> $q [y/N]") -match '^[Yy]' }
function Running([string[]]$names) { [bool](Get-Process -Name $names -ErrorAction SilentlyContinue) }

$UsersRoot = Split-Path $env:USERPROFILE -Parent
$Profiles = @(Get-ChildItem $UsersRoot -Directory -Force | Where-Object { $_.Name -notin 'Default','Default User','Public','All Users' -and (Test-Path "$($_.FullName)\AppData\Local") } | ForEach-Object FullName)

# ---------------------------------------------------------------- usage snapshot for the chart
function Snapshot {
  $snap = @{ size = (SizeC); free = (FreeC); root = @{}; home = @{} }
  if ($NoChart) { return $snap }
  Write-Host "  measuring C: for the chart (about a minute)..." -ForegroundColor DarkGray
  foreach ($d in Get-ChildItem C:\ -Directory -Force | Where-Object { -not ($_.Attributes -band [IO.FileAttributes]::ReparsePoint) -and $_.Name -notin 'System Volume Information','$Recycle.Bin' }) {
    $snap.root["C:\$($d.Name)"] = DirSize $d.FullName }
  foreach ($d in Get-ChildItem $Home0 -Directory -Force | Where-Object { -not ($_.Attributes -band [IO.FileAttributes]::ReparsePoint) }) {
    $snap.home["~\$($d.Name)"] = DirSize $d.FullName }
  $snap }

# ---------------------------------------------------------------- terminal ring chart
$PAL = @{ 'C:\Users' = 'Cyan'; 'C:\Windows' = 'Magenta'; 'C:\Program Files' = 'Yellow'; 'C:\Program Files (x86)' = 'DarkYellow'
          'C:\ProgramData' = 'Green'; 'other' = 'Gray'; 'free' = 'DarkGray' }
function Segs($snap) {
  $used = $snap.size - $snap.free; $list = @(); $sum = [int64]0
  foreach ($k in 'C:\Users','C:\Windows','C:\Program Files','C:\Program Files (x86)','C:\ProgramData') {
    if ($snap.root.ContainsKey($k) -and $snap.root[$k] -gt 0) { $list += ,@($k, [int64]$snap.root[$k]); $sum += $snap.root[$k] } }
  $list += ,@('other', [int64][Math]::Max([double]0, $used - $sum)); $list += ,@('free', [int64]$snap.free); $list }
function RingRows($snap, [int]$R) {
  $segs = Segs $snap; $tot = [double]0; foreach ($s in $segs) { $tot += $s[1] }
  $bounds = @(); $acc = 0.0; foreach ($s in $segs) { $acc += $s[1]; $bounds += ,@(($acc / $tot), $s[0]) }
  $rows = @()
  for ($row = -$R; $row -lt $R; $row += 2) {
    $cells = @()
    for ($c = -$R; $c -lt $R; $c++) {
      $x = $c + 0.5; $px = @()
      foreach ($y in ($row + 0.5), ($row + 1.5)) {
        $dist = [Math]::Sqrt($x*$x + $y*$y)
        if ($dist -gt $R -or $dist -lt $R * 0.55) { $px += $null; continue }
        $f = (([Math]::Atan2($x, -$y) / (2 * [Math]::PI)) + 1) % 1; $k = $bounds[-1][1]
        foreach ($b in $bounds) { if ($f -le $b[0]) { $k = $b[1]; break } }
        $px += $k }
      $cells += ,$px }
    $rows += ,$cells }
  $rows }
function DrawCell($cell) {
  $t = $cell[0]; $b = $cell[1]; $up = [string][char]0x2580; $lo = [string][char]0x2584
  if ($null -eq $t -and $null -eq $b) { Write-Host ' ' -NoNewline }
  elseif ($null -eq $t) { Write-Host $lo -NoNewline -ForegroundColor $PAL[$b] }
  elseif ($null -eq $b) { Write-Host $up -NoNewline -ForegroundColor $PAL[$t] }
  else { Write-Host $up -NoNewline -ForegroundColor $PAL[$t] -BackgroundColor $PAL[$b] } }
function Show-Chart($B, $A, [bool]$estimate) {
  $w = 80; try { $w = $Host.UI.RawUI.WindowSize.Width } catch {}
  $est = ''; if ($estimate) { $est = ' (estimate)' }
  $ub = $B.size - $B.free; $ua = $A.size - $A.free
  Write-Host "`n  Disk C:  before -> after$est"
  if ($w -ge 60) {
    $R = 10; if ($w -lt 70) { $R = 8 }
    $rb = RingRows $B $R; $ra = RingRows $A $R; $W2 = 2 * $R
    for ($i = 0; $i -lt $rb.Count; $i++) {
      Write-Host '   ' -NoNewline; foreach ($c in $rb[$i]) { DrawCell $c }
      Write-Host (' ' * 8) -NoNewline; foreach ($c in $ra[$i]) { DrawCell $c }; Write-Host '' }
    $ctr = { param($t) $p = [Math]::Max([double]0, [int](($W2 - $t.Length) / 2)); (' ' * $p) + $t + (' ' * [Math]::Max([double]0, $W2 - $t.Length - $p)) }
    Write-Host ('   ' + (& $ctr 'BEFORE') + (' ' * 8) + (& $ctr 'AFTER'))
    Write-Host ('   ' + (& $ctr ('{0} used {1:N0}%' -f (Fmt $ub), (100*$ub/$B.size))) + (' ' * 8) + (& $ctr ('{0} used {1:N0}%' -f (Fmt $ua), (100*$ua/$A.size))))
    Write-Host ('   ' + (& $ctr ((Fmt $B.free) + ' free')) + (' ' * 8) + (& $ctr ((Fmt $A.free) + ' free')))
    Write-Host '   ' -NoNewline
    foreach ($s in (Segs $B)) { Write-Host ([string][char]0x25A0) -NoNewline -ForegroundColor $PAL[$s[0]]; Write-Host " $($s[0])  " -NoNewline }
    Write-Host ''
  } else { Write-Host ('   before: {0} used / {1} free    after: {2} used / {3} free' -f (Fmt $ub), (Fmt $B.free), (Fmt $ua), (Fmt $A.free)) }
  # biggest folders: before (light part = what goes away) vs after
  $items = @(); foreach ($k in $B.root.Keys) { if ($k -ne 'C:\Users') { $items += ,@($k, $B.root[$k], 'root') } }
  foreach ($k in $B.home.Keys) { $items += ,@($k, $B.home[$k], 'home') }
  $items = @($items | Sort-Object { $_[1] } -Descending | Select-Object -First 10)
  if ($items.Count -gt 0) {
    $mx = [double]$items[0][1]; $BW = [Math]::Max(10, [Math]::Min(30, $w - 46))
    Write-Host "`n  Biggest folders (% of disk)${est}:"
    foreach ($it in $items) {
      $k = $it[0]; $v = [double]$it[1]; $af = $v
      if ($it[2] -eq 'home') { if ($A.home.ContainsKey($k)) { $af = $A.home[$k] } } else { if ($A.root.ContainsKey($k)) { $af = $A.root[$k] } }
      $n = [Math]::Max(1, [int][Math]::Round($BW * $v / $mx)); $na = [Math]::Min($n, [int][Math]::Round($BW * $af / $mx))
      $col = 'Cyan'; if ($PAL.ContainsKey($k)) { $col = $PAL[$k] }
      Write-Host ('   {0,-22} ' -f ($k.Substring(0, [Math]::Min(22, $k.Length)))) -NoNewline
      Write-Host ([string][char]0x2588 * $na) -NoNewline -ForegroundColor $col
      Write-Host ([string][char]0x2591 * ($n - $na)) -NoNewline -ForegroundColor $col
      $d = ''; if ($v - $af -ge 1MB) { $d = '  -' + (Fmt ($v - $af)) }
      Write-Host ((' ' * ($BW - $n)) + (' {0,8} {1,5:N1}%{2}' -f (Fmt $af), (100*$af/$B.size), $d)) }
  }
}
function After-Estimate($B) {
  $A = @{ size = $B.size; free = $B.free + $script:Total; root = $B.root.Clone(); home = $B.home.Clone() }
  foreach ($k in $script:Freed.Keys) {
    $v = $script:Freed[$k]
    if ($k.StartsWith('~\')) { if ($A.home.ContainsKey($k)) { $A.home[$k] = [Math]::Max([double]0, $A.home[$k] - $v) }
                               if ($A.root.ContainsKey('C:\Users')) { $A.root['C:\Users'] = [Math]::Max([double]0, $A.root['C:\Users'] - $v) } }
    elseif ($A.root.ContainsKey($k)) { $A.root[$k] = [Math]::Max([double]0, $A.root[$k] - $v) } }
  $A }

# ---------------------------------------------------------------- tracking cleanup / drive scan (v2.1)
# tracking-cleanup.ps1 sits next to this script. cleanup.exe has it appended at the end instead;
# in that case the request is handled at the end of the appended part ($TrkDeferred).
$TrkHere = $PSScriptRoot
if (-not $TrkHere -and $PSCommandPath) { $TrkHere = Split-Path $PSCommandPath -Parent }
$PrtWanted = [bool]($Protect -or $UndoProtect -or $Unblock -or $DevMode)
$PrtDeferred = $false
if ($PrtWanted) {
  $prtFile = Join-Path $TrkHere 'protect-cleanup.ps1'
  if (Test-Path -LiteralPath $prtFile) { . $prtFile; Invoke-ProtectRequest; exit 0 }
  $PrtDeferred = $true
}
$TrkWanted = [bool]($Tracking -or $UndoTracking -or $ScanDrive)
$TrkDeferred = $false
if ($TrkWanted) {
  $trkFile = Join-Path $TrkHere 'tracking-cleanup.ps1'
  if (Test-Path -LiteralPath $trkFile) { . $trkFile; Invoke-TrackingRequest; exit 0 }
  $TrkDeferred = $true
}
if ($Apply -and -not $TrkWanted -and -not $PrtWanted) { Write-Host "-Apply only works together with -Tracking or -Protect" -ForegroundColor Yellow; exit 1 }


# Ensure install directory is on Machine PATH when running elevated (so 'cleanup' works in any terminal)
if ($IsAdmin -and $TrkHere -and ($TrkHere -match 'Program Files\\Cleanup|Tools\\cleanup')) {
  try {
    $mp = [Environment]::GetEnvironmentVariable('Path', 'Machine')
    if ($mp -and (($mp -split ';') -notcontains $TrkHere)) {
      [Environment]::SetEnvironmentVariable('Path', ($mp.TrimEnd(';') + ';' + $TrkHere), 'Machine')
      Write-Host "Added $TrkHere to system PATH (type 'cleanup' in any new terminal)." -ForegroundColor Green
    }
  } catch {}
}

if ($MalwareFix) {
  $mf = Join-Path $TrkHere 'malware-fix.ps1'
  if (Test-Path -LiteralPath $mf) { & $mf; exit $LASTEXITCODE }
  $prtFile = Join-Path $TrkHere 'protect-cleanup.ps1'
  if (Test-Path -LiteralPath $prtFile) { . $prtFile; Invoke-MalwareHardening; exit 0 }
  Write-Host "malware-fix.ps1 not found next to cleanup-core.ps1" -ForegroundColor Yellow; exit 1
}

if ($RemoveCCleaner) {
  $rc = Join-Path $TrkHere 'remove-ccleaner.ps1'
  if (Test-Path -LiteralPath $rc) { & $rc; exit $LASTEXITCODE }
  Write-Host "remove-ccleaner.ps1 not found next to cleanup-core.ps1" -ForegroundColor Yellow; exit 1
}

# Interactive one-click menu when launched with no arguments
if ($Interactive -and -not $TrkWanted -and -not $PrtWanted) {
  $psExe = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
  if (-not (Test-Path -LiteralPath $psExe)) { $psExe = 'powershell.exe' }
  while ($true) {
    Write-Host "`n============================================================" -ForegroundColor Cyan
    Write-Host "  CLEANUP v2.3  (safe cleaner, tracking, spyware & malware)" -ForegroundColor White
    Write-Host "============================================================" -ForegroundColor Cyan
    Write-Host "  1) Preview           - dry run: see what can be freed (deletes nothing)"
    Write-Host "  2) Clean (User)      - clean your caches, temp, Recycle Bin"
    Write-Host "  3) Clean (Full)      - full C: clean as admin (asks Y/N on big items)"
    Write-Host "  4) Tracking          - browser & AI-app telemetry (preview first, asks Y/N)"
    Write-Host "  5) Protect / Fix     - AI-spyware & malware scan + safe browser hardening"
    Write-Host "  6) Remove CCleaner   - remove CCleaner tasks, services & registry entries"
    Write-Host "  7) Undo              - restore last Tracking or Protect changes"
    Write-Host "  8) Dev mode          - allow/disallow loading unpacked extensions (for debugging)"
    Write-Host "  9) Unblock hosts     - remove hosts blocks that cleanup added"
    Write-Host "  q) Quit"
    $choice = (Read-Host "`n  Choose [1-9, q]").Trim().ToLower()
    switch ($choice) {
      '1' { & $psExe -NoProfile -ExecutionPolicy Bypass -File $Me -DryRun }
      '2' { & $psExe -NoProfile -ExecutionPolicy Bypass -File $Me -User }
      '3' { & $psExe -NoProfile -ExecutionPolicy Bypass -File $Me -All }
      '4' {
        & $psExe -NoProfile -ExecutionPolicy Bypass -File $Me -Tracking
        $a = Read-Host "`n  Apply tracking cleanup now? [y/N]"
        if ($a -match '^[Yy]') { & $psExe -NoProfile -ExecutionPolicy Bypass -File $Me -Tracking -Apply -NoPrompt }
      }
      '5' {
        & $psExe -NoProfile -ExecutionPolicy Bypass -File $Me -Protect
        $a = Read-Host "`n  Apply protection & safe browser hardening (keeps F12 DevTools and your extensions)? [y/N]"
        if ($a -match '^[Yy]') {
          & $psExe -NoProfile -ExecutionPolicy Bypass -File $Me -Protect -Apply -NoPrompt
          $mf = Join-Path $TrkHere 'malware-fix.ps1'
          if (Test-Path -LiteralPath $mf) { & $mf }
        }
      }
      '6' {
        $rc = Join-Path $TrkHere 'remove-ccleaner.ps1'
        if (Test-Path -LiteralPath $rc) { & $rc } else { Write-Host "remove-ccleaner.ps1 not found." -ForegroundColor Yellow }
      }
      '7' {
        $u = (Read-Host "  Undo: (t) Tracking  or  (p) Protect? [t/p]").Trim().ToLower()
        if ($u -eq 't') { & $psExe -NoProfile -ExecutionPolicy Bypass -File $Me -Tracking -UndoTracking }
        elseif ($u -eq 'p') { & $psExe -NoProfile -ExecutionPolicy Bypass -File $Me -Protect -UndoProtect }
      }
      '8' {
        & $psExe -NoProfile -ExecutionPolicy Bypass -File $Me -DevMode status
        $d = (Read-Host "  Extension developer mode: (on) allow for debugging  or  (off) disallow again? [on/off]").Trim().ToLower()
        if ($d -in 'on','off') { & $psExe -NoProfile -ExecutionPolicy Bypass -File $Me -DevMode $d }
      }
      '9' { & $psExe -NoProfile -ExecutionPolicy Bypass -File $Me -Unblock }
      'q' { exit 0 }
      ''  { exit 0 }
      default { Write-Host "  Please enter 1-9 or q." -ForegroundColor Yellow }
    }
  }
}

# ================================================================ START
if (-not $TrkDeferred -and -not $PrtDeferred) {
$Before = Snapshot
$mode = 'DRY RUN - nothing is deleted'; if ($User) { $mode = 'USER clean (your files only)' }; if ($All) { $mode = 'FULL clean (user + system, admin)' }
Write-Host ("Free space on C: before: {0}   [{1}]" -f (Fmt $Before.free), $mode) -ForegroundColor White

# ---------------------------------------------------------------- USER PART
Section "Temp and leftover installers"
foreach ($u in $Profiles) { Clean "Temp ($(Split-Path $u -Leaf))" @("$u\AppData\Local\Temp")
                            Clean "SquirrelTemp app installers" @("$u\AppData\Local\SquirrelTemp") }

Section "Browsers - cache only (passwords, cookies, logins, history kept)"
$browsers = @(@{n='Chrome'; p='chrome'; d='AppData\Local\Google\Chrome\User Data'}, @{n='Edge'; p='msedge'; d='AppData\Local\Microsoft\Edge\User Data'},
              @{n='Brave'; p='brave'; d='AppData\Local\BraveSoftware\Brave-Browser\User Data'}, @{n='Vivaldi'; p='vivaldi'; d='AppData\Local\Vivaldi\User Data'},
              @{n='Opera'; p='opera'; d='AppData\Local\Opera Software\Opera Stable'})
foreach ($u in $Profiles) {
  foreach ($b in $browsers) {
    $root = Join-Path $u $b.d; if (-not (Test-Path $root)) { continue }
    if (Running $b.p) { Write-Host "  $($b.n) is running - skipped (close it and run again)" -ForegroundColor Yellow; continue }
    $c = @(); $profs = @(Get-ChildItem -LiteralPath $root -Directory -Force | Where-Object { $_.Name -eq 'Default' -or $_.Name -like 'Profile *' -or $_.Name -eq 'Guest Profile' })
    $profs += Get-Item -LiteralPath $root
    foreach ($pr in $profs) { foreach ($sub in 'Cache','Code Cache','GPUCache','Service Worker\CacheStorage','Service Worker\ScriptCache','DawnCache','DawnGraphiteCache','DawnWebGPUCache') { $c += Join-Path $pr.FullName $sub } }
    foreach ($sub in 'GrShaderCache','ShaderCache','GraphiteDawnCache','component_crx_cache') { $c += Join-Path $root $sub }
    Clean "$($b.n) cache (all profiles)" $c
  }
  $ff = "$u\AppData\Local\Mozilla\Firefox\Profiles"
  if (Test-Path $ff) { if (Running 'firefox') { Write-Host "  Firefox is running - skipped" -ForegroundColor Yellow }
    else { Clean "Firefox cache (all profiles)" @(Get-ChildItem $ff -Directory | ForEach-Object { "$($_.FullName)\cache2"; "$($_.FullName)\startupCache"; "$($_.FullName)\thumbnails" }) } }
}

Section "Chat / meeting apps - cache only (Teams, Discord, Slack, Zoom)"
foreach ($u in $Profiles) {
  $apps = @(@{n='Teams (classic)'; p='Teams'; d="$u\AppData\Roaming\Microsoft\Teams"; s='Cache','Code Cache','GPUCache','tmp','Service Worker\CacheStorage'},
            @{n='Teams (new)'; p='ms-teams'; d="$u\AppData\Local\Packages\MSTeams_8wekyb3d8bbwe\LocalCache\Microsoft\MSTeams\EBWebView\Default"; s='Cache','Code Cache','GPUCache','Service Worker\CacheStorage'},
            @{n='Discord'; p='Discord'; d="$u\AppData\Roaming\discord"; s='Cache','Code Cache','GPUCache'},
            @{n='Slack'; p='slack'; d="$u\AppData\Roaming\Slack"; s='Cache','Code Cache','GPUCache','Service Worker\CacheStorage','logs'},
            @{n='Zoom'; p='Zoom'; d="$u\AppData\Roaming\Zoom"; s='logs','data\Emojis'})
  foreach ($a in $apps) { if (-not (Test-Path $a.d)) { continue }
    if (Running $a.p) { Write-Host "  $($a.n) is running - skipped" -ForegroundColor Yellow; continue }
    Clean "$($a.n) cache" @($a.s | ForEach-Object { Join-Path $a.d $_ }) }
}

Section "Microsoft Store apps - web caches"
foreach ($u in $Profiles) { Clean "Store app caches (INetCache/Temp)" @(Get-ChildItem "$u\AppData\Local\Packages" -Directory -Force | ForEach-Object { "$($_.FullName)\AC\INetCache"; "$($_.FullName)\AC\Temp" }) }

Section "Crash dumps, error reports, thumbnails, Recycle Bin"
foreach ($u in $Profiles) {
  Clean "Crash dumps / error reports (you)" @("$u\AppData\Local\CrashDumps", "$u\AppData\Local\Microsoft\Windows\WER")
  Clean "Thumbnail cache" @(Get-ChildItem "$u\AppData\Local\Microsoft\Windows\Explorer" -Filter 'thumbcache_*.db' -Force | ForEach-Object FullName)
  Clean "Icon cache files (rebuilt automatically)" @(Get-ChildItem "$u\AppData\Local\Microsoft\Windows\Explorer" -Filter 'iconcache_*.db' -Force | ForEach-Object FullName) }
$rb = (New-Object -ComObject Shell.Application).NameSpace(10).Items() | Measure-Object -Property Size -Sum
if ($rb.Sum -gt 0) { Count 'Recycle Bin' @('C:\$Recycle.Bin') ([int64]$rb.Sum); if (-not $Dry) { Clear-RecycleBin -DriveLetter C -Force } }

Section "Developer caches (asks first)"
$dev = @(); foreach ($u in $Profiles) {
  $dev += "$u\AppData\Local\pip\cache", "$u\AppData\Local\npm-cache\_cacache", "$u\AppData\Local\npm-cache\_logs", "$u\AppData\Local\Yarn\Cache",
          "$u\AppData\Local\NuGet\v3-cache", "$u\AppData\Local\NuGet\plugins-cache", "$u\.nuget\packages", "$u\.gradle\caches", "$u\.cargo\registry\cache" }
$devEx = @($dev | Where-Object { Test-Path -LiteralPath $_ }); $devS = [int64]0; foreach ($p in $devEx) { $devS += SizeOf $p }
if ($devS -gt 0) {
  foreach ($p in $devEx) { '    {0,10}  {1}' -f (Fmt (SizeOf $p)), $p | Write-Host }
  if ($Dry) { Count 'Developer caches (pip/npm/yarn/nuget/gradle/cargo)' $devEx $devS }
  elseif (Ask "Delete these developer caches? (they re-download when a project needs them)") { Clean 'Developer caches' $devEx } }

Section "Jump lists (optional)"
$jl = @(); foreach ($u in $Profiles) { $jl += "$u\AppData\Roaming\Microsoft\Windows\Recent\AutomaticDestinations", "$u\AppData\Roaming\Microsoft\Windows\Recent\CustomDestinations" }
$jlS = [int64]0; foreach ($p in $jl) { $jlS += SizeOf $p }
Write-Host ("  Jump lists use {0}. Clearing them also removes PINNED items in taskbar right-click menus." -f (Fmt $jlS))
if (Ask "Clear jump lists?") { Clean 'Jump lists' $jl }

# ---------------------------------------------------------------- SYSTEM PART (admin)
if ($Sys) {
  $pre = ''; if ($Dry) { $pre = '(estimate) ' }
  Section "${pre}Windows Temp, Windows Update leftovers, Delivery Optimization"
  Clean 'Windows Temp' @("$env:SystemRoot\Temp")
  $sd = "$env:SystemRoot\SoftwareDistribution\Download"
  if ($Dry) { Clean 'Windows Update downloads' @($sd) } else { Stop-Service wuauserv, bits -Force; Clean 'Windows Update downloads' @($sd); Start-Service bits, wuauserv }
  $do = "$env:SystemRoot\ServiceProfiles\NetworkService\AppData\Local\Microsoft\Windows\DeliveryOptimization\Cache"
  if (-not $Dry -and (Get-Command Delete-DeliveryOptimizationCache -ErrorAction SilentlyContinue)) { Count 'Delivery Optimization cache' @($do) (SizeOf $do); Delete-DeliveryOptimizationCache -Force }
  else { Clean 'Delivery Optimization cache' @($do) }
  Clean 'System error reports (WER)' @("$env:ProgramData\Microsoft\Windows\WER\ReportArchive", "$env:ProgramData\Microsoft\Windows\WER\ReportQueue", "$env:ProgramData\Microsoft\Windows\WER\Temp")
  Clean 'Crash dumps (Minidump, MEMORY.DMP)' @("$env:SystemRoot\Minidump", "$env:SystemRoot\MEMORY.DMP", "$env:SystemRoot\LiveKernelReports")

  Section "${pre}Windows built-in cleanup (cleanmgr preset 777) + component store (DISM)"
  # Safe categories only. NOT: Downloads folder, ESD files (needed for 'Reset this PC').
  $cats = 'Active Setup Temp Folders','Downloaded Program Files','Internet Cache Files','Old ChkDsk Files','Setup Log Files',
          'System error memory dump files','System error minidump files','Temporary Files','Temporary Setup Files','Thumbnail Cache',
          'Update Cleanup','Upgrade Discarded Files','Windows Error Reporting Files','Windows Upgrade Log Files','Delivery Optimization Files',
          'Device Driver Packages','D3D Shader Cache','Diagnostic Data Viewer database files','Windows Defender'
  if ($Dry) { Write-Host "  would run: cleanmgr /sagerun:777 ($($cats.Count) safe categories) + DISM /StartComponentCleanup (sizes known only after)" }
  else {
    $vc = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\VolumeCaches'
    foreach ($c in $cats) { if (Test-Path "$vc\$c") { Set-ItemProperty -Path "$vc\$c" -Name StateFlags0777 -Value 2 -Type DWord } }
    Write-Host "  cleanmgr running (a small window may appear)..."; Start-Process cleanmgr.exe -ArgumentList '/sagerun:777' -Wait
    Write-Host "  DISM component cleanup (5-15 minutes the first time)..."; & dism.exe /Online /Cleanup-Image /StartComponentCleanup /Quiet }

  Section "${pre}Old Windows installations (asks first)"
  $old = @('C:\Windows.old', 'C:\$WINDOWS.~BT', 'C:\$Windows.~WS') | Where-Object { Test-Path -LiteralPath $_ }
  if ($old) {
    foreach ($o in $old) { '    {0,10}  {1}' -f (Fmt (SizeOf $o)), $o | Write-Host }
    Write-Host "  Removing these means you can no longer roll back to the previous Windows version."
    if (Ask "Remove old Windows installation files?") {
      $vc = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Explorer\VolumeCaches'
      foreach ($c in 'Previous Installations','Temporary Windows installation files','Windows Upgrade Log Files') { if (Test-Path "$vc\$c") { Set-ItemProperty -Path "$vc\$c" -Name StateFlags0778 -Value 2 -Type DWord } }
      $s = [int64]0; foreach ($o in $old) { $s += SizeOf $o }
      Start-Process cleanmgr.exe -ArgumentList '/sagerun:778' -Wait; Count 'Old Windows installation' $old $s } }
  else { Write-Host "  none present (no Windows.old / `$WINDOWS.~BT / `$Windows.~WS)" }

  Section "${pre}Driver installer caches - NVIDIA / AMD (asks first)"
  $gpu = @("$env:ProgramData\NVIDIA Corporation\Downloader", "$env:ProgramFiles\NVIDIA Corporation\Installer2", 'C:\AMD', "$env:ProgramData\AMD\PPC") | Where-Object { Test-Path -LiteralPath $_ }
  foreach ($g in $gpu) { '    {0,10}  {1}' -f (Fmt (SizeOf $g)), $g | Write-Host }
  if ($gpu -and (Ask "Delete these old driver installer files? (current drivers stay installed)")) { foreach ($g in $gpu) { Clean "installer cache $(Split-Path $g -Leaf)" @($g) } }

  Section "${pre}Windows Search index (Windows.edb)"
  $edb = "$env:ProgramData\Microsoft\Search\Data\Applications\Windows\Windows.edb"
  Write-Host ("  Windows.edb is {0}. Rebuilding shrinks it; search results come back within hours." -f (Fmt (SizeOf $edb)))
  if ($RebuildSearchIndex -or (Ask "Delete and rebuild the search index?")) {
    if (-not $Dry) { $s = SizeOf $edb; Stop-Service WSearch -Force; Start-Sleep 2; Remove-Item -LiteralPath $edb -Force; Start-Service WSearch; Count 'Search index rebuilt' @($edb) $s } }
}

# ---------------------------------------------------------------- BIG ITEMS (always ask) + duplicates
Section "Big items - review (nothing deleted unless you answer y)"
$big = @()
foreach ($u in $Profiles) {
  $big += @{p="$u\AppData\Local\Arduino15\staging"; w='Arduino board/library download cache (boards stay installed)'} }
$big += @{p='C:\MSOCache'; w='Office install source (only for repairing Office without the installer)'}
if (-not $Sys) { $big += @{p="$env:ProgramData\NVIDIA Corporation\Downloader"; w='old NVIDIA driver downloads'} }
foreach ($i in $big) {
  if (-not (Test-Path -LiteralPath $i.p)) { continue }
  $s = SizeOf $i.p; '    {0,10}  {1}  - {2}' -f (Fmt $s), $i.p, $i.w | Write-Host
  if ($Dry) { continue }
  if (Ask "Delete it?") { Remove-Item -LiteralPath $i.p -Recurse -Force; Count "  deleted $(Split-Path $i.p -Leaf)" @($i.p) $s } }
foreach ($u in $Profiles) {   # VS Code: older versions of the same extension (newest kept)
  $ext = "$u\.vscode\extensions"; if (-not (Test-Path $ext)) { continue }
  $olds = @(); Get-ChildItem $ext -Directory | Where-Object { $_.Name -match '^(.+?)-(\d+\.\d+\.\d+)' } |
    Group-Object { ($_.Name -replace '-\d+\.\d+\.\d+.*$','') } | Where-Object Count -gt 1 | ForEach-Object {
      $olds += $_.Group | Sort-Object { [version](($_.Name -replace '^.+?-(\d+\.\d+\.\d+).*$','$1')) } -Descending | Select-Object -Skip 1 }
  if ($olds.Count -gt 0) {
    $s = [int64]0; foreach ($o in $olds) { $s += SizeOf $o.FullName }
    '    {0,10}  {1} old VS Code extension versions in {2}' -f (Fmt $s), $olds.Count, $ext | Write-Host
    if ($Dry) { continue }
    if (Running 'Code') { Write-Host "     VS Code is running - close it to remove these" -ForegroundColor Yellow }
    elseif (Ask "Delete the old versions (newest of each kept)?") { $olds | Remove-Item -Recurse -Force; Count '  old VS Code extensions' @($ext) $s } } }
if (Test-Path C:\hiberfil.sys) {
  $h = (Get-Item C:\hiberfil.sys -Force).Length
  Write-Host ("    {0,10}  C:\hiberfil.sys - hibernation. Turning it off also disables Fast Startup (good for dual-boot)." -f (Fmt $h))
  if (Ask "Turn hibernation off (powercfg /h off)?") { & powercfg.exe /h off; Count '  hibernation file' @('C:\hiberfil.sys') $h } }
else { Write-Host "    hiberfil.sys not present (hibernation already off)" }

Section "Duplicate big files (report only - nothing deleted)"
$dups = 0
foreach ($u in $Profiles) {
  $files = @('Downloads','Desktop','Documents','Videos','Pictures','Music') | ForEach-Object { Get-ChildItem "$u\$_" -Recurse -File -Force -ErrorAction SilentlyContinue } | Where-Object Length -ge 50MB
  $files | Group-Object Length | Where-Object Count -gt 1 | ForEach-Object {
    $_.Group | Group-Object { (Get-FileHash -LiteralPath $_.FullName -Algorithm SHA256).Hash } | Where-Object Count -gt 1 | ForEach-Object {
      $dups++; Write-Host ('  {0,10} x{1}:' -f (Fmt $_.Group[0].Length), $_.Count) -ForegroundColor Yellow
      $_.Group | ForEach-Object { Write-Host "      $($_.FullName)" } } } }
if ($dups -eq 0) { Write-Host "  no duplicate files of 50 MB+ in Downloads/Desktop/Documents/Videos/Pictures/Music" }

# ---------------------------------------------------------------- RESULT + CHART
Section "Result"
if ($Dry) { $A = After-Estimate $Before
  Write-Host ("  Would free about {0} (plus whatever cleanmgr/DISM find). Free now: {1}" -f (Fmt $script:Total), (Fmt $Before.free)) -ForegroundColor White }
else { $A = After-Estimate $Before; $A.free = FreeC
  Write-Host ("  Free before: {0}   after: {1}   freed: {2}" -f (Fmt $Before.free), (Fmt $A.free), (Fmt ($A.free - $Before.free))) -ForegroundColor Green }
if (-not $NoChart) { Show-Chart $Before $A $Dry }

# ---------------------------------------------------------------- step-by-step menu (plain `cleanup`)
if ($Interactive) {
  Write-Host "`n  What next?" -ForegroundColor White
  Write-Host "   1) -User : clean only YOUR caches, temp, junk and Recycle Bin (no admin)"
  Write-Host "   2) -All  : same as 1 + system leftovers as admin (Windows Update cache, DISM,"
  Write-Host "              Delivery Optimization, error reports, installer caches). Asks Y/N"
  Write-Host "              before big items. No personal or core Windows files are deleted."
  Write-Host "   q) quit  : change nothing"
  while ($true) {
    $ans = (Read-Host "  -> type 1 / one, 2 / two, or q").Trim().ToLower()
    if ($ans -in '1','one') { & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $Me -User; break }
    elseif ($ans -in '2','two') { & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $Me -All; break }
    elseif ($ans -in 'q','quit','') { break }
    else { Write-Host "    please type 1, one, 2, two or q" } } }
if ($Elevated) { Read-Host "`nDone. Press Enter to close" | Out-Null }
}   # end of normal cleanup (skipped when cleanup.exe handles -Tracking at the end)
