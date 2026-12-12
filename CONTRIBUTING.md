# Contributing

Thanks for helping! This is a small tool that deletes files, so the bar is **safety first**.

## Ground rules
- Never delete passwords, cookies, sessions, history, extensions, personal documents or anything on other drives.
- New cleaning targets must be *caches or temp data that the app recreates*. Anything large or optional must ask y/N.
- Every cleaning step must support the dry run (it reports sizes but deletes nothing).
- No hardcoded user names, paths, emails or machine names.

## Checks before opening a pull request
```bash
bash -n linux/cleanup.sh && bash -n linux/install.sh
shellcheck linux/*.sh                 # if installed
./linux/cleanup.sh --dry-run          # must delete nothing
./linux/cleanup.sh --status
```
Windows: run `windows\cleanup.bat -DryRun` on Windows 10/11 and, if you touched the launcher, `powershell -File windows\build-exe.ps1`.

## Style
- Bash: `set -uo pipefail`, quote variables, use `$HOME`, small functions, comments for *why*.
- PowerShell: Windows PowerShell 5.1 compatible, ASCII only in the script.
- Keep colors and layout of the charts consistent (see `assets/preview.png`).

## Reporting bugs
Open an issue with your OS/distro, the command you ran and the output (remove anything private).

By contributing you agree your work is released under the MIT license.
