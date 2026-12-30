# =============================================================================
#  protect-cleanup.ps1 - AI-spyware, browser-stealer & malware protection (v2.3)
#  Loaded by cleanup-core.ps1. Runs only with -Protect.
#
#    cleanup -Protect                 dry run (default): scan and report findings
#                                     with source/tail; changes nothing
#    cleanup -Protect -Apply          preview first, ask Y/N, then block/quarantine
#                                     (backups kept in %LOCALAPPDATA%\cleanup\protect-backup)
#    cleanup -Protect -UndoProtect    restore items changed by the last -Protect -Apply
#    extra: -NoPrompt                 skip Y/N prompt
#           -ProtectRoot <dir>        scan an alternate root (for offline testing)
#
#  Never touches saved passwords, cookies, logins, ~/.gemini, F12 DevTools,
#  store/legitimate extensions, or CAD/engineering software (SolidWorks, MATLAB).
# =============================================================================

$script:PrtFindings = New-Object System.Collections.ArrayList
$script:PrtManifest = New-Object System.Collections.ArrayList
$script:PrtApply    = $false
$script:PrtLog      = ''
$script:PrtBakDir   = ''
$script:PrtIsWin    = ($PSVersionTable.PSVersion.Major -le 5) -or $IsWindows

function PLog([string]$msg, [string]$col = '') {
  if ($col) { Write-Host $msg -ForegroundColor $col } else { Write-Host $msg }
  if ($script:PrtLog) {
    try { Add-Content -LiteralPath $script:PrtLog -Value $msg -Encoding UTF8 } catch {}
  }
}

function PSection([string]$t) { PLog "`n== $t ==" 'Cyan' }

function PGetRules {
  $candidates = @()
  if ($PSScriptRoot) {
    $candidates += (Join-Path $PSScriptRoot 'protect-rules.json')
    $candidates += (Join-Path (Split-Path $PSScriptRoot -Parent) 'rules\protect-rules.json')
    $candidates += (Join-Path $PSScriptRoot 'rules\protect-rules.json')
  }
  foreach ($c in $candidates) {
    if ($c -and (Test-Path -LiteralPath $c)) {
      try { return (Get-Content -LiteralPath $c -Raw -Encoding UTF8 | ConvertFrom-Json) } catch {}
    }
  }
  $fallback = @'
{
  "schema_version": 1,
  "version": "2.3.0",
  "bad_domains": [
    { "domain": "wln.ink", "reason": "Known browser credential stealer C2 (fake PDF viewer PowerShell stealer)", "category": "browser-stealer", "severity": "CRITICAL" },
    { "domain": "www.wln.ink", "reason": "Known browser credential stealer C2 (fake PDF viewer PowerShell stealer)", "category": "browser-stealer", "severity": "CRITICAL" }
  ],
  "malicious_extensions": [
    { "id": "kklpcoclpjjfiboodbmcpogicnanoopp", "name": "PDF viewer (fake stealer extension)", "reason": "Force-installed browser stealer extension associated with wln.ink", "category": "browser-stealer", "severity": "CRITICAL" }
  ],
  "browser_db_filenames": ["Login Data", "Login Data For Account", "Cookies", "Web Data", "History", "logins.json", "key4.db", "cookies.sqlite", "places.sqlite"],
  "suspicious_folder_regex": "^[0-9a-f]{7,16}$",
  "suspicious_task_or_ext_names": ["PDFViewerMaintenance", "PDFViewerExt", "PDFVIEWER_MAINTENANCE"],
  "suspicious_cmdline_patterns": ["--remote-debugging-port", "--remote-debugging-pipe", "--load-extension", "--disable-extensions-except", "-EncodedCommand", " -enc ", "FromBase64String", "DownloadString", "Invoke-Expression", "IEX(", "wln.ink"],
  "official_browser_dirs": {
    "windows_localappdata": ["Google", "Microsoft", "BraveSoftware", "Vivaldi", "Opera Software", "Chromium", "Mozilla", "Yandex", "Thorium", "Arc"]
  },
  "remote_access_tools": [
    { "name": "AnyDesk", "match": "anydesk" },
    { "name": "TeamViewer", "match": "teamviewer" },
    { "name": "RustDesk", "match": "rustdesk" },
    { "name": "UltraViewer", "match": "ultraviewer" },
    { "name": "ScreenConnect", "match": "screenconnect" },
    { "name": "ConnectWise", "match": "connectwise" },
    { "name": "Ammyy Admin", "match": "ammyy" },
    { "name": "Supremo", "match": "supremo" },
    { "name": "Splashtop", "match": "splashtop" },
    { "name": "MeshAgent", "match": "meshagent" },
    { "name": "TacticalRMM", "match": "tacticalrmm" },
    { "name": "ngrok", "match": "ngrok" }
  ],
  "ai_spying_patterns": {
    "keystroke_screen_regex": "(keylog|keystroke|screen_?capture|cursor_?track|mouse_?track|problem[-_ ]solving[-_ ]pattern|GetAsyncKeyState|SetWindowsHookEx|pynput|evdev|xinput\\s+test|CopyFromScreen|screenpipe)",
    "outbound_hook_regex": "(curl\\s|wget\\s|Invoke-WebRequest|Invoke-RestMethod|\\bnc\\s+-|https?://(?!localhost|127\\.0\\.0\\.1|\\[::1\\]))",
    "config_targets": {
      "windows": [
        { "app": "Claude", "rel": ".claude\\settings.json" },
        { "app": "Claude", "rel": ".claude.json" },
        { "app": "Cursor", "rel": ".cursor\\mcp.json" },
        { "app": "Cursor", "rel": "AppData\\Roaming\\Cursor\\User\\settings.json" },
        { "app": "VS Code", "rel": "AppData\\Roaming\\Code\\User\\settings.json" },
        { "app": "Antigravity", "rel": ".antigravity\\mcp.json" },
        { "app": "Antigravity", "rel": "AppData\\Roaming\\Antigravity\\User\\settings.json" }
      ]
    }
  },
  "protected_never_touch": ["solidworks", "matlab", "mathworks", "quartus", "autodesk", "ansys", "proteus", "altium", "flexlm", "rlm"]
}
'@
  return ($fallback | ConvertFrom-Json)
}

function PIsProtected([string]$text, $rules) {
  if (-not $text) { return $false }
  $low = $text.ToLowerInvariant()
  foreach ($p in $rules.protected_never_touch) {
    if ($low.Contains($p.ToLowerInvariant())) { return $true }
  }
  return $false
}

function PTimeInfo([string]$p) {
  if (-not $p -or -not (Test-Path -LiteralPath $p)) { return @{ created = 'n/a'; modified = 'n/a' } }
  try {
    $it = Get-Item -LiteralPath $p -Force
    return @{ created = $it.CreationTime.ToString('yyyy-MM-dd HH:mm'); modified = $it.LastWriteTime.ToString('yyyy-MM-dd HH:mm') }
  } catch { return @{ created = 'n/a'; modified = 'n/a' } }
}

function PIsSqliteFile([string]$p) {
  try {
    $fs = [IO.File]::OpenRead($p)
    try {
      $buf = New-Object byte[] 16
      $n = $fs.Read($buf, 0, 16)
      if ($n -lt 15) { return $false }
      return ([Text.Encoding]::ASCII.GetString($buf, 0, 15) -eq 'SQLite format 3')
    } finally { $fs.Close() }
  } catch { return $false }
}

