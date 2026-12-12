#!/usr/bin/env bash
# install.sh — install / uninstall the `cleanup` command for the current user.
#
#   ./install.sh               copy cleanup.sh to ~/.local/bin/cleanup
#   ./install.sh --uninstall   remove it again
#   ./install.sh --force       overwrite an existing `cleanup` that is not this tool
#
# No sudo needed. Set PREFIX=/some/dir to install into PREFIX/bin instead of ~/.local/bin.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SRC="$HERE/cleanup.sh"
BIN_DIR="${PREFIX:-$HOME/.local}/bin"
TARGET="$BIN_DIR/cleanup"
MARK="cleanup — safe disk cleanup"

is_ours() { [ -f "$TARGET" ] && grep -q -- "$MARK" "$TARGET" 2>/dev/null; }

case "${1:-}" in
  -h|--help)
    sed -n '2,8p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'; exit 0 ;;
  --uninstall|-u)
    if [ ! -e "$TARGET" ]; then echo "Nothing to remove: $TARGET does not exist."; exit 0; fi
    if ! is_ours; then echo "$TARGET is not this tool — leaving it alone."; exit 1; fi
    rm -f -- "$TARGET"; echo "Removed $TARGET"
    echo "(Your optional settings in ~/.config/cleanup/ were not touched.)"; exit 0 ;;
  ""|--force|-f) ;;
  *) echo "Unknown option: $1 (try --help)"; exit 1 ;;
esac

[ -f "$SRC" ] || { echo "cleanup.sh not found next to install.sh ($SRC)"; exit 1; }
bash -n "$SRC" || { echo "cleanup.sh failed a syntax check — not installing."; exit 1; }
if [ -e "$TARGET" ] && ! is_ours && [ "${1:-}" != "--force" ] && [ "${1:-}" != "-f" ]; then
  echo "$TARGET already exists and is not this tool. Re-run with --force to replace it."; exit 1
fi

mkdir -p "$BIN_DIR"
install -m 755 "$SRC" "$TARGET"
echo "Installed: $TARGET"
command -v python3 >/dev/null 2>&1 || echo "Note: python3 is missing — the charts and health panel need it (sudo apt install python3)."
case ":$PATH:" in
  *":$BIN_DIR:"*) echo "Run it with:  cleanup" ;;
  *) echo "Add $BIN_DIR to your PATH (e.g. add this line to ~/.bashrc):"
     echo "    export PATH=\"$BIN_DIR:\$PATH\""
     echo "Then open a new terminal and run:  cleanup" ;;
esac
