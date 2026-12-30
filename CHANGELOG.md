# Changelog

All notable changes to this project are documented here. Format based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## [Unreleased]

## [2.3.0] - 2026-12-30
### Added
- **Commands and features:** a point-by-point reference in the README for every option on Windows, Linux and macOS, saying whether each one deletes, halts, restores or only reports.
- **Windows:** `cleanup -DevMode on|off|status` allows, restores or shows the `ExtensionDeveloperModeSettings` policy for Chrome, Edge and Brave, so unpacked extensions can be loaded while debugging. F12 DevTools is not changed. Menu items 8 (Dev mode) and 9 (Unblock hosts).
- **Unblock hosts blocks:** `cleanup --unblock` (Linux and macOS) and `cleanup -Unblock` (Windows) remove hosts entries that cleanup added, after a y/N question, and keep a backup of the old hosts file.
- **macOS CI:** a GitHub Actions job on `macos-latest` runs `macos/cleanup.sh` (help, dry run, `--tracking`, `--protect`, `--unblock`) and fails on errors.
- **Windows CI:** a job on `windows-latest` parses the scripts, builds `cleanup.exe`, checks `-DevMode`, `-Unblock` and the Start Menu entry, and runs the CCleaner comparison.
- **`benchmarks/compare_ccleaner_windows.ps1`:** seeds the same junk and keep files, then runs pc-cleanup and CCleaner portable `/AUTO`.

### Changed
- **Protect no longer blocks domains ahead of time.** A known bad domain is proposed for the hosts file only when another finding on the PC refers to it. A block that is already in place is kept and reported. This applies to Linux, Windows and macOS.
- **Windows `malware-fix.ps1`** reports the hosts entries and no longer adds them back, so a block removed with `-Unblock` stays removed.
- **Windows `install.bat`** also copies `cleanup.bat` and adds a Cleanup entry to the Start Menu. It does not create a Desktop shortcut.

## [2.2.0] - 2026-12-30
### Added
- **AI-spyware & malware protection** for Windows (`-Protect`, `-Protect -Apply`, `-Protect -UndoProtect`) and Linux (`--protect`, `--protect --apply`, `--protect --undo`):
  - Shared, documented detection rules in `rules/protect-rules.json` (reusable by companion tools).
  - Detects sideloaded/unpacked/malicious browser extensions, developer-mode tampering, forged Secure Preferences MACs, remote-debugging flags in shortcuts/launchers, persistence from user-writable folders (scheduled tasks, Startup, Run keys, systemd user units, XDG autostart, crontab), hex-named staging folders holding SQLite browser DB copies, hidden browser profiles, `/etc/ld.so.preload` / `LD_PRELOAD` / `/dev/input` readers (Linux), remote-access tools (review only), known bad domains in hosts, and AI-agent spying/outbound hooks in Claude, Cursor, VS Code, and Antigravity configs.
  - Reports what each finding is, which software it belongs to, timestamps, and how it got there ("tail"). Dry-run by default; every quarantine/block action is backed up and logged with undo support.
  - Never touches saved passwords, cookies, logins, `~/.gemini`, or protected engineering/CAD software (SolidWorks, MATLAB, etc.).
- **Windows one-click menu & 64-bit PowerShell launcher:** double-clicking `cleanup.bat` self-elevates via UAC and opens a simple numbered menu (Preview, Clean User/Full, Tracking, Protect/Malware Fix, Remove CCleaner, Undo). Both `cleanup.cmd`/`cleanup.bat` and `cleanup.exe` (compiled as AnyCPU) always launch 64-bit PowerShell via `sysnative` when called from a 32-bit process.
- **Safe browser policies:** `malware-fix.ps1` and `protect-cleanup.ps1` use `ExtensionDeveloperModeSettings=1` (keeping F12 DevTools usable) and only block confirmed malicious extension IDs without breaking store-installed or legitimate external extensions.
- **Windows CCleaner cleanup helper:** `windows/remove-ccleaner.ps1` unregisters leftover CCleaner/Piriform tasks, stops/deletes services, and removes Run and uninstall registry entries.
- **macOS support (untested on real Mac hardware):** `macos/cleanup.sh` adds caches/logs, `--tracking`, and `--protect` (LaunchAgents/LaunchDaemons, extensions, hosts, AI configs).

## [2.1.0] - 2026-12-30
### Added
- **Tracking cleanup** for Linux (`--tracking`) and Windows (`-Tracking`): finds browser and AI-app tracking data (Chrome, Edge, Brave, Firefox, VS Code, Cursor, Antigravity, Claude desktop, Claude Code, ChatGPT desktop). Preview by default. `--tracking --apply` / `-Tracking -Apply` deletes tracking data that logins do not need and turns telemetry settings off instead of deleting anything a login depends on. Every settings change is backed up, and `--tracking --undo` / `-Tracking -UndoTracking` restores it. Each run writes a log.
- **Windows:** `-ScanDrive D` lists large folders and a few risk spots on another drive. Report only, nothing is deleted.
- **Windows:** `install.bat` and the release zip now include `tracking-cleanup.ps1`; `cleanup.exe` has the tracking module built in.
### Changed
- **Linux:** the Battery health row now spells out the capacities, e.g. full 47.9 Wh, design 51.3 Wh, wear 6.6%. Without upower, the Wh values and power draw are now read from sysfs too. A cycle count of 0 (not reported by the battery) is no longer shown as "cycles 0".
- **Linux:** the Battery health row always ends with the cycle count, shown as cycles N/A when the battery does not track cycles.
- **Linux:** the disk chart is easier to read. The title is now "Disk / (root) - before vs after cleanup". The Before and After bars sit directly under each other in the same colours as the legend, each with its own used / free figures beside it. The legend moved below both bars, and a "Change:" line says how much disk space would be freed (or was freed).

## [2.0.0] - 2026-12-12
Portable Linux + Windows release.

### Added
- **Linux:** stacked Before/After disk bars with a single legend row between them, biggest-folders chart, and a **System health panel** (battery, battery health, CPU load/temp with throttle time, RAM, swap, iGPU, dGPU, dGPU temp) with colors, icons and OK/WARM/HOT badges.
- **Linux:** predictive-maintenance **suggestions** (battery wear, drain, CPU/GPU heat, throttling, RAM/swap pressure, low disk space).
- **Linux:** `--status` (health panel only) and `--mem` (garbage-memory / kernel-cache cleanup with y/N and `--dry-run`).
- **Linux:** `linux/install.sh` with `--uninstall`; configurable protected paths (`CLEANUP_PROTECT`, `protect.list`).
- **Linux:** package-cache support for dnf, pacman (`paccache`) and zypper besides apt; snap/journal steps only when available; works as root and on desktops without a battery; AMD GPU support.
- **Windows:** the cleanup tool (dry run, ring chart, `-User`, `-All`, duplicate report) with `cleanup.bat`, `cleanup.cmd`, `install.bat` (+ `/uninstall`).
- **Windows:** `build-exe.ps1` to compile a single dependency-free `cleanup.exe`, and a GitHub Actions workflow that builds it and attaches it to releases.
- README, MIT license, contributing guide.

### Changed
- Removed machine-specific paths, names and one-off cleanup targets so the tools work on any PC.

## [1.0.0] - 2026-03-29
Initial original cleanup script (`legacy/cleanup_v1.sh`): a simple Linux bash script that cleared apt cache, logs, caches, trash, temp files and old snaps and dropped kernel caches. No dry run, no prompts. Kept for history only.
