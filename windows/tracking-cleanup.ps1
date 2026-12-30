# =============================================================================
#  tracking-cleanup.ps1 - browser and AI-app tracking cleanup for Windows (v2.1)
#  Loaded by cleanup-core.ps1. Runs only with -Tracking.
#
#    cleanup -Tracking                 preview only (default): lists what would be deleted
#                                      and which settings would be turned off
#    cleanup -Tracking -Apply          do it: delete the listed tracking data and turn
#                                      telemetry settings off (backups are kept)
#    cleanup -Tracking -UndoTracking   put back the settings changed by the last -Apply
#    extra: -NoPrompt   skip the Y/N question before -Apply
#
#  Deleted (logins do not need these): browser usage-metrics files (BrowserMetrics),
#  crash reports, VS Code / Cursor / Antigravity / Claude crash dumps, Sentry queues,
#  app logs, the Cursor AI code-tracking database, Firefox telemetry pings and crash
#  reports, the bounce-tracking (DIPS) databases.
#  Turned off, not deleted: telemetry and crash-report settings of VS Code, Cursor and
#  Antigravity, Firefox telemetry preferences, browser policies that stop metrics upload
#  (Chrome, Edge, Brave), user environment flags (DISABLE_TELEMETRY, DO_NOT_TRACK,
#  Claude Code), and, as admin, the Windows Connected User Experiences and Telemetry
#  service (DiagTrack) and its scheduled tasks. Every change is backed up for undo.
#  Never touched: cookies, Login Data, Local State, tokens, sessions, browser history,
#  extensions, Gemini app data, passwords.
#  Every run writes a log to %LOCALAPPDATA%\cleanup\logs\.
# =============================================================================

$TrkStamp   = Get-Date -Format 'yyyyMMdd-HHmmss'
$TrkBase    = Join-Path $env:LOCALAPPDATA 'cleanup'
$TrkLogDir  = Join-Path $TrkBase 'logs'
$TrkBakRoot = Join-Path $TrkBase 'tracking-backup'
$TrkBak     = Join-Path $TrkBakRoot $TrkStamp
$TrkLog     = Join-Path $TrkLogDir "tracking-$TrkStamp.log"
$script:TrkBytes = [int64]0
$script:TrkManifest = New-Object System.Collections.ArrayList

function TLog([string]$msg, [string]$color = 'Gray') {
  Write-Host $msg -ForegroundColor $color
  try { Add-Content -LiteralPath $TrkLog -Value $msg -Encoding UTF8 } catch {}
}
function TSize($p) {
  if (-not (Test-Path -LiteralPath $p)) { return [int64]0 }
  $i = Get-Item -LiteralPath $p -Force
  if ($i -is [IO.FileInfo]) { return [int64]$i.Length }
  [int64](Get-ChildItem -LiteralPath $p -Recurse -Force -File -ErrorAction SilentlyContinue | Measure-Object Length -Sum).Sum }
function TFmt([double]$b) { if ($b -ge 1GB) { '{0:N1} GB' -f ($b/1GB) } elseif ($b -ge 1MB) { '{0:N1} MB' -f ($b/1MB) } else { '{0:N0} KB' -f ($b/1KB) } }
function TRunning([string[]]$names) { [bool](Get-Process -Name $names -ErrorAction SilentlyContinue) }
function TSection([string]$t) { TLog "`n== $t ==" 'Cyan' }

# Names that must never be deleted, whatever list they appear in.
$TrkNever = '^(Cookies|Cookies-journal|Login Data.*|Local State|Web Data.*|History|History-journal|.*[Tt]oken.*|Sessions?|Sessions_Encrypted|Session Storage|sessionstore.*|Extensions|Local Extension Settings|Preferences|Secure Preferences|Network|places\.sqlite.*|cookies\.sqlite.*|logins\.json|key4\.db|cert9\.db|\.credentials\.json|config\.json|claude_desktop_config\.json)$'
function TSafe([string]$p) {
  $leaf = Split-Path $p -Leaf
  if ($leaf -match $TrkNever) { return $false }
  if ($p -match '\\Network\\' -or $p -match '\\\.gemini(\\|$)') { return $false }
  return $true }