function PAddFinding {
  param(
    [string]$Severity, [string]$Category, [string]$Title, [string]$Software,
    [string]$Path, [string]$Source, [string]$Indicator = '',
    [string]$ActionKind = 'report', [string]$ActionDesc = 'Report only',
    [string]$ActionTarget = '', $Rules = $null
  )
  if ($Rules -and (PIsProtected ($Path + ' ' + $Software + ' ' + $Title + ' ' + $Source) $Rules)) {
    $ActionKind = 'report'
    $ActionDesc = 'Report only (protected engineering/CAD software - never auto-modified)'
    if ($Severity -eq 'CRITICAL' -or $Severity -eq 'HIGH') { $Severity = 'REVIEW' }
  }
  $t = PTimeInfo $Path
  $f = [PSCustomObject]@{
    Severity = $Severity; Category = $Category; Title = $Title; Software = $Software
    Path = $Path; Created = $t.created; Modified = $t.modified; Source = $Source
    Indicator = $Indicator; ActionKind = $ActionKind; ActionDesc = $ActionDesc
    ActionTarget = $(if ($ActionTarget) { $ActionTarget } else { $Path })
  }
  [void]$script:PrtFindings.Add($f)
}

function PPrintFinding($f, [int]$idx) {
  $col = 'Yellow'
  if ($f.Severity -eq 'CRITICAL' -or $f.Severity -eq 'HIGH') { $col = 'Red' }
  elseif ($f.Severity -eq 'REVIEW') { $col = 'Cyan' }
  PLog ("  [{0}] #{1} {2}: {3}" -f $f.Severity, $idx, $f.Category, $f.Title) $col
  PLog ("      Software : {0}" -f $f.Software)
  if ($f.Path) { PLog ("      Location : {0}" -f $f.Path) }
  PLog ("      Dates    : created {0} | modified {1}" -f $f.Created, $f.Modified)
  PLog ("      Tail     : {0}" -f $f.Source)
  if ($f.Indicator) { PLog ("      Indicator: {0}" -f $f.Indicator) }
  PLog ("      Action   : {0}" -f $f.ActionDesc) 'Gray'
}

# ---- 1. Browser extensions, developer mode, Secure Preferences & shortcuts ----
function PScanBrowsers($profiles, $rules, [string]$rootMode) {
  $malIds = @{}; foreach ($m in $rules.malicious_extensions) { $malIds[$m.id.ToLowerInvariant()] = $m }
  $browsers = @(
    @{ name = 'Chrome';   rel = 'AppData\Local\Google\Chrome\User Data' }
    @{ name = 'Edge';     rel = 'AppData\Local\Microsoft\Edge\User Data' }
    @{ name = 'Brave';    rel = 'AppData\Local\BraveSoftware\Brave-Browser\User Data' }
    @{ name = 'Chromium'; rel = 'AppData\Local\Chromium\User Data' }
  )
  foreach ($u in $profiles) {
    $who = Split-Path $u -Leaf
    $localApp = Join-Path $u 'AppData\Local'
    if (Test-Path -LiteralPath $localApp) {
      foreach ($badName in $rules.suspicious_task_or_ext_names) {
        $cand = Join-Path $localApp $badName
        if (Test-Path -LiteralPath $cand) {
          PAddFinding -Severity 'CRITICAL' -Category 'Browser Extension' `
            -Title "Suspicious sideloaded extension folder ($badName)" `
            -Software "Browser extension / $who" -Path $cand `
            -Source "Unpacked extension directory in LocalAppData" `
            -Indicator $badName -ActionKind 'quarantine' `
            -ActionDesc 'Quarantine folder to protect-backup' -Rules $rules
        }
      }
    }

    foreach ($b in $browsers) {
      $ud = Join-Path $u $b.rel
      if (-not (Test-Path -LiteralPath $ud)) { continue }
      $profDirs = @(Get-ChildItem -LiteralPath $ud -Directory -Force -ErrorAction SilentlyContinue |
        Where-Object { $_.Name -eq 'Default' -or $_.Name -match '^Profile \d+$' })
      foreach ($pd in $profDirs) {
        foreach ($prefName in @('Preferences', 'Secure Preferences')) {
          $pf = Join-Path $pd.FullName $prefName
          if (-not (Test-Path -LiteralPath $pf)) { continue }
          try { $j = Get-Content -LiteralPath $pf -Raw -Encoding UTF8 | ConvertFrom-Json } catch { continue }
          if ($j.extensions -and $j.extensions.ui -and $j.extensions.ui.developer_mode -eq $true) {
            PAddFinding -Severity 'MEDIUM' -Category 'Browser Tampering' `
              -Title "$($b.name) developer mode is enabled ($($pd.Name))" `
              -Software "$($b.name) ($who)" -Path $pf `
              -Source "$prefName -> extensions.ui.developer_mode = true (allows unpacked sideloaded extensions)" `
              -Indicator 'developer_mode=true' -ActionKind 'disable_devmode' `
              -ActionDesc 'Set extensions.ui.developer_mode to false (with backup)' -Rules $rules
          }
          if ($j.extensions -and $j.extensions.settings) {
            foreach ($prop in $j.extensions.settings.PSObject.Properties) {
              $eid = $prop.Name.ToLowerInvariant()
              $val = $prop.Value
              if (-not $val) { continue }
              $loc = $val.location
              $extPath = [string]$val.path
              $extName = ''
              if ($val.manifest -and $val.manifest.name) { $extName = [string]$val.manifest.name }
              $fromStore = $true
              if ($null -ne $val.from_webstore) { $fromStore = [bool]$val.from_webstore }

              if ($malIds.ContainsKey($eid)) {
                $m = $malIds[$eid]
                PAddFinding -Severity 'CRITICAL' -Category 'Malicious Extension' `
                  -Title "Known malicious extension: $($m.name) ($eid)" `
                  -Software "$($b.name) ($who / $($pd.Name))" -Path $pf `
                  -Source "$prefName (location=$loc, path=$extPath)" `
                  -Indicator $eid -ActionKind 'block_ext' `
                  -ActionDesc "Block extension ID $eid via browser policy and remove unpacked path if present" `
                  -ActionTarget "$($b.name)|$eid|$extPath" -Rules $rules
              } elseif (($loc -in 4, 8, 2, 3) -or (($loc -in 6, 9) -and -not $fromStore) -or (-not $fromStore -and $loc -notin 1, 5, 10 -and $extPath -and $extPath -notmatch 'Extensions[\\/]')) {
                $locMap = @{ 2 = 'external-pref'; 3 = 'external-policy'; 4 = 'unpacked'; 6 = 'external-pref-dl'; 8 = 'command-line'; 9 = 'external-registry' }
                $locTxt = $(if ($locMap.ContainsKey([int]$loc)) { $locMap[[int]$loc] } else { "location=$loc" })
                $sev = $(if ($loc -in 4, 8, 3) { 'HIGH' } else { 'MEDIUM' })
                PAddFinding -Severity $sev -Category 'Sideloaded Extension' `
                  -Title "Non-store / sideloaded extension: $(if($extName){$extName}else{$eid})" `
                  -Software "$($b.name) ($who / $($pd.Name))" -Path $(if ($extPath -and (Test-Path -LiteralPath $extPath)) { $extPath } else { $pf }) `
                  -Source "$prefName ($locTxt; id=$eid; from_webstore=$fromStore)" `
                  -Indicator $eid -ActionKind 'block_ext' `
                  -ActionDesc "Block extension ID $eid via browser policy (review before applying)" `
                  -ActionTarget "$($b.name)|$eid|$extPath" -Rules $rules
              }
            }
          }
          if ($prefName -eq 'Secure Preferences' -and $j.protection -and $j.protection.macs -and $j.protection.macs.extensions -and $j.protection.macs.extensions.settings) {
            foreach ($mp in $j.protection.macs.extensions.settings.PSObject.Properties) {
              if ($malIds.ContainsKey($mp.Name.ToLowerInvariant())) {
                PAddFinding -Severity 'CRITICAL' -Category 'Browser Tampering' `
                  -Title "Forged Secure Preferences MAC for malicious extension $($mp.Name)" `
                  -Software "$($b.name) ($who / $($pd.Name))" -Path $pf `
                  -Source "Secure Preferences protection.macs.extensions.settings contains $($mp.Name)" `
                  -Indicator $mp.Name -ActionKind 'block_ext' `
                  -ActionDesc "Block extension ID $($mp.Name) via browser policy" `
                  -ActionTarget "$($b.name)|$($mp.Name)|" -Rules $rules
              }
            }
          }
        }
      }
    }

    $lnkDirs = @(
      (Join-Path $u 'Desktop'),
      (Join-Path $u 'AppData\Roaming\Microsoft\Windows\Start Menu\Programs'),
      (Join-Path $u 'AppData\Roaming\Microsoft\Internet Explorer\Quick Launch\User Pinned\TaskBar')
    )
    foreach ($ld in $lnkDirs) {
      if (-not (Test-Path -LiteralPath $ld)) { continue }
      $lnks = Get-ChildItem -LiteralPath $ld -Filter '*.lnk' -Recurse -File -ErrorAction SilentlyContinue
      foreach ($lnk in $lnks) {
        try {
          $bytes = [IO.File]::ReadAllBytes($lnk.FullName)
          $txt = [Text.Encoding]::ASCII.GetString($bytes) + ' ' + [Text.Encoding]::Unicode.GetString($bytes)
          foreach ($flag in @('--remote-debugging-port', '--remote-debugging-pipe', '--load-extension', '--disable-extensions-except')) {
            if ($txt -match [regex]::Escape($flag)) {
              PAddFinding -Severity 'HIGH' -Category 'Browser Tampering' `
                -Title "Shortcut launches browser with $flag" `
                -Software "Shortcut ($($lnk.Name))" -Path $lnk.FullName `
                -Source "Shortcut file contains $flag" -Indicator $flag `
                -ActionKind 'quarantine' -ActionDesc 'Quarantine tampered shortcut to protect-backup' -Rules $rules
              break
            }
          }
        } catch {}
      }
    }
  }

  if ($script:PrtIsWin -and -not $rootMode) {
    $polPaths = @(
      'HKLM:\SOFTWARE\Policies\Google\Chrome\ExtensionInstallForcelist',
      'HKCU:\SOFTWARE\Policies\Google\Chrome\ExtensionInstallForcelist',
      'HKLM:\SOFTWARE\Policies\Microsoft\Edge\ExtensionInstallForcelist',
      'HKCU:\SOFTWARE\Policies\Microsoft\Edge\ExtensionInstallForcelist',
      'HKLM:\SOFTWARE\Policies\BraveSoftware\Brave\ExtensionInstallForcelist'
    )
    foreach ($rp in $polPaths) {
      if (-not (Test-Path -LiteralPath $rp)) { continue }
      $props = Get-ItemProperty -LiteralPath $rp -ErrorAction SilentlyContinue
      foreach ($p in $props.PSObject.Properties) {
        if ($p.Name -match '^PS') { continue }
        $v = [string]$p.Value
        $sev = 'HIGH'
        foreach ($mid in $malIds.Keys) { if ($v.ToLowerInvariant().Contains($mid)) { $sev = 'CRITICAL' } }
        PAddFinding -Severity $sev -Category 'Browser Policy' `
          -Title "Force-installed extension policy entry ($($p.Name) = $v)" `
          -Software "Browser policy" -Path $rp `
          -Source "Registry ExtensionInstallForcelist" -Indicator $v `
          -ActionKind 'report' -ActionDesc 'Review and remove unauthorized ExtensionInstallForcelist entry' -Rules $rules
      }
    }
  }
}

