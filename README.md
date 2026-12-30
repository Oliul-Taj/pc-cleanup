# cleanup — a free, open-source, no-bloat PC cleaner for Linux and Windows

I wrote this cleaner in December 2026 because most "PC cleaner" tools are either bloated or too aggressive. It clears caches, temp files and update leftovers on Linux (bash) and Windows 10/11 (PowerShell), shows what you got back, and does a dry run before it deletes anything. It does not touch passwords, cookies, browser history or personal files.


> A small, readable alternative to CCleaner-style cleaners for the job most people actually need: **safely clearing caches, temp files and leftovers, and seeing what you got back** — with no installer, no ads, no telemetry and no registry "optimizers".

> **[New to this? Plain-English Guide & Comparison vs CCleaner](docs/WHY_PC_CLEANUP.md)**: what it does in everyday words, and how it compares to CCleaner, BleachBit and Storage Sense.

![cleanup --dry-run on Linux](assets/preview.png)
<sub>Example output of `cleanup --dry-run` on Linux (stacked before/after disk bars, biggest folders, system health panel).</sub>

- **Safe by default.** Plain `cleanup` runs a *dry run* first and deletes nothing until you pick an option.
- **Never touches** saved passwords, cookies, logins/sessions, browser history, extensions (ad blockers), bank/finance apps or your documents, photos and downloads.
- **One tool, two platforms.** A bash script for Linux and a PowerShell tool (plus an optional single-file `cleanup.exe`) for Windows 10/11.
- **Free & open source** (MIT). Read every line before you run it.

## Status and comparison

