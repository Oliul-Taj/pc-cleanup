#!/usr/bin/env bash
# Linux tests for cleanup.sh. Everything runs in a temporary HOME, and nothing is deleted.
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SCRIPT="$HERE/../linux/cleanup.sh"
INSTALL="$HERE/../linux/install.sh"
FAILS=0

pass() { echo "ok   - $1"; }
fail() { echo "FAIL - $1"; FAILS=$((FAILS + 1)); }
check() { if eval "$2"; then pass "$1"; else fail "$1"; fi; }

bash -n "$SCRIPT" && pass "cleanup.sh parses" || fail "cleanup.sh parses"
bash -n "$INSTALL" && pass "install.sh parses" || fail "install.sh parses"

T="$(mktemp -d)"
trap 'rm -rf -- "$T"' EXIT
export HOME="$T/home"
mkdir -p "$HOME/.cache/test-junk" "$HOME/.local/share/Trash/files" "$HOME/.config" "$HOME/.local/bin"
echo cache > "$HOME/.cache/test-junk/a.bin"
echo trash > "$HOME/.local/share/Trash/files/b.txt"
echo doc > "$HOME/keep.txt"

bash "$SCRIPT" --help > "$T/help.txt" 2>&1 </dev/null
check "--help exits 0 and names the tool" "grep -q 'safe disk cleanup' '$T/help.txt'"

bash "$SCRIPT" --dry-run > "$T/dry.txt" 2>&1 </dev/null
check "--dry-run exits 0" "[ $? -eq 0 ]"
check "--dry-run keeps cache file" "[ -f '$HOME/.cache/test-junk/a.bin' ]"
check "--dry-run keeps trash file" "[ -f '$HOME/.local/share/Trash/files/b.txt' ]"
check "--dry-run keeps personal file" "[ -f '$HOME/keep.txt' ]"

bash "$SCRIPT" --user --dry-run > "$T/udry.txt" 2>&1 </dev/null
check "--user --dry-run keeps cache file" "[ -f '$HOME/.cache/test-junk/a.bin' ]"

bash "$SCRIPT" --status > "$T/status.txt" 2>&1 </dev/null
check "--status exits 0" "[ $? -eq 0 ]"

bash "$SCRIPT" --protect > "$T/protect.txt" 2>&1 </dev/null
check "--protect dry run exits 0" "[ $? -eq 0 ]"
check "--protect finds its rules file" "! grep -qi 'rules.*not found' '$T/protect.txt'"

bash "$SCRIPT" --tracking > "$T/track.txt" 2>&1 </dev/null
check "--tracking preview exits 0" "[ $? -eq 0 ]"
check "--tracking preview keeps personal file" "[ -f '$HOME/keep.txt' ]"

bash "$SCRIPT" --definitely-not-an-option > /dev/null 2>&1 </dev/null
check "unknown option fails" "[ $? -ne 0 ]"

PREFIX="$T/prefix" bash "$INSTALL" > "$T/install.txt" 2>&1 </dev/null
check "install copies the command" "[ -x '$T/prefix/bin/cleanup' ]"
check "installed copy matches linux/cleanup.sh" "cmp -s '$T/prefix/bin/cleanup' '$SCRIPT'"
PREFIX="$T/prefix" bash "$INSTALL" --uninstall > /dev/null 2>&1 </dev/null
check "uninstall removes the command" "[ ! -e '$T/prefix/bin/cleanup' ]"

if [ "$FAILS" -eq 0 ]; then echo "All Linux tests passed."; exit 0; fi
echo "$FAILS Linux test(s) failed."
exit 1