# Delete (or preview) one tracking path. $mode: 'whole' = remove it, 'contents' = empty the folder but keep it.
function TDelete([string]$label, [string]$p, [string]$mode = 'whole') {
  if (-not (Test-Path -LiteralPath $p)) { return }
  if (-not (TSafe $p)) { TLog "  SKIP (protected name): $p" 'Yellow'; return }
  $s = TSize $p
  if ($mode -eq 'contents' -and $s -eq 0) { return }
  $script:TrkBytes += $s
  $verb = 'would delete'; if ($script:TrkApply) { $verb = 'deleted' }
  TLog ('  {0,-12} {1,9}  {2}' -f $verb, (TFmt $s), $p)
  if ($script:TrkApply) {
    try {
      if ($mode -eq 'contents') { Get-ChildItem -LiteralPath $p -Force -ErrorAction Stop | Where-Object { $_.Name -notin 'settings.dat','client_id' -and (TSafe $_.FullName) } | Remove-Item -Recurse -Force -ErrorAction Stop }
      else { Remove-Item -LiteralPath $p -Recurse -Force -ErrorAction Stop }
    } catch { TLog "     could not delete (in use?): $p" 'Yellow' } } }

# returns the backup path; 'absent' when the file did not exist
function TBackupFile([string]$p) {
  if (-not $script:TrkApply) { return $null }
  New-Item -ItemType Directory -Force -Path $TrkBak | Out-Null
  $n = '{0:D3}' -f $script:TrkManifest.Count
  if (Test-Path -LiteralPath $p) { $b = Join-Path $TrkBak $n; Copy-Item -LiteralPath $p -Destination $b -Force; return $b }
  return 'absent' }
function TRecord($entry) { if ($script:TrkApply) { [void]$script:TrkManifest.Add($entry) } }

function TReadText([string]$p) { [IO.File]::ReadAllText($p) }
function TWriteText([string]$p, [string]$t) {
  $enc = New-Object Text.UTF8Encoding($false)
  if (Test-Path -LiteralPath $p) { $b = [IO.File]::ReadAllBytes($p); if ($b.Length -ge 3 -and $b[0] -eq 0xEF -and $b[1] -eq 0xBB -and $b[2] -eq 0xBF) { $enc = New-Object Text.UTF8Encoding($true) } }
  [IO.File]::WriteAllText($p, $t, $enc) }