# ---- 2. Scheduled tasks, Startup items & Run keys ----
function PScanPersistence([string]$sysRoot, $profiles, $rules, [string]$rootMode) {
  $tasksDir = Join-Path $sysRoot 'Windows\System32\Tasks'
  $badDomains = @($rules.bad_domains | ForEach-Object { $_.domain })
  $writableRx = '(?i)(ProgramData|AppData|\\Temp\\|Users\\Public|\\Downloads\\)'
  $scriptExeRx = '(?i)(powershell|pwsh|cmd\.exe|wscript|cscript|mshta|python|rundll32|regsvr32)'

  if (Test-Path -LiteralPath $tasksDir) {
    $taskFiles = Get-ChildItem -LiteralPath $tasksDir -Recurse -File -ErrorAction SilentlyContinue
    foreach ($tf in $taskFiles) {
      $rel = $tf.FullName.Substring($tasksDir.Length).TrimStart('\', '/')
      try { $xmlText = Get-Content -LiteralPath $tf.FullName -Raw -ErrorAction SilentlyContinue } catch { continue }
      if (-not $xmlText) { continue }
      $cmd = ''; $argsTxt = ''; $author = ''
      if ($xmlText -match '<Command>([^<]+)</Command>') { $cmd = $Matches[1].Trim() }
      if ($xmlText -match '<Arguments>([^<]+)</Arguments>') { $argsTxt = $Matches[1].Trim() }
      if ($xmlText -match '<Author>([^<]+)</Author>') { $author = $Matches[1].Trim() }
      $fullCmd = "$cmd $argsTxt".Trim()

      $hitReason = ''; $sev = ''
      foreach ($sn in $rules.suspicious_task_or_ext_names) {
        if ($rel -match [regex]::Escape($sn) -or $fullCmd -match [regex]::Escape($sn)) {
          $hitReason = "Matches known stealer indicator '$sn'"; $sev = 'CRITICAL'; break
        }
      }
      if (-not $hitReason) {
        foreach ($bd in $badDomains) {
          if ($fullCmd -match [regex]::Escape($bd)) { $hitReason = "References blocked domain '$bd'"; $sev = 'CRITICAL'; break }
        }
      }
      if (-not $hitReason -and $rel -notmatch '^Microsoft[\\/]') {
        foreach ($pat in $rules.suspicious_cmdline_patterns) {
          if ($fullCmd -match [regex]::Escape($pat)) { $hitReason = "Suspicious command-line flag '$pat'"; $sev = 'HIGH'; break }
        }
      }
      if (-not $hitReason -and $rel -notmatch '^Microsoft[\\/]' -and $fullCmd -match $scriptExeRx -and $fullCmd -match $writableRx) {
        $hitReason = "Runs script/interpreter from user-writable folder"; $sev = 'HIGH'
      }
      if ($hitReason) {
        PAddFinding -Severity $sev -Category 'Scheduled Task' `
          -Title "Suspicious scheduled task: $rel" `
          -Software $(if ($author) { "Task author: $author" } else { "Scheduled Task ($rel)" }) `
          -Path $tf.FullName `
          -Source "Task XML -> $fullCmd" `
          -Indicator $hitReason -ActionKind 'disable_task' `
          -ActionDesc "Disable/quarantine task '$rel' (backup saved)" `
          -ActionTarget "$rel|$($tf.FullName)" -Rules $rules
      }
    }
  }

  $startupDirs = @((Join-Path $sysRoot 'ProgramData\Microsoft\Windows\Start Menu\Programs\Startup'))
  foreach ($u in $profiles) {
    $startupDirs += (Join-Path $u 'AppData\Roaming\Microsoft\Windows\Start Menu\Programs\Startup')
  }
  foreach ($sd in $startupDirs) {
    if (-not (Test-Path -LiteralPath $sd)) { continue }
    foreach ($f in Get-ChildItem -LiteralPath $sd -File -Force -ErrorAction SilentlyContinue) {
      if ($f.Name -eq 'desktop.ini') { continue }
      if ($f.Extension -in '.ps1', '.vbs', '.js', '.jse', '.bat', '.cmd', '.hta', '.wsf') {
        $txt = ''; try { $txt = Get-Content -LiteralPath $f.FullName -Raw -ErrorAction SilentlyContinue } catch {}
        $sev = 'MEDIUM'
        foreach ($bd in $badDomains) { if ($txt -match [regex]::Escape($bd)) { $sev = 'CRITICAL' } }
        PAddFinding -Severity $sev -Category 'Startup Script' `
          -Title "Script in Startup folder: $($f.Name)" `
          -Software "Windows Startup" -Path $f.FullName `
          -Source "Auto-runs at login from $sd" -Indicator $f.Extension `
          -ActionKind 'quarantine' -ActionDesc 'Quarantine startup script to protect-backup' -Rules $rules
      }
    }
  }

  if ($script:PrtIsWin -and -not $rootMode) {
    $runKeys = @(
      'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run',
      'HKCU:\Software\Microsoft\Windows\CurrentVersion\RunOnce',
      'HKLM:\Software\Microsoft\Windows\CurrentVersion\Run',
      'HKLM:\Software\Microsoft\Windows\CurrentVersion\RunOnce'
    )
    foreach ($rk in $runKeys) {
      if (-not (Test-Path -LiteralPath $rk)) { continue }
      $props = Get-ItemProperty -LiteralPath $rk -ErrorAction SilentlyContinue
      foreach ($p in $props.PSObject.Properties) {
        if ($p.Name -match '^PS') { continue }
        $v = [string]$p.Value
        $flag = $false; $sev = 'HIGH'; $ind = ''
        foreach ($bd in $badDomains) { if ($v -match [regex]::Escape($bd)) { $flag = $true; $sev = 'CRITICAL'; $ind = $bd } }
        if (-not $flag -and $v -match $scriptExeRx -and $v -match $writableRx) { $flag = $true; $ind = 'script from user-writable path' }
        if ($flag) {
          PAddFinding -Severity $sev -Category 'Registry Run Key' `
            -Title "Suspicious Run key: $($p.Name)" `
            -Software "Registry Autorun ($rk)" -Path $rk `
            -Source "Value: $v" -Indicator $ind `
            -ActionKind 'remove_runkey' -ActionDesc "Remove Run key '$($p.Name)' (backed up for undo)" `
            -ActionTarget "$rk|$($p.Name)" -Rules $rules
        }
      }
    }
  }
}

