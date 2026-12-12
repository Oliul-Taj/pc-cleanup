#!/bin/bash

# ============================================================
#   🧹 PC CLEANUP SCRIPT - Full System Maintenance
#   Original v1 (first version) - kept for history only.
#   WARNING: this early script is aggressive (clears ALL of ~/.cache, /tmp, kills zombie
#   processes, resets swap, no dry-run, no prompts). Use linux/cleanup.sh instead.
#   Personal names/paths that were in the original have been removed.
#   Run: bash cleanup_v1.sh
# ============================================================

CYAN='\033[0;36m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
RED='\033[0;31m'
BOLD='\033[1m'
RESET='\033[0m'

section() { echo -e "\n${CYAN}${BOLD}━━━ $1 ━━━${RESET}"; }
done_msg() { echo -e "${GREEN}✔ $1${RESET}"; }
warn_msg() { echo -e "${YELLOW}⚠ $1${RESET}"; }
info_msg() { echo -e "  $1"; }

echo -e "${BOLD}"
echo "  ╔════════════════════════════════════╗"
echo "  ║     🧹 SYSTEM CLEANUP STARTED      ║"
echo "  ╚════════════════════════════════════╝"
echo -e "${RESET}"

# Show memory before
section "MEMORY BEFORE CLEANUP"
free -h
df -h / | tail -1 | awk '{print "  Disk used: "$3" / "$2" ("$5" used)"}'

# ─────────────────────────────────────────
section "APT PACKAGE CACHE"
sudo apt-get clean -y
sudo apt-get autoclean -y
sudo apt-get autoremove -y --purge
done_msg "APT cache cleaned"

# ─────────────────────────────────────────
section "SYSTEM JOURNAL LOGS"
sudo journalctl --vacuum-time=7d
done_msg "Logs older than 7 days removed"

# ─────────────────────────────────────────
section "THUMBNAIL CACHE"
rm -rf ~/.cache/thumbnails/*
done_msg "Thumbnail cache cleared"

# ─────────────────────────────────────────
section "USER APP CACHE"
if [ -d ~/.cache ]; then
    find ~/.cache -mindepth 1 -maxdepth 1 \
        ! -name "arduino" \
        ! -name "arduino-ide" \
        -exec rm -rf {} + 2>/dev/null
    done_msg "User app cache cleared (Arduino cache preserved)"
fi

# ─────────────────────────────────────────
section "FIREFOX CACHE"
rm -rf ~/.mozilla/firefox/*/cache2/* 2>/dev/null
rm -rf ~/.cache/mozilla/firefox/* 2>/dev/null
done_msg "Firefox cache cleared"

# ─────────────────────────────────────────
section "TRASH"
rm -rf ~/.local/share/Trash/files/*
rm -rf ~/.local/share/Trash/info/*
done_msg "Trash emptied"

# ─────────────────────────────────────────
section "TEMP FILES"
sudo rm -rf /tmp/* 2>/dev/null
sudo rm -rf /var/tmp/* 2>/dev/null
done_msg "Temp files cleared"

# ─────────────────────────────────────────
section "OLD SNAP REVISIONS"
if command -v snap &>/dev/null; then
    snap list --all | awk '/disabled/{print $1, $3}' | while read snapname revision; do
        sudo snap remove "$snapname" --revision="$revision" 2>/dev/null
    done
    done_msg "Old snap revisions removed"
else
    warn_msg "Snap not installed, skipping"
fi

# ─────────────────────────────────────────
section "BROKEN SYMLINKS IN HOME"
find ~ -maxdepth 3 -xtype l 2>/dev/null | while read link; do
    echo "  Removing broken symlink: $link"
    rm "$link"
done
done_msg "Broken symlinks cleaned"

# ─────────────────────────────────────────
section "PYTHON CACHE FILES"
find ~ -type d -name "__pycache__" 2>/dev/null | xargs rm -rf 2>/dev/null
find ~ -name "*.pyc" 2>/dev/null | xargs rm -f 2>/dev/null
done_msg "Python cache cleared"

# ─────────────────────────────────────────
section "OLD KERNEL IMAGES"
sudo apt-get autoremove --purge -y 2>/dev/null
done_msg "Old kernels removed if any"

# ─────────────────────────────────────────
section "KILL MEMORY-HOGGING BACKGROUND PROCESSES"
# Kill zombie processes
sudo kill $(ps -A -ostat,ppid | awk '/[zZ]/{print $2}') 2>/dev/null
# Drop VM page cache, dentries and inodes
sync
echo 3 | sudo tee /proc/sys/vm/drop_caches > /dev/null
done_msg "Zombie processes killed, page cache dropped"

# ─────────────────────────────────────────
section "SWAP RESET"
if swapon --show | grep -q '/'; then
    sudo swapoff -a && sudo swapon -a
    done_msg "Swap cleared and restarted"
else
    warn_msg "No swap detected, skipping"
fi

# ─────────────────────────────────────────
section "TOP 5 RAM-HUNGRY PROCESSES RIGHT NOW"
ps aux --sort=-%mem | awk 'NR<=6{printf "  %-10s %-6s %s\n", $1, $4"%", $11}'

# ─────────────────────────────────────────
section "MEMORY AFTER CLEANUP"
free -h
df -h / | tail -1 | awk '{print "  Disk used: "$3" / "$2" ("$5" used)"}'

echo -e "\n${GREEN}${BOLD}"
echo "  ╔════════════════════════════════════╗"
echo "  ║     ✅ CLEANUP COMPLETE!            ║"
echo "  ╚════════════════════════════════════╝"
echo -e "${RESET}"