# Set "key": value in a JSON/JSONC settings file, keeping comments and the rest of the file as they are.
function TSetJson([string]$label, [string]$p, [string]$key, [string]$jsonValue) {
  $t = '{}'; if (Test-Path -LiteralPath $p) { $t = TReadText $p }
  $pat = '"' + [regex]::Escape($key) + '"\s*:\s*("[^"]*"|true|false|null|-?\d+(\.\d+)?)'
  $m = [regex]::Match($t, $pat)
  if ($m.Success) {
    $cur = $m.Groups[1].Value
    if ($cur -eq $jsonValue) { TLog "  already off   ${label} ($key = $jsonValue)"; return }
    $new = $t.Substring(0, $m.Index) + '"' + $key + '": ' + $jsonValue + $t.Substring($m.Index + $m.Length)
    $what = "${key}: $cur -> $jsonValue"
  } else {
    $i = $t.IndexOf('{')
    if ($i -lt 0) { TLog "  SKIP  $label - $p is not a JSON object" 'Yellow'; return }
    $rest = $t.Substring($i + 1)
    $sep = ','; if ($rest -match '^\s*}') { $sep = '' }
    $new = $t.Substring(0, $i + 1) + "`r`n  `"$key`": $jsonValue$sep" + $rest
    $what = "${key}: (not set) -> $jsonValue"
  }
  $verb = 'would set'; if ($script:TrkApply) { $verb = 'set' }
  TLog "  $verb      ${label}: $what   [$p]"
  if ($script:TrkApply) {
    $b = TBackupFile $p
    try { New-Item -ItemType Directory -Force -Path (Split-Path $p -Parent) | Out-Null; TWriteText $p $new
          TRecord @{ kind = 'file'; path = $p; backup = $b; label = $label } }
    catch { TLog "     could not write $p" 'Yellow' } } }

# Firefox: add a marked block of telemetry-off preferences to user.js (undo restores the file).
$TrkFfStart = '// BEGIN cleanup tracking-off (removed by -Tracking -UndoTracking)'
$TrkFfEnd   = '// END cleanup tracking-off'
$TrkFfPrefs = @(
  'user_pref("toolkit.telemetry.enabled", false);',
  'user_pref("toolkit.telemetry.unified", false);',
  'user_pref("toolkit.telemetry.archive.enabled", false);',
  'user_pref("datareporting.healthreport.uploadEnabled", false);',
  'user_pref("datareporting.usage.uploadEnabled", false);',
  'user_pref("browser.crashReports.unsubmittedCheck.autoSubmit2", false);',
  'user_pref("app.shield.optoutstudies.enabled", false);',
  'user_pref("browser.discovery.enabled", false);')
function TFirefoxPrefs([string]$profile) {
  $p = Join-Path $profile 'user.js'
  $t = ''; if (Test-Path -LiteralPath $p) { $t = TReadText $p }
  if ($t.Contains($TrkFfStart)) { TLog "  already off   Firefox telemetry prefs   [$p]"; return }
  $verb = 'would add'; if ($script:TrkApply) { $verb = 'added' }
  TLog "  $verb      Firefox telemetry off ($($TrkFfPrefs.Count) prefs)   [$p]"
  if ($script:TrkApply) {
    $b = TBackupFile $p
    $block = "`r`n$TrkFfStart`r`n" + ($TrkFfPrefs -join "`r`n") + "`r`n$TrkFfEnd`r`n"
    try { TWriteText $p ($t + $block); TRecord @{ kind = 'file'; path = $p; backup = $b; label = 'Firefox user.js' } }
    catch { TLog "     could not write $p" 'Yellow' } } }

# Registry value (policy). $key like 'HKCU:\Software\Policies\Google\Chrome'
function TSetReg([string]$label, [string]$key, [string]$name, $value, [string]$type = 'DWord') {
  $cur = $null; $had = $false
  if (Test-Path -LiteralPath $key) { $prop = Get-ItemProperty -LiteralPath $key -Name $name -ErrorAction SilentlyContinue
    if ($prop -and ($prop.PSObject.Properties.Name -contains $name)) { $had = $true; $cur = $prop.$name } }
  if ($had -and "$cur" -eq "$value") { TLog "  already off   $label"; return }
  $verb = 'would set'; if ($script:TrkApply) { $verb = 'set' }
  $was = '(not set)'; if ($had) { $was = "$cur" }
  TLog "  $verb      ${label}: $name = $value (was $was)"
  if ($script:TrkApply) {
    try { if (-not (Test-Path -LiteralPath $key)) { New-Item -Path $key -Force | Out-Null }
      New-ItemProperty -LiteralPath $key -Name $name -Value $value -PropertyType $type -Force | Out-Null
      TRecord @{ kind = 'reg'; key = $key; name = $name; had = $had; old = $cur; type = $type; label = $label } }
    catch { TLog "     could not write $key ($($_.Exception.Message))" 'Yellow' } } }

# ---------------------------------------------------------------- UNDO
function TUndo {
  TSection "Undo tracking setting changes"
  $last = Get-ChildItem -LiteralPath $TrkBakRoot -Directory -ErrorAction SilentlyContinue | Where-Object { Test-Path (Join-Path $_.FullName 'manifest.json') } | Sort-Object Name -Descending | Select-Object -First 1
  if (-not $last) { TLog "  no backup found in $TrkBakRoot - nothing to undo"; return }
  $man = @(Get-Content -LiteralPath (Join-Path $last.FullName 'manifest.json') -Raw | ConvertFrom-Json)
  TLog "  restoring from $($last.FullName) ($($man.Count) change(s))"
  foreach ($e in $man) {
    if ($e.kind -eq 'file') {
      if ($e.backup -eq 'absent') { Remove-Item -LiteralPath $e.path -Force -ErrorAction SilentlyContinue; TLog "  removed       $($e.path) (it did not exist before)" }
      else { Copy-Item -LiteralPath $e.backup -Destination $e.path -Force; TLog "  restored      $($e.path)" } }
    elseif ($e.kind -eq 'reg') {
      if ($e.had) { New-ItemProperty -LiteralPath $e.key -Name $e.name -Value $e.old -PropertyType $e.type -Force | Out-Null; TLog "  restored      $($e.key) : $($e.name) = $($e.old)" }
      else { Remove-ItemProperty -LiteralPath $e.key -Name $e.name -ErrorAction SilentlyContinue; TLog "  removed       $($e.key) : $($e.name)" } }
    elseif ($e.kind -eq 'env') {
      [Environment]::SetEnvironmentVariable($e.name, $e.old, 'User'); TLog "  restored      user environment $($e.name)" }
    elseif ($e.kind -eq 'service') {
      try { Set-Service -Name $e.name -StartupType $e.old -ErrorAction Stop; if ($e.wasRunning) { Start-Service -Name $e.name -ErrorAction SilentlyContinue }; TLog "  restored      service $($e.name) startup = $($e.old)" }
      catch { TLog "  could not restore service $($e.name) (run as administrator)" 'Yellow' } }
    elseif ($e.kind -eq 'task') {
      try { Enable-ScheduledTask -TaskPath $e.path -TaskName $e.name -ErrorAction Stop | Out-Null; TLog "  re-enabled    task $($e.path)$($e.name)" }
      catch { TLog "  could not re-enable task $($e.path)$($e.name) (run as administrator)" 'Yellow' } }
  }
  Rename-Item -LiteralPath (Join-Path $last.FullName 'manifest.json') -NewName 'manifest.undone.json'
  TLog "  done. Restart browsers and editors so they read the old settings." 'Green'
  TLog "  Note: deleted tracking files (metrics, crash reports, logs) are not restored; the apps recreate them." }

# ---------------------------------------------------------------- MAIN
function Invoke-TrackingCleanup {
  $script:TrkApply = [bool]$Apply -and -not $UndoTracking
  $script:TrkManifest = New-Object System.Collections.ArrayList
  $script:TrkBytes = [int64]0
  New-Item -ItemType Directory -Force -Path $TrkLogDir | Out-Null
  if ($UndoTracking) { TUndo; TLog "`nLog: $TrkLog"; return }

  $modeText = 'PREVIEW (dry run) - nothing is deleted or changed'
  if ($Apply) { $modeText = 'APPLY - tracking data is deleted and telemetry settings are turned off' }
  TLog "Tracking cleanup for browsers and AI apps   [$modeText]" 'White'
  $IsAdm = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)

  $UsersRoot = Split-Path $env:USERPROFILE -Parent
  $Profiles = @(Get-ChildItem $UsersRoot -Directory -Force -ErrorAction SilentlyContinue | Where-Object { $_.Name -notin 'Default','Default User','Public','All Users' -and (Test-Path "$($_.FullName)\AppData\Local") } | ForEach-Object FullName)
  if ($Profiles -notcontains $env:USERPROFILE) { $Profiles += $env:USERPROFILE }

  $Chromium = @(
    @{ n = 'Chrome'; proc = @('chrome');  d = 'AppData\Local\Google\Chrome\User Data';                 pol = 'HKCU:\Software\Policies\Google\Chrome' },
    @{ n = 'Edge';   proc = @('msedge');  d = 'AppData\Local\Microsoft\Edge\User Data';                pol = 'HKCU:\Software\Policies\Microsoft\Edge' },
    @{ n = 'Brave';  proc = @('brave');   d = 'AppData\Local\BraveSoftware\Brave-Browser\User Data';   pol = 'HKCU:\Software\Policies\BraveSoftware\Brave' })
  $Editors = @(
    @{ n = 'VS Code';     proc = @('Code');        d = 'AppData\Roaming\Code';        argv = '.vscode\argv.json' },
    @{ n = 'Cursor';      proc = @('Cursor');      d = 'AppData\Roaming\Cursor';      argv = '.cursor\argv.json' },
    @{ n = 'Antigravity'; proc = @('Antigravity'); d = 'AppData\Roaming\Antigravity'; argv = '.antigravity\argv.json' })

  # ============================================================ DELETE
  TSection "Delete: tracking data that logins do not need"
  foreach ($u in $Profiles) {
    $who = Split-Path $u -Leaf
    foreach ($b in $Chromium) {
      $root = Join-Path $u $b.d; if (-not (Test-Path -LiteralPath $root)) { continue }
      if (TRunning $b.proc) { TLog "  $($b.n) is running - its files are skipped (close it and run again)" 'Yellow'; continue }
      TLog "  [$who] $($b.n)"
      foreach ($x in 'BrowserMetrics', 'DeferredBrowserMetrics', 'CrashpadMetrics-active.pma', 'CrashpadMetrics.pma', 'Local Traces') { TDelete "$($b.n) metrics" (Join-Path $root $x) }
      foreach ($x in 'Crashpad\reports', 'Crashpad\completed', 'Crashpad\pending') { TDelete "$($b.n) crash reports" (Join-Path $root $x) 'contents' }
      foreach ($pr in Get-ChildItem -LiteralPath $root -Directory -Force | Where-Object { $_.Name -eq 'Default' -or $_.Name -like 'Profile *' }) {
        foreach ($x in 'DIPS', 'DIPS-wal', 'DIPS-shm') { TDelete 'bounce tracking' (Join-Path $pr.FullName $x) } } }

    # Firefox
    $ffDone = $false
    foreach ($ffRoot in (Join-Path $u 'AppData\Roaming\Mozilla\Firefox'), (Join-Path $u 'AppData\Local\Mozilla\Firefox')) {
      if (-not (Test-Path -LiteralPath $ffRoot)) { continue }
      if (TRunning @('firefox')) { if (-not $ffDone) { TLog "  Firefox is running - its files are skipped" 'Yellow' }; $ffDone = $true; continue }
      TLog "  [$who] Firefox"
      TDelete 'Firefox telemetry pings' (Join-Path $ffRoot 'Pending Pings') 'contents'
      foreach ($x in 'Crash Reports\pending', 'Crash Reports\submitted', 'Crash Reports\events', 'Crash Reports\glean') { TDelete 'Firefox crash reports' (Join-Path $ffRoot $x) 'contents' }
      $prof = Join-Path $ffRoot 'Profiles'
      if (Test-Path -LiteralPath $prof) { foreach ($pr in Get-ChildItem -LiteralPath $prof -Directory) {
        foreach ($x in 'saved-telemetry-pings', 'datareporting', 'crashes', 'minidumps', 'bounce-tracking-protection.sqlite') { TDelete 'Firefox telemetry' (Join-Path $pr.FullName $x) } } } }

    # VS Code, Cursor, Antigravity
    foreach ($e in $Editors) {
      $d = Join-Path $u $e.d; if (-not (Test-Path -LiteralPath $d)) { continue }
      if (TRunning $e.proc) { TLog "  $($e.n) is running - its files are skipped (close it and run again)" 'Yellow'; continue }
      TLog "  [$who] $($e.n)"
      TDelete "$($e.n) crash dumps" (Join-Path $d 'Crashpad') 'contents'
      TDelete "$($e.n) logs" (Join-Path $d 'logs') 'contents'
      TDelete "$($e.n) Sentry queue" (Join-Path $d 'sentry\queue') 'contents'
      TDelete "$($e.n) telemetry id" (Join-Path $d 'machineid') }
    $ct = Join-Path $u '.cursor\ai-tracking'
    if ((Test-Path -LiteralPath $ct) -and -not (TRunning @('Cursor'))) { TDelete 'Cursor AI code tracking' $ct 'contents' }

    # Claude desktop and Claude Code
    $cl = Join-Path $u 'AppData\Roaming\Claude'
    if (Test-Path -LiteralPath $cl) {
      if (TRunning @('claude')) { TLog "  Claude is running - its files are skipped" 'Yellow' }
      else { TLog "  [$who] Claude desktop"
        TDelete 'Claude crash dumps' (Join-Path $cl 'Crashpad') 'contents'
        TDelete 'Claude logs' (Join-Path $cl 'logs') 'contents'
        TDelete 'Claude Sentry queue' (Join-Path $cl 'sentry\queue') 'contents' } }
    $cc = Join-Path $u '.claude'
    if (Test-Path -LiteralPath $cc) { TLog "  [$who] Claude Code"; TDelete 'Claude Code debug logs' (Join-Path $cc 'debug') 'contents' }

    # ChatGPT desktop (Store app)
    foreach ($pk in Get-ChildItem -LiteralPath (Join-Path $u 'AppData\Local\Packages') -Directory -Force -ErrorAction SilentlyContinue | Where-Object { $_.Name -like 'OpenAI.ChatGPT*' }) {
      TLog "  [$who] ChatGPT desktop"
      foreach ($x in 'LocalCache\Roaming\ChatGPT\Crashpad', 'LocalCache\Roaming\ChatGPT\logs', 'LocalCache\Local\CrashDumps') { TDelete 'ChatGPT crash/logs' (Join-Path $pk.FullName $x) 'contents' } }
  }
  $w = 'that would be deleted'; if ($script:TrkApply) { $w = 'deleted' }
  TLog ('  total tracking data {0}: {1}' -f $w, (TFmt $script:TrkBytes)) 'White'

  # ============================================================ HALT
  TSection "Turn off: telemetry settings (backed up, undo with -Tracking -UndoTracking)"
  foreach ($u in $Profiles) {
    $who = Split-Path $u -Leaf
    foreach ($e in $Editors) {
      $d = Join-Path $u $e.d; if (-not (Test-Path -LiteralPath $d)) { continue }
      TSetJson "$who $($e.n) telemetry" (Join-Path $d 'User\settings.json') 'telemetry.telemetryLevel' '"off"'
      $argv = Join-Path $u $e.argv
      if (Test-Path -LiteralPath $argv) { TSetJson "$who $($e.n) crash reporter" $argv 'enable-crash-reporter' 'false' } }
    $ffRoot = Join-Path $u 'AppData\Roaming\Mozilla\Firefox\Profiles'
    if (Test-Path -LiteralPath $ffRoot) { foreach ($pr in Get-ChildItem -LiteralPath $ffRoot -Directory) { TFirefoxPrefs $pr.FullName } }
    foreach ($b in $Chromium) {
      if (-not (Test-Path -LiteralPath (Join-Path $u $b.d))) { continue }
      TSetReg "$($b.n) metrics upload policy" $b.pol 'MetricsReportingEnabled' 0 }
  }
  # user environment flags (read by .NET, Claude Code and many command-line tools)
  foreach ($v in @(@('DISABLE_TELEMETRY', '1'), @('DO_NOT_TRACK', '1'), @('DISABLE_ERROR_REPORTING', '1'), @('CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC', '1'))) {
    $cur = [Environment]::GetEnvironmentVariable($v[0], 'User')
    if ($cur -eq $v[1]) { TLog "  already off   user environment $($v[0]) = $cur"; continue }
    $verb = 'would set'; if ($script:TrkApply) { $verb = 'set' }
    TLog "  $verb      user environment $($v[0]) = $($v[1])"
    if ($script:TrkApply) { [Environment]::SetEnvironmentVariable($v[0], $v[1], 'User'); TRecord @{ kind = 'env'; name = $v[0]; old = $cur; label = "env $($v[0])" } } }

  # Windows telemetry (admin)
  TSection "Turn off: Windows diagnostic data (DiagTrack), admin only"
  $svc = Get-Service -Name DiagTrack -ErrorAction SilentlyContinue
  if (-not $svc) { TLog "  DiagTrack service not found" }
  else {
    $start = (Get-CimInstance Win32_Service -Filter "Name='DiagTrack'" -ErrorAction SilentlyContinue).StartMode
    if ($svc.Status -eq 'Stopped' -and $start -eq 'Disabled') { TLog "  already off   DiagTrack service" }
    elseif (-not $IsAdm) { TLog "  DiagTrack is $($svc.Status), startup $start - would be stopped and disabled when run as administrator" 'Yellow' }
    else {
      $verb = 'would stop and disable'; if ($script:TrkApply) { $verb = 'stopped and disabled' }
      TLog "  $verb   DiagTrack service (was $($svc.Status), startup $start)"
      if ($script:TrkApply) {
        $map = @{ Auto = 'Automatic'; Manual = 'Manual'; Disabled = 'Disabled' }; $old = $map["$start"]; if (-not $old) { $old = 'Manual' }
        try { Stop-Service -Name DiagTrack -Force -ErrorAction SilentlyContinue; Set-Service -Name DiagTrack -StartupType Disabled -ErrorAction Stop
              TRecord @{ kind = 'service'; name = 'DiagTrack'; old = $old; wasRunning = ($svc.Status -eq 'Running') } }
        catch { TLog "     could not change DiagTrack: $($_.Exception.Message)" 'Yellow' } } } }
  $tasks = @(
    @{ p = '\Microsoft\Windows\Application Experience\'; n = 'Microsoft Compatibility Appraiser' },
    @{ p = '\Microsoft\Windows\Application Experience\'; n = 'ProgramDataUpdater' },
    @{ p = '\Microsoft\Windows\Customer Experience Improvement Program\'; n = 'Consolidator' },
    @{ p = '\Microsoft\Windows\Customer Experience Improvement Program\'; n = 'UsbCeip' },
    @{ p = '\Microsoft\Windows\Feedback\Siuf\'; n = 'DmClient' })
  foreach ($t in $tasks) {
    $st = Get-ScheduledTask -TaskPath $t.p -TaskName $t.n -ErrorAction SilentlyContinue
    if (-not $st) { continue }
    if ($st.State -eq 'Disabled') { TLog "  already off   task $($t.n)"; continue }
    if (-not $IsAdm) { TLog "  task $($t.n) is $($st.State) - would be disabled when run as administrator" 'Yellow'; continue }
    $verb = 'would disable'; if ($script:TrkApply) { $verb = 'disabled' }
    TLog "  $verb   task $($t.n)"
    if ($script:TrkApply) { try { Disable-ScheduledTask -TaskPath $t.p -TaskName $t.n -ErrorAction Stop | Out-Null; TRecord @{ kind = 'task'; path = $t.p; name = $t.n } }
                     catch { TLog "     could not disable task $($t.n)" 'Yellow' } } }

  if (-not $Apply) {
    TLog "`nPreview only. To do this, run:  cleanup -Tracking -Apply" 'White'
  } else {
    if ($script:TrkManifest.Count -gt 0) {
      New-Item -ItemType Directory -Force -Path $TrkBak | Out-Null
      ConvertTo-Json -InputObject @($script:TrkManifest) -Depth 4 | Set-Content -LiteralPath (Join-Path $TrkBak 'manifest.json') -Encoding UTF8
      TLog "`nSettings backup: $TrkBak  (undo: cleanup -Tracking -UndoTracking)" 'Green' }
    TLog "Restart browsers and editors so the new settings take effect."
  }
  TLog "Log: $TrkLog"
}

# ---------------------------------------------------------------- other drives (hook, report only)
# Not used by the C: install. With -ScanDrive D it only lists large folders and checks a few
# known risk spots on that drive. It never deletes anything.
function Invoke-DriveScan([string]$drive) {
  $d = $drive.TrimEnd('\'); if ($d -notmatch ':$') { $d += ':' }
  if (-not (Test-Path -LiteralPath "$d\")) { Write-Host "Drive $d not found"; return }
  Write-Host "`n== Scan of $d (report only, nothing is deleted) ==" -ForegroundColor Cyan
  $vol = Get-CimInstance Win32_LogicalDisk -Filter "DeviceID='$d'"
  if ($vol) { Write-Host ("  size {0}, free {1}" -f (TFmt $vol.Size), (TFmt $vol.FreeSpace)) }
  foreach ($n in 'autorun.inf') { if (Test-Path -LiteralPath "$d\$n") { Write-Host "  present: $d\$n (autorun file - check it before opening the drive)" -ForegroundColor Yellow } }
  Get-ChildItem -LiteralPath "$d\" -File -Force -ErrorAction SilentlyContinue | Where-Object { $_.Extension -in '.exe', '.scr', '.vbs', '.js', '.ps1', '.bat', '.cmd' } |
    ForEach-Object { Write-Host "  program/script in drive root: $($_.FullName)  ($(TFmt $_.Length))" -ForegroundColor Yellow }
  Get-ChildItem -LiteralPath "$d\" -Directory -Force -ErrorAction SilentlyContinue | Where-Object { -not ($_.Attributes -band [IO.FileAttributes]::ReparsePoint) } | ForEach-Object {
    $s = TSize $_.FullName; if ($s -ge 500MB) { Write-Host ('  {0,10}  {1}' -f (TFmt $s), $_.FullName) } }
}

# Entry point used by cleanup-core.ps1 (and by cleanup.exe, where this file is appended).
function Invoke-TrackingRequest {
  if ($ScanDrive) { Invoke-DriveScan $ScanDrive; return }
  if ($Apply -and -not $UndoTracking -and -not $NoPrompt) {
    $want = $Apply; $Apply = $false
    Invoke-TrackingCleanup                      # preview first
    $ans = Read-Host "`n  -> Delete the tracking data listed above and turn these telemetry settings off? [y/N]"
    if ($ans -notmatch '^[Yy]') { Write-Host "  cancelled - nothing changed"; return }
    $Apply = $want }
  Invoke-TrackingCleanup
}

# cleanup.exe only: the module is appended, so the core script deferred the request to here.
if ((Get-Variable -Name TrkDeferred -ErrorAction SilentlyContinue) -and $TrkDeferred) {
  if (-not (Get-Command Invoke-TrackingCleanup -ErrorAction SilentlyContinue)) { Write-Host "tracking module missing" -ForegroundColor Red; exit 1 }
  Invoke-TrackingRequest
}