- **Status:** Live release [`v2.3.0`](https://github.com/Oliul-Taj/pc-cleanup/releases/tag/v2.3.0). The Windows scripts and `cleanup.exe` are tested on GitHub's `windows-latest` runner, and the macOS script on `macos-latest`.
- **Collaboration:** Collaboration is invited — open an issue or pull request, or reach out via my [GitHub profile](https://github.com/Oliul-Taj).
- **Comparison:** Compared to GUI cleaners like [BleachBit](https://www.bleachbit.org/) and [CCleaner](https://www.ccleaner.com/), `pc-cleanup` ships as a single auditable bash script (51.3 KB, zero external dependencies) and PowerShell core, enforces dry-run by default, and skips running apps without touching registry or browser credentials.
- **Measured benchmark:** Running `bash linux/cleanup.sh --dry-run` across 5 consecutive runs on Ubuntu via [`benchmarks/bench_dryrun.py`](benchmarks/bench_dryrun.py) completed in 27.35 s cold and 5.25–5.98 s warm (median 5.56 s, 79.7% faster after filesystem cache warm-up) with zero files deleted.

![pc-cleanup dry-run benchmark](assets/benchmark-dryrun.png)

- **Side-by-side with BleachBit:** [`benchmarks/compare_bleachbit.py`](benchmarks/compare_bleachbit.py) runs `pc-cleanup --dry-run` and [BleachBit](https://www.bleachbit.org/) 6.0.7 (`--preview --all-but-warning`) on the same test home of 25 files. pc-cleanup 2.1 found all 30.6 MB of known junk (100%); BleachBit found 26.6 MB (86.9%), so pc-cleanup found 15% more. BleachBit also listed 8 files that should be kept (browser cookies, history and saved-login data, shell history, recent files, a downloaded ML model); pc-cleanup listed none. BleachBit's preview was faster (0.17 s vs 0.32 s). Nothing was deleted.

![pc-cleanup vs BleachBit preview comparison](assets/compare-bleachbit.png)

![Terminal output of the pc-cleanup vs BleachBit comparison](assets/compare-bleachbit-terminal.png)

- **Side-by-side with CCleaner:** [`benchmarks/compare_ccleaner_windows.ps1`](benchmarks/compare_ccleaner_windows.ps1) seeds the same files on a GitHub `windows-latest` runner (Windows Server 2025): 8 junk files (21.0 MB of temp files, a temp log, Chrome cache, code cache and GPU cache, and a crash dump) plus 4 files that should be kept (Chrome Cookies, Login Data and History, and a note in Documents). pc-cleanup `-DryRun` deleted none of the seeded files. A pc-cleanup `-User` run on that seed removed all 21.0 MB of junk (100%) in 1.23 s. CCleaner 6.41 portable with `/AUTO` and its default settings, on a fresh copy of the same seed, removed 11.0 MB (52.4%) in 3.84 s and left the 4 user Temp files. Neither removed any of the 4 keep files.

![pc-cleanup vs CCleaner comparison](assets/compare-ccleaner.png)

![Terminal output of the pc-cleanup vs CCleaner comparison](assets/compare-ccleaner-terminal.png)

## Contents
- [Quick start](#quick-start) — [Linux](#linux) · [Windows](#windows) · [macOS](#macos)
- [Features](#features)
- [Command-line options](#command-line-options)
- [Safety guarantees](#safety-guarantees)
- [Configuration](#configuration)
- [Repository layout](#repository-layout) · [Contributing](#contributing) · [License](#license)

## Quick start

### Linux
Needs `bash`, coreutils and `python3` (for the charts). Works on Debian/Ubuntu out of the box; Fedora (dnf), Arch (pacman + `paccache`) and openSUSE (zypper) get package-cache cleaning on a best-effort basis.

```bash
git clone https://github.com/Oliul-Taj/pc-cleanup.git
cd pc-cleanup/linux
./install.sh            # copies cleanup.sh to ~/.local/bin/cleanup (no sudo needed)
cleanup                 # dry run first, then a menu: 1 / 2 / 3 / q
```

Don't want to install? Just run `bash linux/cleanup.sh`. Remove the command later with `./install.sh --uninstall`.

### Windows
Pick whichever option you like — they all run the same cleaning logic (`windows/cleanup-core.ps1`).

| Option | How | Best for |
|---|---|---|
| **1. Download `cleanup.exe`** | Open the [latest release](../../releases/latest) and download `cleanup.exe` (SHA-256 file included). Double-click it or run it from a terminal. | Quickest. One file, nothing to install. |
| **2. Build `cleanup.exe` yourself** | `powershell -ExecutionPolicy Bypass -File windows\build-exe.ps1` → `windows\dist\cleanup.exe`. Uses the C# compiler that ships with Windows — no downloads, no SDK. | Anyone who prefers to build from source. |
| **3. Run the script directly** | Double-click `windows\cleanup.bat`, or run `windows\install.bat` as administrator to make `cleanup` work in every terminal. | No exe, fully transparent. |

```bat
cleanup.exe                 :: opens the menu (Preview, Clean, Tracking, Protect, Remove CCleaner, Undo)
cleanup.exe -Protect        :: dry run: scan for browser stealers, AI spyware, bad tasks/hooks
cleanup.exe -DryRun         :: only show what would be freed
cleanup.exe -User           :: your caches / temp / Recycle Bin (no admin)
cleanup.exe -All            :: + system leftovers (asks for admin)
```

> The exe is a thin launcher: it embeds `cleanup-core.ps1`, unpacks it to `%LOCALAPPDATA%\cleanup\` and runs it with Windows PowerShell, passing every argument through unchanged. The release exe is **not code-signed**, so Windows SmartScreen may warn — choose *More info → Run anyway*, or build it yourself (option 2) and compare.


### macOS
A bash/zsh script lives in `macos/cleanup.sh`. It covers user caches and logs (`~/Library/Caches`, `~/Library/Logs`, browser caches while closed, `~/.Trash`, optional Homebrew and Xcode DerivedData), `--tracking` for browser/AI-app telemetry, and `--protect` for `LaunchAgents`/`LaunchDaemons`, browser extensions, hosts blocks only for domains tied to a finding on the Mac, and AI app configs using the shared `rules/protect-rules.json`.

> **Note:** `macos/cleanup.sh` is tested on GitHub's macOS runner, which runs real macOS, but not on physical Mac hardware. Always run the default dry run first and inspect the preview.

```bash
git clone https://github.com/Oliul-Taj/pc-cleanup.git
cd pc-cleanup/macos
chmod +x cleanup.sh
./cleanup.sh                    # dry run (default)
./cleanup.sh --user             # clean user caches, logs, browser caches, Trash
./cleanup.sh --tracking         # preview browser / AI-app tracking data
./cleanup.sh --protect          # dry run: scan LaunchAgents/Daemons, extensions & AI hooks
./cleanup.sh --unblock          # remove hosts blocks that cleanup added
```

To use it as `cleanup` from any Terminal window:

```bash
mkdir -p ~/.local/bin
ln -sf "$PWD/cleanup.sh" ~/.local/bin/cleanup
```

## Features

### Linux (`linux/cleanup.sh`)
- **Stacked before/after disk bars** (`/home`, `/usr`, `/var`, `/other`, `/free`) with one legend row between them; dark shades before, light shades after. Each section keeps its place when it shrinks.
- **Biggest folders** chart with how much each one would shrink.
- **System health panel** with colored bars, icons and OK / WARM / HOT badges:
  Battery · Battery health (wear, cycles) · CPU load · CPU temp (+ throttle time) · RAM · Swap · iGPU · dGPU · dGPU temp.
  Battery rows are hidden on desktops; Intel, AMD and NVIDIA GPUs are detected (a sleeping NVIDIA GPU is never woken up just to read it).
- **Suggestions / predictive maintenance**: battery wear, low charge, high drain, CPU heat or sustained throttling, GPU heat, RAM/swap pressure, low disk space — only notes the live readings support.
- **`--mem` garbage-memory cleanup**: shows what holds RAM (top 5 apps, info only), then drops reclaimable kernel caches after a y/N prompt. Never closes apps.
- **What gets cleaned (user)**: thumbnails, pip/npm/yarn/pnpm/Go/node-gyp caches, shader caches, Chrome/Chromium/Firefox **cache only**, VS Code/Cursor/Claude/Antigravity caches and old logs, Trash, your crash dumps, broken symlinks.
- **What gets cleaned (system, `--all`)**: package cache (+ autoremove on apt), unused kernels (keeps the running one + one more), orphaned initrd files, old journal logs and rotated logs, disabled snap revisions, old crash reports and temp files.
- Skips browsers/editors that are running. Works under `sudo` too.

### Windows (`windows/cleanup-core.ps1`)
- **Dry run first** with a before/after **ring chart** of the system drive and a biggest-folders bar chart, drawn right in the console.
- **`-User`**: temp folders, browser caches (Chrome, Edge, Brave, Vivaldi, Opera, Firefox — all profiles, cache only), Teams / Discord / Slack / Zoom caches, Microsoft Store app caches, thumbnails/icon cache, crash dumps, Recycle Bin.
- **`-All`** (asks for admin): Windows Update download cache, Delivery Optimization, error reports, Windows' own safe `cleanmgr` preset and DISM component-store cleanup.
- **Asks Y/N first**: developer caches (pip, npm, yarn, NuGet, Gradle, Cargo), jump lists, `Windows.old`, GPU installer caches, search index rebuild, MSOCache, old VS Code extension versions, hibernation file.
- **Duplicate report**: finds identical big files (50 MB+) in Downloads/Desktop/Documents/Videos/Pictures/Music — report only, nothing deleted.

## Command-line options

### Linux — `cleanup [option]`
| Option | What it does |
|---|---|
| *(none)* | Dry run, health panel, then a menu: `1` user clean · `2` full clean · `3` memory · `q` quit |
| `-n`, `--dry-run` | Show what *would* be freed, delete nothing |
| `-u`, `--user` | Clean only your own caches, junk and Trash — no password |
| `-a`, `--all` | `--user` plus system leftovers via `sudo`; offers the optional RAM step at the end |
| `--status` | Health panel + suggestions only (read-only, fast) |
| `--mem` | Show RAM usage and drop kernel caches (asks y/N, needs sudo). `--mem --dry-run` only previews |
| `--protected` | Review the optional `~/.protected` folder item by item (only if it exists) |
| `--tracking` | Preview browser and AI-app tracking data and telemetry settings (see below) |
| `--tracking --apply` | Delete that tracking data and turn the telemetry settings off (asks y/N after the preview) |
| `--tracking --undo` | Restore the settings changed by the last `--tracking --apply` |
| `--protect` | Dry run: scan for spyware, stealers and malicious persistence. A known bad domain is proposed for `/etc/hosts` only when something found on this PC refers to it |
| `--unblock` | Remove hosts blocks that cleanup added (asks y/N, keeps a backup, asks for sudo) |
| `-h`, `--help` | Usage |

Environment: `NO_COLOR=1` turns colors off. `CLEANUP_PROTECT` / `protect.list` add protected paths (see [Configuration](#configuration)).

### Windows — `cleanup [switch]`
| Switch | What it does |
|---|---|
| *(none)* | Dry run, then choose `1` / `one` (-User), `2` / `two` (-All) or `q` |
| `-DryRun` | Only show what would be freed |
| `-User` | Your caches, temp, junk and Recycle Bin (no admin) |
| `-All` | `-User` plus system leftovers (relaunches itself as administrator) |
| `-NoPrompt` | Answer *No* to every question (safe for scripts) |
| `-RebuildSearchIndex` | Also delete and rebuild the Windows Search index (`-All`) |
| `-NoChart` | Skip the chart (faster) |
| `-Tracking` | Preview browser and AI-app tracking data and telemetry settings (see below) |
| `-Tracking -Apply` | Delete that tracking data and turn the telemetry settings off (asks Y/N after the preview) |
| `-Tracking -UndoTracking` | Restore the settings changed by the last `-Tracking -Apply` |
| `-ScanDrive D` | Report only: large folders and a few risk spots on another drive |
| `-Protect` | Dry run: scan for spyware, stealers and malicious persistence. A known bad domain is proposed for the hosts file only when something found on this PC refers to it |
| `-Unblock` | Remove hosts blocks that cleanup added (asks Y/N, keeps a backup) |
| `-DevMode on` | Allow extension developer mode in Chrome, Edge and Brave, so you can load unpacked extensions while debugging |
| `-DevMode off` | Disallow extension developer mode again |
| `-DevMode status` | Show the current extension developer mode policy |
| `--version` | `cleanup.exe` only: print the version |

`-DevMode` changes only `ExtensionDeveloperModeSettings`. The F12 DevTools policy is not changed by `on` or `off`. The menu (plain `cleanup`, or the Start Menu entry) has the same two actions as items 8 and 9. `install.bat` adds a Cleanup entry to the Start Menu and never creates a Desktop shortcut.

## Tracking cleanup (browser and AI apps)

An optional module for Chrome, Edge, Brave and Firefox, and for VS Code, Cursor, Antigravity, Claude desktop, Claude Code and the ChatGPT desktop app. It only runs when you ask for it, and it starts with a preview.

**Deleted** (logins do not need these files):
- browser usage metrics (`BrowserMetrics`, `DeferredBrowserMetrics`) and browser crash reports
- the bounce-tracking databases (`DIPS` in Chromium browsers, `bounce-tracking-protection.sqlite` in Firefox)
- Firefox telemetry pings (`saved-telemetry-pings`, `datareporting`, `Pending Pings`) and Firefox crash reports
- crash dumps, logs and Sentry queues of VS Code, Cursor, Antigravity and Claude desktop, their telemetry id file (`machineid`), the Cursor AI code-tracking database, and Claude Code debug logs

**Turned off, not deleted** (each change is backed up first):
- `telemetry.telemetryLevel` set to `off` in the VS Code, Cursor and Antigravity settings, and crash reporting turned off in their `argv.json`
- Firefox telemetry preferences, added as a marked block in `user.js`
- the browser policy `MetricsReportingEnabled = false` for Chrome, Edge and Brave (Windows: current user; Linux: system policy folder, needs sudo)
- environment flags `DISABLE_TELEMETRY`, `DO_NOT_TRACK`, `DISABLE_ERROR_REPORTING` and `CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC`
- on Windows, as administrator: the Connected User Experiences and Telemetry service (`DiagTrack`) and its scheduled tasks

Never touched: cookies, saved logins, `Local State`, tokens, sessions, browser history, extensions and Gemini app data. Files of a browser or editor that is running are skipped.

Logs: Linux `~/.local/state/cleanup/logs/`, Windows `%LOCALAPPDATA%\cleanup\logs\`. Setting backups: Linux `~/.local/state/cleanup/tracking-backup/`, Windows `%LOCALAPPDATA%\cleanup\tracking-backup\`. Undo puts the settings back, but deleted tracking files are not restored; the apps create them again.

On Windows, `tracking-cleanup.ps1` must stay next to `cleanup-core.ps1`. `cleanup.exe` has it built in.

## Safety guarantees
- Nothing is deleted in a dry run, and plain `cleanup` always starts with one.
- **Never deleted:** saved passwords, cookies, logins and sessions, browser history, browser extensions (ad blockers), bank/finance apps, app settings, your Documents/Pictures/Downloads, Windows Prefetch and font cache, the registry, and anything on other or removable drives.
- Browser, editor and chat-app caches are **skipped while the app is running**.
- Anything optional or large is behind a y/N question; `-NoPrompt` (Windows) means "no".
- Linux keeps the running kernel plus one fallback. Windows never removes core Windows files.
- No network access, no telemetry, no background service.
- Still: this tool deletes files. Run the dry run first and read what it lists.

## Configuration
Linux only, all optional:
- `CLEANUP_PROTECT="/path/a:/path/b" cleanup --all` — never touch these paths.
- `~/.config/cleanup/protect.list` — one protected path per line (`~` allowed, `#` comments).
- `~/.protected` (if the folder exists) and `~/.cache/huggingface` are always protected.

## Repository layout
```
linux/      cleanup.sh, install.sh
windows/    cleanup-core.ps1, tracking-cleanup.ps1, cleanup.bat, cleanup.cmd, install.bat, build-exe.ps1, README.txt
legacy/     cleanup_v1.sh — the original first script, kept for history (do not use)
assets/     preview.png
.github/    workflows/release-windows-exe.yml — builds cleanup.exe on release tags
```

### Publishing a release (maintainers)
Push a tag like `v2.0.0`. The *Build Windows cleanup.exe* workflow builds `cleanup.exe` on `windows-latest`, writes a SHA-256 file and attaches both (plus a zip of the scripts) to the GitHub Release. You can also run it manually from the *Actions* tab.

## Contributing
Issues and pull requests are welcome — see [CONTRIBUTING.md](CONTRIBUTING.md). Version history is in [CHANGELOG.md](CHANGELOG.md).

## License
[MIT](LICENSE)