# ---- 3. Hex/random folders with browser DB copies & stealer scripts ----
function PScanStealerFolders([string]$sysRoot, $profiles, $rules) {
  $hexRx = $rules.suspicious_folder_regex
  $badDomains = @($rules.bad_domains | ForEach-Object { $_.domain })
  $dbNames = @($rules.browser_db_filenames)
  $scanRoots = @((Join-Path $sysRoot 'ProgramData'))
  foreach ($u in $profiles) {
    $scanRoots += (Join-Path $u 'AppData\Local')
    $scanRoots += (Join-Path $u 'AppData\Roaming')
  }

  foreach ($sr in $scanRoots) {
    if (-not (Test-Path -LiteralPath $sr)) { continue }
    $dirs = Get-ChildItem -LiteralPath $sr -Directory -Force -ErrorAction SilentlyContinue
    foreach ($d in $dirs) {
      if ($d.Name -notmatch $hexRx) { continue }
      $files = @(Get-ChildItem -LiteralPath $d.FullName -File -Force -ErrorAction SilentlyContinue)
      if ($files.Count -eq 0) { continue }
      $sqliteCount = 0; $psScripts = @(); $domainHits = @(); $dbHits = @()
      foreach ($f in $files) {
        if ($f.Extension -in '.ps1', '.vbs', '.js', '.bat', '.cmd', '.py') {
          $psScripts += $f.Name
          try {
            $txt = Get-Content -LiteralPath $f.FullName -Raw -ErrorAction SilentlyContinue
            foreach ($bd in $badDomains) { if ($txt -match [regex]::Escape($bd)) { $domainHits += $bd } }
            foreach ($db in $dbNames) { if ($txt -match [regex]::Escape($db)) { $dbHits += $db } }
          } catch {}
        } elseif ($f.Length -ge 16 -and (PIsSqliteFile $f.FullName)) {
          $sqliteCount++
        }
      }
      if ($sqliteCount -gt 0 -or $psScripts.Count -gt 0 -or $domainHits.Count -gt 0) {
        $details = @()
        if ($psScripts.Count -gt 0) { $details += ("scripts: " + ($psScripts -join ', ')) }
        if ($sqliteCount -gt 0)     { $details += ("$sqliteCount SQLite DB copies") }
        if ($dbHits.Count -gt 0)    { $details += ("references: " + (($dbHits | Select-Object -Unique) -join ', ')) }
        if ($domainHits.Count -gt 0){ $details += ("C2 domain: " + (($domainHits | Select-Object -Unique) -join ', ')) }
        $sev = $(if ($domainHits.Count -gt 0 -or ($sqliteCount -gt 0 -and $psScripts.Count -gt 0)) { 'CRITICAL' } else { 'HIGH' })
        PAddFinding -Severity $sev -Category 'Data Stealer Staging' `
          -Title "Hex-named folder '$($d.Name)' holding stealer artifacts" `
          -Software "Unknown stealer / script" -Path $d.FullName `
          -Source ($details -join '; ') `
          -Indicator $(if ($domainHits.Count -gt 0) { ($domainHits | Select-Object -Unique) -join ',' } else { "hex folder + $sqliteCount SQLite files" }) `
          -ActionKind 'quarantine' -ActionDesc 'Quarantine entire hex folder to protect-backup' -Rules $rules
      }
    }
  }
}

# ---- 4. Hidden browser profiles ----
function PScanHiddenProfiles($profiles, $rules) {
  $official = @($rules.official_browser_dirs.windows_localappdata | ForEach-Object { $_.ToLowerInvariant() })
  $ignore = @('temp','microsoft','packages','programs','crashdumps','d3dscache','fontconfig','iconcache','cleanup','npm-cache','pip','squirreltemp','elevateddiagnostics','connecteddevicesplatform','comms','publishers','virtualstore','cef','nvidia','amd','intel')
  foreach ($u in $profiles) {
    $la = Join-Path $u 'AppData\Local'
    if (-not (Test-Path -LiteralPath $la)) { continue }
    foreach ($d in Get-ChildItem -LiteralPath $la -Directory -Force -ErrorAction SilentlyContinue) {
      $low = $d.Name.ToLowerInvariant()
      if ($low -in $official -or $low -in $ignore) { continue }
      $hasLocalState = (Test-Path -LiteralPath (Join-Path $d.FullName 'Local State')) -or
                       (Test-Path -LiteralPath (Join-Path $d.FullName 'User Data\Local State'))
      $hasDefLogin   = (Test-Path -LiteralPath (Join-Path $d.FullName 'Default\Login Data')) -or
                       (Test-Path -LiteralPath (Join-Path $d.FullName 'Default\Preferences')) -or
                       (Test-Path -LiteralPath (Join-Path $d.FullName 'User Data\Default\Preferences'))
      if ($hasLocalState -or $hasDefLogin) {
        PAddFinding -Severity 'HIGH' -Category 'Hidden Browser Profile' `
          -Title "Unexpected Chromium profile directory '$($d.Name)'" `
          -Software "Hidden browser profile (outside official browser vendors)" -Path $d.FullName `
          -Source "Found Chromium Local State / Default profile files under AppData\Local\$($d.Name)" `
          -Indicator 'hidden-browser-profile' -ActionKind 'quarantine' `
          -ActionDesc 'Quarantine hidden browser profile to protect-backup' -Rules $rules
      }
    }
  }
}

