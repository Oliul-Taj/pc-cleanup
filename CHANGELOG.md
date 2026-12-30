# Changelog

All notable changes to this project are documented here. Format based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## [Unreleased]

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
