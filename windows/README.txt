CLEANUP FOR WINDOWS  -  free, open-source, no-bloat cleaner (Windows 10 / 11)
=============================================================================
Three ways to use it - pick one:

 A) cleanup.exe  (single file, nothing to install)
      Download cleanup.exe from the GitHub "Releases" page, or build it yourself:
        powershell -ExecutionPolicy Bypass -File build-exe.ps1
      The exe lands in .\dist\cleanup.exe. Double-click it, or run it from a terminal.
      It takes exactly the same switches as the script (see below).

 B) Run the script directly - double-click cleanup.bat
      (no install, no admin; -All asks for admin by itself)

 C) Make "cleanup" work from any terminal (like "tree"):
      Right-click install.bat > Run as administrator.
      It copies the tool to C:\Tools\cleanup and adds that folder to the system PATH.
      Open a NEW cmd or PowerShell window and type:   cleanup
      Remove it again with:   install.bat /uninstall

Step by step (plain "cleanup"):
   1. A DRY RUN runs first: it lists what can be freed and draws a before/after ring
      chart of C: plus the biggest folders, right in the console. Nothing is deleted.
   2. Then you type:
      1 / one = -User : only YOUR caches, temp, junk and Recycle Bin (no admin needed)
      2 / two = -All  : same + system leftovers as admin (Windows Update cache, DISM,
                        Delivery Optimization, error reports, installer caches).
                        Asks Y/N before every big or optional item.
      q        = quit, change nothing
   Neither option deletes personal files or core Windows files.

Direct switches:
   cleanup -DryRun | -User | -All     (+ -NoPrompt, -RebuildSearchIndex, -NoChart)

Tracking cleanup (browser and AI-app tracking, v2.1):
   cleanup -Tracking                 preview only: lists tracking data and telemetry settings
   cleanup -Tracking -Apply          delete the listed tracking data, turn telemetry off
                                     (shows the preview first and asks Y/N)
   cleanup -Tracking -UndoTracking   restore the settings changed by the last -Apply
   cleanup -ScanDrive D              report only: large folders and risk spots on drive D
   Logs: %LOCALAPPDATA%\cleanup\logs\   Backups: %LOCALAPPDATA%\cleanup\tracking-backup\
   Keep tracking-cleanup.ps1 next to cleanup-core.ps1.

AI-spyware & malware protection (v2.3):
   cleanup -Protect                  dry run: scan browser extensions, tasks, stealer folders,
                                     hidden profiles, bad domains, and AI app hooks/MCP configs
   cleanup -Protect -Apply           preview first, ask Y/N, then block/quarantine (with backup)
   cleanup -Protect -UndoProtect     restore items changed by the last -Protect -Apply
   Logs: %LOCALAPPDATA%\cleanup\logs\   Backups: %LOCALAPPDATA%\cleanup\protect-backup\
   Keep protect-cleanup.ps1 (and protect-rules.json) next to cleanup-core.ps1.
   cleanup.exe --version              (exe only: prints the version)

Hosts blocks and debugging (v2.3):
   Protect does not block websites ahead of time. A known bad domain is proposed for the
   hosts file only when something found on this PC refers to it. Existing blocks stay.
   cleanup -Unblock                  remove hosts blocks that cleanup added (asks Y/N, backup kept)
   cleanup -DevMode on               allow extension developer mode in Chrome, Edge, Brave
                                     (to load unpacked extensions while debugging)
   cleanup -DevMode off              disallow extension developer mode again
   cleanup -DevMode status           show the current setting
   F12 DevTools is not changed by -DevMode. Menu items: 8 = Dev mode, 9 = Unblock hosts.
   install.bat adds a Cleanup entry to the Start Menu, never a Desktop shortcut.

What it cleans:
   - browser CACHE only, for every profile: Chrome, Edge, Brave, Vivaldi, Opera, Firefox
   - Teams (classic + new), Discord, Slack, Zoom caches/logs; Microsoft Store app caches
   - temp folders, SquirrelTemp, thumbnails/icon cache, crash dumps, error reports (WER)
   - Windows Update downloads, Delivery Optimization, cleanmgr safe preset, DISM component store
   - asks first: developer caches (pip, npm, yarn, NuGet, Gradle, Cargo), jump lists,
     Windows.old / $WINDOWS.~BT / $Windows.~WS, NVIDIA/AMD installer caches, search index,
     big items (Arduino15 staging, MSOCache, old VS Code extension versions), hibernation file
   - reports duplicate big files (50 MB+) in Downloads/Desktop/Documents/Videos/Pictures/Music
     (report only - nothing is deleted)
   Deliberately NOT touched: saved passwords, cookies, logins, history, extensions,
   bank/finance apps, Prefetch (slows Windows) and the font cache, registry.
   Close browsers/apps first, or their caches are skipped. DISM can take 5-15 min once.

Tip: if Windows SmartScreen warns about a downloaded cleanup.exe (it is unsigned), choose
"More info > Run anyway", or build the exe yourself from the readable source (option A).