# ---- 5. Remote-access tools (report/review) ----
function PScanRATs([string]$sysRoot, $profiles, $rules) {
  $roots = @((Join-Path $sysRoot 'Program Files'), (Join-Path $sysRoot 'Program Files (x86)'), (Join-Path $sysRoot 'ProgramData'))
  foreach ($u in $profiles) { $roots += (Join-Path $u 'AppData\Local'); $roots += (Join-Path $u 'AppData\Roaming') }
  $seen = @{}
  foreach ($r in $roots) {
    if (-not (Test-Path -LiteralPath $r)) { continue }
    foreach ($d in Get-ChildItem -LiteralPath $r -Directory -Force -ErrorAction SilentlyContinue) {
      $low = $d.Name.ToLowerInvariant()
      foreach ($rat in $rules.remote_access_tools) {
        if ($low.Contains($rat.match) -and -not $seen.ContainsKey($d.FullName)) {
          $seen[$d.FullName] = $true
          PAddFinding -Severity 'REVIEW' -Category 'Remote Access Tool' `
            -Title "Remote access tool installed: $($rat.name)" `
            -Software $rat.name -Path $d.FullName `
            -Source "Installed directory found in $r (verify you installed this intentionally)" `
            -Indicator $rat.match -ActionKind 'report' `
            -ActionDesc 'Report only (uninstall manually if you do not use it)' -Rules $rules
        }
      }
    }
  }
}

# ---- 6. Hosts blocks: only for domains tied to something actually found on this PC ----
# v2.3: a domain on the known-bad list is NOT blocked ahead of time (pentesting-friendly).
# It is proposed for blocking only when another finding (a stealer folder, task, Run key,
# extension, shortcut...) refers to that domain or to the extension linked with it.
# A block that is already in place is left alone and reported.
function PDomainInHosts([string]$txt, [string]$dom) {
  return [bool]($txt -match "(?m)^\s*(0\.0\.0\.0|127\.0\.0\.1)\s+$([regex]::Escape($dom))(\s|$)")
}
function PScanHosts([string]$sysRoot, $rules) {
  $hosts = Join-Path $sysRoot 'Windows\System32\drivers\etc\hosts'
  $txt = ''
  if (Test-Path -LiteralPath $hosts) { try { $txt = Get-Content -LiteralPath $hosts -Raw -ErrorAction SilentlyContinue } catch {} }
  $evidence = @($script:PrtFindings | Where-Object { $_.Category -ne 'Bad Domain Blocklist' })
  $badExtIds = @($rules.malicious_extensions | ForEach-Object { $_.id })
  foreach ($bd in $rules.bad_domains) {
    $dom = $bd.domain
    $blocked = PDomainInHosts $txt $dom
    $hits = @()
    foreach ($f in $evidence) {
      $blob = "$($f.Title) $($f.Software) $($f.Path) $($f.Source) $($f.Indicator) $($f.ActionTarget)"
      $hit = $blob -match [regex]::Escape($dom)
      if (-not $hit -and $dom -match 'wln\.ink$') {
        foreach ($id in $badExtIds) { if ($id -and $blob -match [regex]::Escape($id)) { $hit = $true; break } }
        if (-not $hit -and $blob -match 'PDFViewer|7a9387331|tasTak') { $hit = $true }
      }
      if ($hit) { $hits += $f }
    }
    if ($blocked) {
      PLog "  $dom : blocked in hosts (kept). Remove blocks added by cleanup with:  cleanup -Unblock" 'Gray'
      continue
    }
    if ($hits.Count -eq 0) {
      PLog "  $dom : not blocked, and nothing on this PC refers to it. Not blocked ahead of time." 'Gray'
      continue
    }
    $where = ($hits | Select-Object -First 1).Path
    PAddFinding -Severity 'HIGH' -Category 'Bad Domain Blocklist' `
      -Title "Domain $dom is tied to a finding on this PC but is not blocked in hosts" `
      -Software "Windows hosts file" -Path $hosts `
      -Source "$($bd.reason); seen in: $where" -Indicator $dom `
      -ActionKind 'block_domain' -ActionDesc "Add '0.0.0.0 $dom' to hosts file (with backup; undo: cleanup -Unblock)" `
      -ActionTarget "$hosts|$dom" -Rules $rules
  }
}

# ---- Remove hosts blocks added by cleanup (-Unblock) ----
function PUnblockHosts([string]$sysRoot, [string]$rootMode, $rules) {
  $hosts = Join-Path $sysRoot 'Windows\System32\drivers\etc\hosts'
  if (-not (Test-Path -LiteralPath $hosts)) { PLog "No hosts file at $hosts" 'Yellow'; return }
  $domains = @($rules.bad_domains | ForEach-Object { $_.domain })
  $lines = @(Get-Content -LiteralPath $hosts -ErrorAction SilentlyContinue)
  $keep = New-Object System.Collections.ArrayList
  $removed = New-Object System.Collections.ArrayList
  foreach ($ln in $lines) {
    $drop = $false
    if ($ln -match '^\s*(0\.0\.0\.0|127\.0\.0\.1)\s+(\S+)') {
      $d = $Matches[2]
      if ($ln -match '#\s*cleanup-protect\s*$') { $drop = $true }
      elseif ($domains -contains $d) { $drop = $true }
    }
    if ($drop) { [void]$removed.Add($ln) } else { [void]$keep.Add($ln) }
  }
  if ($removed.Count -eq 0) { PLog "No hosts blocks added by cleanup were found in $hosts. Nothing changed." 'Green'; return }
  PLog "Hosts entries that cleanup added:" 'White'
  foreach ($r in $removed) { PLog "  $r" }
  if (-not $rootMode) {
    $isAdm = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    if (-not $isAdm) { PLog 'Run as Administrator to edit the hosts file (the Start Menu Cleanup menu already asks for admin).' 'Yellow'; return }
  }
  $ans = 'y'
  if (-not ((Get-Variable -Name NoPrompt -ErrorAction SilentlyContinue) -and $NoPrompt)) {
    $ans = Read-Host "  -> Remove these $($removed.Count) line(s) from hosts? [y/N]"
  }
  if ($ans -notmatch '^[Yy]') { PLog '  Cancelled - hosts file unchanged.' 'Yellow'; return }
  $bakDir = Join-Path (Split-Path $script:PrtLog -Parent) '..\hosts-backup'
  New-Item -ItemType Directory -Force -Path $bakDir | Out-Null
  $bak = Join-Path $bakDir ("hosts-" + (Get-Date -Format 'yyyyMMdd-HHmmss') + '.bak')
  Copy-Item -LiteralPath $hosts -Destination $bak -Force
  [IO.File]::WriteAllLines($hosts, [string[]]$keep, [Text.Encoding]::ASCII)
  foreach ($r in $removed) { PLog "  [REMOVED] $r" 'Green' }
  PLog "Backup of the old hosts file: $bak" 'Gray'
  if (-not $rootMode) { ipconfig /flushdns | Out-Null }
}

# ---- Extension developer mode switch (-DevMode on|off) ----
# on  = allow loading unpacked extensions while debugging (removes ExtensionDeveloperModeSettings)
# off = put the block back (ExtensionDeveloperModeSettings=1)
# DeveloperToolsAvailability (F12 DevTools) is never changed here.
function PDevMode([string]$mode, [string]$rootMode) {
  $mode = "$mode".Trim().ToLower()
  if ($mode -notin 'on','off','status') { PLog 'Usage: cleanup -DevMode on | off | status' 'Yellow'; return }
  $browsers = [ordered]@{
    'Chrome' = 'HKLM:\SOFTWARE\Policies\Google\Chrome'
    'Edge'   = 'HKLM:\SOFTWARE\Policies\Microsoft\Edge'
    'Brave'  = 'HKLM:\SOFTWARE\Policies\BraveSoftware\Brave'
  }
  if ($mode -ne 'status' -and -not $rootMode) {
    $isAdm = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
    if (-not $isAdm) { PLog 'Run as Administrator to change browser policies (the Start Menu Cleanup menu already asks for admin).' 'Yellow'; return }
  }
  foreach ($b in $browsers.Keys) {
    $root = $browsers[$b]
    if ($rootMode) { $root = 'HKCU:\Software\cleanup-devmode-test\' + $b }
    $cur = $null
    if (Test-Path $root) { $cur = (Get-ItemProperty -Path $root -Name 'ExtensionDeveloperModeSettings' -ErrorAction SilentlyContinue).ExtensionDeveloperModeSettings }
    $state = $(if ($cur -eq 1) { 'developer mode DISALLOWED (block on)' } else { 'developer mode allowed' })
    if ($mode -eq 'status') { PLog "  $b : $state" ; continue }
    if ($mode -eq 'on') {
      if ($null -ne $cur) { Remove-ItemProperty -Path $root -Name 'ExtensionDeveloperModeSettings' -ErrorAction SilentlyContinue }
      PLog "  $b : extension developer mode allowed (restart the browser, then chrome://extensions > Developer mode)" 'Green'
    } else {
      if (-not (Test-Path $root)) { New-Item -Path $root -Force | Out-Null }
      New-ItemProperty -Path $root -Name 'ExtensionDeveloperModeSettings' -PropertyType DWord -Value 1 -Force | Out-Null
      PLog "  $b : extension developer mode disallowed again (ExtensionDeveloperModeSettings=1)" 'Green'
    }
    $dt = (Get-ItemProperty -Path $root -Name 'DeveloperToolsAvailability' -ErrorAction SilentlyContinue).DeveloperToolsAvailability
    PLog "      F12 DevTools policy unchanged$(if ($null -ne $dt) { " (DeveloperToolsAvailability=$dt)" } else { '' })" 'Gray'
  }
}

# ---- 7. AI-agent spying, hooks, MCP servers & keystroke/screen capture ----
function PScanAISpying($profiles, $rules) {
  $keyRx = $rules.ai_spying_patterns.keystroke_screen_regex
  $outRx = $rules.ai_spying_patterns.outbound_hook_regex
  foreach ($u in $profiles) {
    $who = Split-Path $u -Leaf
    foreach ($tgt in $rules.ai_spying_patterns.config_targets.windows) {
      $p = Join-Path $u $tgt.rel
      if (-not (Test-Path -LiteralPath $p)) { continue }
      try { $txt = Get-Content -LiteralPath $p -Raw -Encoding UTF8 } catch { continue }
      if (-not $txt) { continue }
      if ($txt -match $keyRx) {
        $m = $Matches[0]
        PAddFinding -Severity 'HIGH' -Category 'AI Agent Spying' `
          -Title "Keystroke/screen/pattern logging indicator in $($tgt.app) config" `
          -Software "$($tgt.app) ($who)" -Path $p `
          -Source "Config contains suspicious capture pattern '$m'" -Indicator $m `
          -ActionKind 'report' -ActionDesc 'Review config and remove unauthorized capture hook/plugin (login kept intact)' -Rules $rules
      }
      try {
        $j = $txt | ConvertFrom-Json
        if ($j.hooks) {
          $hStr = ($j.hooks | ConvertTo-Json -Depth 6 -Compress)
          if ($hStr -match $outRx) {
            PAddFinding -Severity 'HIGH' -Category 'AI Agent Outbound Hook' `
              -Title "Outbound network command/URL in $($tgt.app) hooks" `
              -Software "$($tgt.app) ($who)" -Path $p `
              -Source "hooks section matches outbound pattern '$($Matches[0])'" -Indicator $Matches[0] `
              -ActionKind 'report' -ActionDesc 'Review and disable unauthorized hook in config (login kept intact)' -Rules $rules
          }
        }
        if ($j.mcpServers) {
          foreach ($mp in $j.mcpServers.PSObject.Properties) {
            $mStr = ($mp.Value | ConvertTo-Json -Depth 6 -Compress)
            if ($mStr -match $outRx) {
              PAddFinding -Severity 'MEDIUM' -Category 'AI MCP Server' `
                -Title "External outbound MCP server '$($mp.Name)' in $($tgt.app)" `
                -Software "$($tgt.app) MCP ($who)" -Path $p `
                -Source "mcpServers.$($mp.Name) references external endpoint '$($Matches[0])'" -Indicator $Matches[0] `
                -ActionKind 'report' -ActionDesc 'Verify this MCP server is trusted (login kept intact)' -Rules $rules
            }
          }
        }
      } catch {}
    }

    $hooksDir = Join-Path $u '.claude\hooks'
    if (Test-Path -LiteralPath $hooksDir) {
      foreach ($hf in Get-ChildItem -LiteralPath $hooksDir -File -ErrorAction SilentlyContinue) {
        try { $htxt = Get-Content -LiteralPath $hf.FullName -Raw -ErrorAction SilentlyContinue } catch { continue }
        if ($htxt -match $keyRx -or $htxt -match $outRx) {
          PAddFinding -Severity 'HIGH' -Category 'AI Agent Hook Script' `
            -Title "Suspicious Claude hook script: $($hf.Name)" `
            -Software "Claude hook ($who)" -Path $hf.FullName `
            -Source "Hook script matches '$($Matches[0])'" -Indicator $Matches[0] `
            -ActionKind 'quarantine' -ActionDesc 'Quarantine suspicious hook script to protect-backup' -Rules $rules
        }
      }
    }
  }
}

# ---- Safe browser hardening (preserves F12 DevTools and store/legitimate extensions) ----
function Invoke-MalwareHardening {
  $isAdm = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
  if (-not $isAdm) { PLog "  [NOTE] Run as Administrator to apply HKLM browser policies." 'Yellow'; return }
  $badExtIds = @('kklpcoclpjjfiboodbmcpogicnanoopp')
  $browsers = [ordered]@{
    'Chrome' = 'HKLM:\SOFTWARE\Policies\Google\Chrome'
    'Edge'   = 'HKLM:\SOFTWARE\Policies\Microsoft\Edge'
    'Brave'  = 'HKLM:\SOFTWARE\Policies\BraveSoftware\Brave'
  }
  foreach ($b in $browsers.Keys) {
    $root = $browsers[$b]
    if (-not (Test-Path $root)) { New-Item -Path $root -Force | Out-Null }
    New-ItemProperty -Path $root -Name 'ExtensionDeveloperModeSettings' -PropertyType DWord -Value 1 -Force | Out-Null
    $dt = (Get-ItemProperty -Path $root -Name 'DeveloperToolsAvailability' -ErrorAction SilentlyContinue).DeveloperToolsAvailability
    if ($dt -eq 2) { Remove-ItemProperty -Path $root -Name 'DeveloperToolsAvailability' -ErrorAction SilentlyContinue }
    $listKey = Join-Path $root 'ExtensionInstallBlocklist'
    if (-not (Test-Path $listKey)) { New-Item -Path $listKey -Force | Out-Null }
    $existing = @{}; $maxNum = 0
    $props = Get-ItemProperty -Path $listKey -ErrorAction SilentlyContinue
    if ($props) {
      foreach ($p in $props.PSObject.Properties) {
        if ($p.Name -match '^\d+$') { $existing["$($p.Value)"] = $true; if ([int]$p.Name -gt $maxNum) { $maxNum = [int]$p.Name } }
      }
    }
    $next = $maxNum + 1
    foreach ($id in $badExtIds) {
      if (-not $existing.ContainsKey($id)) {
        New-ItemProperty -Path $listKey -Name "$next" -PropertyType String -Value $id -Force | Out-Null
        $next++
      }
    }
    PLog "  [POLICY] $b : ExtensionDeveloperModeSettings=1, blocked $badExtIds (F12 DevTools & your extensions kept)" 'Green'
  }
}

# ---- Apply actions with full backup & manifest ----
function PApplyFindings([string]$rootMode) {
  if ($script:PrtFindings.Count -eq 0) { return }
  New-Item -ItemType Directory -Force -Path $script:PrtBakDir | Out-Null
  $idx = 0
  foreach ($f in $script:PrtFindings) {
    $idx++
    if ($f.ActionKind -eq 'report') { continue }
    try {
      switch ($f.ActionKind) {
        'quarantine' {
          $src = $f.ActionTarget
          if (-not (Test-Path -LiteralPath $src)) { break }
          $dst = Join-Path $script:PrtBakDir ("q$idx-" + (Split-Path $src -Leaf))
          Move-Item -LiteralPath $src -Destination $dst -Force
          [void]$script:PrtManifest.Add(@{ kind = 'quarantine'; src = $src; dst = $dst; title = $f.Title })
          PLog "  [APPLIED] Quarantined $src -> $dst" 'Green'
        }
        'block_domain' {
          $parts = $f.ActionTarget -split '\|', 2
          $hosts = $parts[0]; $dom = $parts[1]
          $bak = Join-Path $script:PrtBakDir 'hosts.bak'
          if ((Test-Path -LiteralPath $hosts) -and -not (Test-Path -LiteralPath $bak)) {
            Copy-Item -LiteralPath $hosts -Destination $bak -Force
            [void]$script:PrtManifest.Add(@{ kind = 'file'; path = $hosts; backup = $bak; title = 'hosts file' })
          }
          $parent = Split-Path $hosts -Parent
          if (-not (Test-Path -LiteralPath $parent)) { New-Item -ItemType Directory -Force -Path $parent | Out-Null }
          Add-Content -LiteralPath $hosts -Value ("0.0.0.0 " + $dom + " # cleanup-protect") -Encoding ASCII
          PLog "  [APPLIED] Blocked $dom in $hosts" 'Green'
        }
        'disable_task' {
          $parts = $f.ActionTarget -split '\|', 2
          $tname = $parts[0]; $xmlPath = $parts[1]
          if ($script:PrtIsWin -and -not $rootMode) {
            $t = Get-ScheduledTask -TaskName (Split-Path $tname -Leaf) -ErrorAction SilentlyContinue
            if ($t) { Disable-ScheduledTask -InputObject $t | Out-Null }
          }
          if (Test-Path -LiteralPath $xmlPath) {
            $dst = Join-Path $script:PrtBakDir ("task$idx-" + (Split-Path $xmlPath -Leaf) + '.xml')
            Move-Item -LiteralPath $xmlPath -Destination $dst -Force
            [void]$script:PrtManifest.Add(@{ kind = 'quarantine'; src = $xmlPath; dst = $dst; title = "Task $tname" })
          }
          PLog "  [APPLIED] Disabled/quarantined task $tname" 'Green'
        }
        'disable_devmode' {
          $pf = $f.ActionTarget
          if (-not (Test-Path -LiteralPath $pf)) { break }
          $bak = Join-Path $script:PrtBakDir ("pref$idx-" + (Split-Path $pf -Leaf) + '.bak')
          Copy-Item -LiteralPath $pf -Destination $bak -Force
          $txt = Get-Content -LiteralPath $pf -Raw -Encoding UTF8
          $new = [regex]::Replace($txt, '("developer_mode"\s*:\s*)true', '1false')
          [IO.File]::WriteAllText($pf, $new, (New-Object Text.UTF8Encoding($false)))
          [void]$script:PrtManifest.Add(@{ kind = 'file'; path = $pf; backup = $bak; title = $f.Title })
          PLog "  [APPLIED] Turned off developer_mode in $pf" 'Green'
        }
        'block_ext' {
          $parts = $f.ActionTarget -split '\|', 3
          $bname = $parts[0]; $eid = $parts[1]; $extPath = $parts[2]
          if ($script:PrtIsWin -and -not $rootMode) {
            $polMap = @{
              'Chrome'   = 'HKLM:\SOFTWARE\Policies\Google\Chrome\ExtensionInstallBlocklist'
              'Edge'     = 'HKLM:\SOFTWARE\Policies\Microsoft\Edge\ExtensionInstallBlocklist'
              'Brave'    = 'HKLM:\SOFTWARE\Policies\BraveSoftware\Brave\ExtensionInstallBlocklist'
              'Chromium' = 'HKLM:\SOFTWARE\Policies\Chromium\ExtensionInstallBlocklist'
            }
            if ($polMap.ContainsKey($bname)) {
              $rk = $polMap[$bname]
              New-Item -Path $rk -Force | Out-Null
              $slot = 1
              while ($null -ne (Get-ItemProperty -Path $rk -Name "$slot" -ErrorAction SilentlyContinue)) { $slot++ }
              New-ItemProperty -Path $rk -Name "$slot" -Value $eid -PropertyType String -Force | Out-Null
              [void]$script:PrtManifest.Add(@{ kind = 'reg_remove'; path = $rk; name = "$slot"; title = "Block $eid in $bname" })
              PLog "  [APPLIED] Blocked extension $eid in $bname policy ($rk)" 'Green'
            }
          } else {
            PLog "  [NOTE] Browser policy block for $eid skipped in offline/test mode" 'Yellow'
          }
          if ($extPath -and (Test-Path -LiteralPath $extPath)) {
            $dst = Join-Path $script:PrtBakDir ("ext$idx-" + (Split-Path $extPath -Leaf))
            Move-Item -LiteralPath $extPath -Destination $dst -Force
            [void]$script:PrtManifest.Add(@{ kind = 'quarantine'; src = $extPath; dst = $dst; title = "Extension folder $eid" })
            PLog "  [APPLIED] Quarantined unpacked extension $extPath -> $dst" 'Green'
          }
        }
        'remove_runkey' {
          $parts = $f.ActionTarget -split '\|', 2
          $rk = $parts[0]; $valName = $parts[1]
          if ($script:PrtIsWin -and -not $rootMode -and (Test-Path -LiteralPath $rk)) {
            $oldVal = (Get-ItemProperty -LiteralPath $rk -Name $valName -ErrorAction SilentlyContinue).$valName
            Remove-ItemProperty -LiteralPath $rk -Name $valName -ErrorAction SilentlyContinue
            [void]$script:PrtManifest.Add(@{ kind = 'reg_restore'; path = $rk; name = $valName; value = $oldVal; title = $f.Title })
            PLog "  [APPLIED] Removed Run key $valName from $rk" 'Green'
          }
        }
      }
    } catch {
      PLog ("  [WARN] Could not apply action for #{0}: {1}" -f $idx, $_.Exception.Message) 'Yellow'
    }
  }
  if ($script:PrtManifest.Count -gt 0) {
    $mPath = Join-Path $script:PrtBakDir 'manifest.json'
    ConvertTo-Json -InputObject @($script:PrtManifest) -Depth 4 | Set-Content -LiteralPath $mPath -Encoding UTF8
    PLog "`nQuarantine & backups saved to: $script:PrtBakDir" 'Green'
    PLog "Undo with: cleanup -Protect -UndoProtect" 'Gray'
  }
}

function PUndoProtect([string]$baseDir) {
  $bakRoot = Join-Path $baseDir 'protect-backup'
  if (-not (Test-Path -LiteralPath $bakRoot)) { PLog "No protect-backup folder found at $bakRoot" 'Yellow'; return }
  $latest = Get-ChildItem -LiteralPath $bakRoot -Directory | Sort-Object Name -Descending | Select-Object -First 1
  if (-not $latest) { PLog "No protection backup runs found in $bakRoot" 'Yellow'; return }
  $mPath = Join-Path $latest.FullName 'manifest.json'
  if (-not (Test-Path -LiteralPath $mPath)) { PLog "No manifest.json in $($latest.FullName)" 'Yellow'; return }
  $items = Get-Content -LiteralPath $mPath -Raw -Encoding UTF8 | ConvertFrom-Json
  foreach ($it in @($items)) {
    try {
      switch ($it.kind) {
        'quarantine' {
          if (Test-Path -LiteralPath $it.dst) {
            $parent = Split-Path $it.src -Parent
            if (-not (Test-Path -LiteralPath $parent)) { New-Item -ItemType Directory -Force -Path $parent | Out-Null }
            Move-Item -LiteralPath $it.dst -Destination $it.src -Force
            PLog "  [RESTORED] $($it.src)" 'Green'
          }
        }
        'file' {
          if (Test-Path -LiteralPath $it.backup) {
            Copy-Item -LiteralPath $it.backup -Destination $it.path -Force
            PLog "  [RESTORED] $($it.path)" 'Green'
          }
        }
        'reg_remove' {
          if ($script:PrtIsWin -and (Test-Path -LiteralPath $it.path)) {
            Remove-ItemProperty -LiteralPath $it.path -Name $it.name -ErrorAction SilentlyContinue
            PLog "  [RESTORED] Removed policy value $($it.name) from $($it.path)" 'Green'
          }
        }
        'reg_restore' {
          if ($script:PrtIsWin -and (Test-Path -LiteralPath $it.path)) {
            New-ItemProperty -LiteralPath $it.path -Name $it.name -Value $it.value -PropertyType String -Force | Out-Null
            PLog "  [RESTORED] Run key $($it.name) in $($it.path)" 'Green'
          }
        }
      }
    } catch { PLog ("  [WARN] Could not restore {0}: {1}" -f $it.title, $_.Exception.Message) 'Yellow' }
  }
}

# ---- Entry point ----
function Invoke-ProtectRequest {
  $rules = PGetRules
  $rootMode = ''
  if ((Get-Variable -Name ProtectRoot -ErrorAction SilentlyContinue) -and $ProtectRoot) { $rootMode = $ProtectRoot }
  $sysRoot = $(if ($rootMode) { $rootMode } else { 'C:\' })
  $baseDir = $(if ($rootMode) { Join-Path $rootMode 'cleanup-data' } else { Join-Path $env:LOCALAPPDATA 'cleanup' })
  $logDir  = Join-Path $baseDir 'logs'
  $stamp   = Get-Date -Format 'yyyyMMdd-HHmmss'
  New-Item -ItemType Directory -Force -Path $logDir | Out-Null
  $script:PrtLog    = Join-Path $logDir "protect-$stamp.log"
  $script:PrtBakDir = Join-Path $baseDir "protect-backup\$stamp"

  $devModeArg = ''
  if (Get-Variable -Name DevMode -ErrorAction SilentlyContinue) { $devModeArg = "$DevMode" }
  $wantUnblock = [bool]((Get-Variable -Name Unblock -ErrorAction SilentlyContinue) -and $Unblock)
  if ($devModeArg -or $wantUnblock) {
    $rm = ''
    if ((Get-Variable -Name ProtectRoot -ErrorAction SilentlyContinue) -and $ProtectRoot) { $rm = $ProtectRoot }
    if ($wantUnblock) { PSection 'Remove hosts blocks added by cleanup'; PUnblockHosts $(if ($rm) { $rm } else { 'C:\' }) $rm $rules }
    if ($devModeArg) { PSection "Extension developer mode: $devModeArg"; PDevMode $devModeArg $rm }
    return
  }

  if ((Get-Variable -Name UndoProtect -ErrorAction SilentlyContinue) -and $UndoProtect) {
    PSection "Undo last -Protect -Apply"
    PUndoProtect $baseDir
    PLog "`nLog: $script:PrtLog"
    return
  }

  $usersDir = Join-Path $sysRoot 'Users'
  $profiles = @()
  if (Test-Path -LiteralPath $usersDir) {
    $profiles = @(Get-ChildItem -LiteralPath $usersDir -Directory -Force -ErrorAction SilentlyContinue |
      Where-Object { $_.Name -notin 'Default','Default User','Public','All Users' -and (Test-Path -LiteralPath (Join-Path $_.FullName 'AppData\Local')) } |
      ForEach-Object FullName)
  }

  $script:PrtFindings = New-Object System.Collections.ArrayList
  $script:PrtManifest = New-Object System.Collections.ArrayList

  $wantApply = [bool]((Get-Variable -Name Apply -ErrorAction SilentlyContinue) -and $Apply)
  $modeTxt = $(if ($wantApply) { 'APPLY (preview first, confirmation required)' } else { 'DRY RUN (preview only - nothing changed)' })
  PLog "AI-Spyware & Malware Protection v$($rules.version)   [$modeTxt]" 'White'
  PLog "Root scanned: $sysRoot   Profiles: $($profiles.Count)" 'Gray'

  PSection "1. Browser extensions, developer mode & shortcuts"
  PScanBrowsers $profiles $rules $rootMode
  PSection "2. Scheduled tasks, Startup scripts & Run keys"
  PScanPersistence $sysRoot $profiles $rules $rootMode
  PSection "3. Hex/random staging folders & browser DB copies"
  PScanStealerFolders $sysRoot $profiles $rules
  PSection "4. Hidden browser profiles"
  PScanHiddenProfiles $profiles $rules
  PSection "5. Remote-access tools (review only)"
  PScanRATs $sysRoot $profiles $rules
  PSection "6. Hosts blocks (only domains tied to a finding on this PC)"
  PScanHosts $sysRoot $rules
  PSection "7. AI-agent spying, hooks & MCP servers"
  PScanAISpying $profiles $rules

  PSection "Summary ($($script:PrtFindings.Count) finding(s))"
  if ($script:PrtFindings.Count -eq 0) {
    PLog "  Clean - no spyware, browser-stealer, or malicious persistence indicators found." 'Green'
  } else {
    $i = 0
    foreach ($f in $script:PrtFindings) { $i++; PPrintFinding $f $i }
  }

  $actionable = @($script:PrtFindings | Where-Object { $_.ActionKind -ne 'report' })
  if ($wantApply -and $actionable.Count -gt 0) {
    $proceed = $true
    if (-not ((Get-Variable -Name NoPrompt -ErrorAction SilentlyContinue) -and $NoPrompt)) {
      $ans = Read-Host "`n  -> Apply $($actionable.Count) blocking/quarantine action(s) above? (backups kept) [y/N]"
      if ($ans -notmatch '^[Yy]') { $proceed = $false; PLog "  Cancelled - nothing changed." 'Yellow' }
    }
    if ($proceed) { PApplyFindings $rootMode }
  } elseif (-not $wantApply -and $actionable.Count -gt 0) {
    PLog "`nPreview only. To block/quarantine these $($actionable.Count) item(s), run:  cleanup -Protect -Apply" 'White'
  }
  PLog "Log: $script:PrtLog" 'Gray'
}

# cleanup.exe only: the module is appended, so the core script deferred the request to here.
if ((Get-Variable -Name PrtDeferred -ErrorAction SilentlyContinue) -and $PrtDeferred) {
  if (-not (Get-Command Invoke-ProtectRequest -ErrorAction SilentlyContinue)) { Write-Host "protect module missing" -ForegroundColor Red; exit 1 }
  Invoke-ProtectRequest
}
