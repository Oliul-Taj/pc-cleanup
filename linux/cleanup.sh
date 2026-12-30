#!/usr/bin/env bash
# =============================================================================
#  cleanup — safe disk cleanup + system health panel for Linux (v2.3)
#
#  cleanup              step by step: dry run first, then you choose 1 / 2 / 3 / q
#  cleanup --dry-run    (-n) only show what WOULD be freed, delete nothing
#  cleanup --user       (-u) 1) only YOUR caches, junk and trash — no password needed
#  cleanup --all        (-a) 2) same as --user PLUS system leftovers via sudo: package
#                            cache, old logs, old snaps, unused kernels (keeps running + one)
#  cleanup --status          battery / CPU / RAM / GPU health only (read-only, deletes nothing)
#  cleanup --mem        3) RAM: show what holds memory, then drop kernel caches (sudo, y/N).
#                            Never closes apps. --mem --dry-run only shows what it would free.
#  cleanup --protected       review the optional ~/.protected folder (only if it exists)
#  cleanup --help       (-h)
#
#  tracking cleanup (v2.1):
#  cleanup --tracking          preview browser / AI-app tracking data and telemetry settings
#  cleanup --tracking --apply  delete that tracking data and turn telemetry settings off
#  cleanup --tracking --undo   restore the settings changed by the last --apply
#
#  AI-spyware & malware protection (v2.3):
#  cleanup --protect           dry run: scan extensions, tasks/units, stealer folders, AI hooks
#  cleanup --protect --apply   preview first, ask y/N, then block/quarantine (with backup)
#  cleanup --protect --undo    restore items changed by the last --protect --apply
#  cleanup --unblock           remove hosts blocks that cleanup added (asks y/N, backup kept)
#
#  Never deletes personal files (documents, photos, downloads) or core system files.
#  Never touched: saved passwords, cookies, logins/sessions, browser history, extensions
#  (ad blockers), bank/finance apps, app settings, anything on other/removable drives, and
#  every path you list in $CLEANUP_PROTECT or ~/.config/cleanup/protect.list (one per line).
#  Browser / editor caches are skipped while that app is running.
#  After every run: before/after stacked disk bars + folder bars, drawn in the terminal,
#  then a battery / CPU / RAM / GPU health panel with OK / WARM / HOT badges + suggestions.
#  Needs: bash, coreutils, python3 (for the charts). Optional: upower, nvidia-smi, sudo.
# =============================================================================
set -uo pipefail
shopt -s nullglob dotglob

# ---- user context (works under sudo too) ------------------------------------
USER_NAME="${SUDO_USER:-${USER:-$(id -un)}}"
H="$(getent passwd "$USER_NAME" | cut -d: -f6)"; H="${H:-$HOME}"
SELF="$(readlink -f "${BASH_SOURCE[0]}")"

C='\033[0;36m'; G='\033[0;32m'; Y='\033[1;33m'; R='\033[0;31m'; B='\033[1m'; X='\033[0m'
[ -t 1 ] || { C=; G=; Y=; R=; B=; X=; }
section() { printf "\n${C}${B}━━ %s ━━${X}\n" "$1"; }
warn()    { printf "${Y}  ⚠ %s${X}\n" "$*"; }
info()    { printf "    %s\n" "$*"; }
# run a command as root (directly when already root, otherwise through sudo)
as_root() { if [ "$(id -u)" -eq 0 ]; then "$@"; else sudo "$@"; fi; }
HAVE_PY=1; command -v python3 >/dev/null 2>&1 || HAVE_PY=0
need_py() { [ "$HAVE_PY" -eq 1 ] || { warn "python3 not found — charts / health panel skipped (install python3)"; return 1; }; }

MEM_DRY=; MODE=dry; DO_USER=1; DO_SYS=1; SYS_ONLY=0; INTERACTIVE=0; NO_REPORT=0
case "${1:-}" in
  "")              MODE=dry; INTERACTIVE=1 ;;
  -n|--dry-run)    MODE=dry ;;
  -u|--user)       MODE=real; DO_SYS=0 ;;
  -a|--all)        MODE=real ;;
  --system-only)   MODE=real; DO_USER=0; SYS_ONLY=1 ;;        # internal (used by --all)
  --protected)     MODE=protected ;;
  --status)        MODE=status ;;
  --mem)           MODE=mem; case "${2:-}" in -n|--dry-run) MEM_DRY=dry ;; esac ;;
  --tracking)      MODE=tracking ;;
  --protect)       MODE=protect ;;
  --unblock)       MODE=unblock ;;
  -h|--help)       sed -n '2,31p' "$SELF" | sed 's/^# \{0,1\}//'; exit 0 ;;
  *) echo "Unknown option: $1 (try --help)"; exit 1 ;;
esac
[ "${2:-}" = "--no-report" ] && NO_REPORT=1

TOTAL=0                                   # bytes freed / would be freed
FREED_FILE="${CLEANUP_FREED_FILE:-$(mktemp)}"   # "key<TAB>bytes" per deletion, for the chart
human() { numfmt --to=iec --suffix=B "${1:-0}" 2>/dev/null || echo "${1}B"; }
size_of() { du -sb --one-file-system -- "$@" 2>/dev/null | awk '{s+=$1} END{print s+0}'; }
free_b()  { df -B1 --output=avail / | tail -1 | tr -d ' '; }
# chart bucket for a path: ~/X -> "~/X", /var/... -> "/var"
bucket() { case "$1" in "$H"/*) local r=${1#"$H"/}; echo "~/${r%%/*}" ;; /*) local r=${1#/}; echo "/${r%%/*}" ;; esac; }

# Protected paths are never deleted by any mode. Sources (all optional):
#   $CLEANUP_PROTECT (colon-separated), ~/.config/cleanup/protect.list (one path per line),
#   ~/.protected if it exists, and ~/.cache/huggingface (big ML model downloads).
PROTECTED_DIR="$H/.protected"
PROTECT_LIST=("$H/.cache/huggingface")
[ -d "$PROTECTED_DIR" ] && PROTECT_LIST+=("$PROTECTED_DIR")
if [ -n "${CLEANUP_PROTECT:-}" ]; then IFS=: read -r -a _pp <<< "$CLEANUP_PROTECT"; PROTECT_LIST+=("${_pp[@]}"); fi
if [ -f "${XDG_CONFIG_HOME:-$H/.config}/cleanup/protect.list" ]; then
  while IFS= read -r _l; do
    case "$_l" in ""|"#"*) ;; *) PROTECT_LIST+=("${_l/#\~/$H}") ;; esac
  done < "${XDG_CONFIG_HOME:-$H/.config}/cleanup/protect.list"
fi
is_protected() { local r p; r=$(readlink -f -- "$1" 2>/dev/null || echo "$1")
  for p in "${PROTECT_LIST[@]}"; do
    [ -n "$p" ] || continue
    case "$r/" in "$p"/*) return 0 ;; esac
    case "$1/" in "$p"/*) return 0 ;; esac
  done
  return 1; }
# zap LABEL PATH... : delete the given paths (files or whole dirs)
zap() {
  local label="$1"; shift; local p list=() s
  for p in "$@"; do is_protected "$p" && continue; [ -e "$p" ] || [ -L "$p" ] && list+=("$p"); done
  [ ${#list[@]} -eq 0 ] && return 0
  s=$(size_of "${list[@]}")
  if [ "$s" -eq 0 ]; then [ "$MODE" = real ] && rm -rf --one-file-system -- "${list[@]}" 2>/dev/null; return 0; fi
  TOTAL=$((TOTAL + s)); printf '%s\t%s\n' "$(bucket "${list[0]}")" "$s" >> "$FREED_FILE"
  printf "  %-46s %8s\n" "$label" "$(human "$s")"
  [ "$MODE" = real ] && rm -rf --one-file-system -- "${list[@]}" 2>/dev/null
  return 0
}
# zap_in LABEL DIR... : empty the directories but keep them
zap_in() { local label="$1"; shift; local d items=(); for d in "$@"; do [ -d "$d" ] && items+=("$d"/*); done; zap "$label" "${items[@]}"; }
# zap_find LABEL FIND-ARGS... : delete whatever find(1) matches (safe with spaces)
zap_find() { local label="$1"; shift; local found=(); mapfile -d '' -t found < <(find "$@" -print0 2>/dev/null); zap "$label" "${found[@]}"; }
# running NAME... : true if any of these processes runs for the user
running() { local n; for n in "$@"; do pgrep -u "$USER_NAME" -x "$n" >/dev/null 2>&1 && return 0; done; return 1; }

# ---- usage snapshot for the ring chart --------------------------------------
# writes "root<TAB>/dir<TAB>bytes" and "home<TAB>~/dir<TAB>bytes" lines + disk totals
snapshot() {
  local out="$1"
  { df -B1 --output=size,used,avail / | tail -1 | awk '{print "disk\t/\t"$1"\t"$2"\t"$3}'
    du -x -d1 -B1 / 2>/dev/null | awk -F'\t' '$2!="/"{print "root\t"$2"\t"$1}'
    du -x -d1 -B1 "$H" 2>/dev/null | awk -F'\t' -v h="$H" '$2!=h{sub(h"/","~/",$2); print "home\t"$2"\t"$1}'
  } > "$out"
}
# =============================================================================
#  USER PART (runs as you, no sudo)
# =============================================================================
user_part() {
  section "Caches in ~/.cache"
  zap_in "Thumbnails"                 "$H/.cache/thumbnails"
  zap    "pip cache"                  "$H/.cache/pip"
  zap    "npm cache"                  "$H/.npm/_cacache" "$H/.npm/_logs"
  zap    "yarn / pnpm cache"          "$H/.cache/yarn" "$H/.cache/pnpm"
  zap    "Go build cache"             "$H/.cache/go-build"
  zap    "node-gyp / typescript cache" "$H/.cache/node-gyp" "$H/.cache/typescript"
  zap    "GStreamer / mesa shader cache" "$H/.cache/gstreamer-1.0" "$H/.cache/mesa_shader_cache"

  section "Browsers (cache only — passwords, cookies, logins kept)"
  if running chrome google-chrome chromium chromium-browser; then
    warn "Chrome/Chromium is running — skipped (close it and run again)"
  else
    zap "Chrome disk cache"    "$H"/.cache/google-chrome/*/Cache "$H"/.cache/google-chrome/*/"Code Cache" "$H"/.cache/google-chrome/*/GPUCache
    zap "Chrome GPU/SW caches" "$H"/.config/google-chrome/*/GPUCache "$H"/.config/google-chrome/*/"Service Worker"/CacheStorage \
                               "$H"/.config/google-chrome/*/"Service Worker"/ScriptCache "$H"/.config/google-chrome/{GrShaderCache,ShaderCache,GraphiteDawnCache}
    zap "Chromium cache"       "$H"/.cache/chromium/*/Cache "$H"/.cache/chromium/*/"Code Cache" "$H"/.config/chromium/*/GPUCache \
                               "$H"/.config/chromium/*/"Service Worker"/CacheStorage "$H"/snap/chromium/common/.cache/chromium/*/Cache
  fi
  if running firefox firefox-bin; then
    warn "Firefox is running — skipped (close it and run again)"
  else
    zap "Firefox cache" "$H"/.cache/mozilla/firefox/*/{cache2,startupCache,thumbnails} \
                        "$H"/snap/firefox/common/.cache/mozilla/firefox/*/{cache2,startupCache,thumbnails}
  fi

  section "Apps: Claude, VS Code, Cursor, Antigravity (cache + old logs)"
  local app dir procs
  for app in "Claude:claude" "Code:code" "Cursor:cursor" "Antigravity:antigravity"; do
    dir="$H/.config/${app%%:*}"; procs="${app#*:}"
    [ -d "$dir" ] || continue
    if running "$procs" "${procs^}"; then warn "${app%%:*} is running — cache skipped"; continue; fi
    # Only throw-away cache folders; vm_bundles, sessions, settings are untouched.
    zap "${app%%:*} cache" "$dir"/{Cache,"Code Cache",GPUCache,DawnGraphiteCache,DawnWebGPUCache,CachedData,CachedExtensionVSIXs,"Service Worker/CacheStorage"} \
                           "$dir"/Crashpad/{completed,pending}
    # logs older than 3 days
    [ -d "$dir/logs" ] && zap_find "${app%%:*} logs (>3 days)" "$dir/logs" -mindepth 1 -maxdepth 1 -mtime +3
  done

  section "Trash, crash dumps, leftovers"
  zap_in "Trash" "$H/.local/share/Trash/files" "$H/.local/share/Trash/info" "$H/.local/share/Trash/expunged"
  zap_find "Your crash dumps in /var/crash" /var/crash -maxdepth 1 -user "$USER_NAME" -type f
  zap ".xsession-errors.old"   "$H/.xsession-errors.old"

  section "Broken symlinks"
  # Only in your own folders. Links into removable/other drives (/run/media, /media, /mnt)
  # are kept — they are just "offline" while the drive is unmounted.
  local l t n=0
  while IFS= read -r -d '' l; do
    t=$(readlink "$l"); case "$t" in /run/media/*|/media/*|/mnt/*) continue ;; esac
    case "$(basename "$l")" in Singleton*) continue ;; esac
    n=$((n+1)); info "broken: $l -> $t"; [ "$MODE" = real ] && rm -f -- "$l"
  done < <(find "$H" "$H"/{Desktop,Documents,Downloads,Pictures,Music,Videos,Templates} "$H/.local/bin" "$H/.local/share/applications" \
             -maxdepth 1 -xtype l -print0 2>/dev/null)
  [ $n -eq 0 ] && info "none"
}

# =============================================================================
#  SYSTEM PART (needs root; --all re-runs this script with sudo --system-only)
# =============================================================================
sys_part() {
  local AS=""; [ "$(id -u)" -eq 0 ] || AS="(estimate) "
  if command -v apt-get >/dev/null 2>&1; then
  section "${AS}APT"
  zap "APT package cache" /var/cache/apt/archives/*.deb /var/cache/apt/archives/partial/* /var/cache/apt/*.bin
  if [ "$MODE" = real ]; then
    apt-get clean -y >/dev/null
    apt-get autoremove --purge -y 2>&1 | grep -E '^(Removing|Purging)' | sed 's/^/    /'
  else
    apt-get -s autoremove --purge 2>/dev/null | awk '/^Purg|^Remv/{print "    would remove: " $2}'
  fi

  section "${AS}Old kernels (keep running + newest one)"
  local run base v keep=() vers=() pk=()
  run=$(uname -r); base=${run%-generic}
  mapfile -t vers < <(dpkg-query -W -f='${Package} ${db:Status-Abbrev}\n' 'linux-image-[0-9]*' 2>/dev/null \
                      | awk '$2=="ii"{sub("linux-image-","",$1); sub("-generic$","",$1); print $1}' | sort -uV)
  keep=("$base"); for v in $(printf '%s\n' "${vers[@]}" | sort -rV); do [ "$v" != "$base" ] && { keep+=("$v"); break; }; done
  for v in "${vers[@]}"; do
    printf '%s\n' "${keep[@]}" | grep -qx "$v" && continue
    mapfile -t -O "${#pk[@]}" pk < <(dpkg-query -W -f='${Package} ${db:Status-Abbrev}\n' "linux-*$v*" 2>/dev/null | awk '$2 ~ /^[ir]/{print $1}')
  done
  info "installed: ${vers[*]:-?}  | running: $base  | keeping: ${keep[*]}"
  if [ ${#pk[@]} -gt 0 ]; then
    info "remove: ${pk[*]}"
    [ "$MODE" = real ] && apt-get purge -y "${pk[@]}" >/dev/null 2>&1
  else info "nothing to remove"; fi

  section "${AS}Orphaned /boot and kdump initrd files"
  local f ver
  for f in /boot/initrd.img-* /var/lib/kdump/initrd.img-*; do
    ver=${f##*/initrd.img-}
    [ -e "/boot/vmlinuz-$ver" ] || zap "orphan $(basename "$f") ($(dirname "$f"))" "$f"
  done
  for f in /var/lib/kdump/vmlinuz-*; do ver=${f##*/vmlinuz-}; [ -e "/boot/vmlinuz-$ver" ] || zap "orphan kdump vmlinuz-$ver" "$f"; done

  else
    section "${AS}Package cache"
    if command -v dnf >/dev/null 2>&1; then
      zap_in "dnf package cache" /var/cache/dnf /var/cache/libdnf5
    elif command -v pacman >/dev/null 2>&1 && command -v paccache >/dev/null 2>&1; then
      if [ "$MODE" = real ]; then paccache -rk2 2>&1 | sed 's/^/    /'; else paccache -dk2 2>&1 | sed 's/^/    /'; fi
    elif command -v zypper >/dev/null 2>&1; then
      zap_in "zypper package cache" /var/cache/zypp/packages
    else info "no supported package manager found (apt / dnf / pacman+paccache / zypper) — skipped"; fi
  fi

  if command -v journalctl >/dev/null 2>&1; then
  section "${AS}Journal logs (keep 7 days)"
  info "$(journalctl --disk-usage 2>/dev/null)"
  [ "$MODE" = real ] && journalctl --vacuum-time=7d 2>&1 | tail -1 | sed 's/^/    /'
  fi
  zap_find "Rotated logs older than 7 days (/var/log)" /var/log -type f \( -name '*.gz' -o -name '*.[0-9]' \) -mtime +7

  if command -v snap >/dev/null 2>&1; then
  section "${AS}Snaps"
  local name rev
  while read -r name rev; do
    local sf="/var/lib/snapd/snaps/${name}_${rev}.snap"
    printf "  %-46s %8s\n" "disabled snap $name (rev $rev)" "$(human "$(size_of "$sf")")"
    TOTAL=$((TOTAL + $(size_of "$sf"))); printf '/var\t%s\n' "$(size_of "$sf")" >> "$FREED_FILE"
    [ "$MODE" = real ] && snap remove "$name" --revision="$rev" >/dev/null 2>&1
  done < <(snap list --all 2>/dev/null | awk '/disabled/{print $1, $3}')
  [ "$MODE" = real ] && snap set system refresh.retain=2 && info "snap refresh.retain = 2 (keeps only 1 old copy per snap)"
  # Seed = factory copies used once at install. Safe to drop only when seeding has
  # finished; files that are hard-linked into /var/lib/snapd/snaps free nothing, so keep them.
  if snap debug seeding 2>/dev/null | grep -q 'seeded: *true'; then
    local seed=() s
    for s in /var/lib/snapd/seed/snaps/*.snap; do [ "$(stat -c %h "$s")" -eq 1 ] && seed+=("$s"); done
    zap "snap seed (install-time copies)" "${seed[@]}"
  else info "snap seeding not finished — seed kept"; fi
  fi

  section "${AS}Crash reports and temp files (>7 days)"
  zap_find "/var/crash (system + other users)" /var/crash -mindepth 1 -maxdepth 1 ! -user "$USER_NAME"
  zap_find "/tmp, /var/tmp files older than 7 days" /tmp /var/tmp -xdev -mindepth 1 -type f -mtime +7 \
        ! -path '*/systemd-private-*' ! -path '*/.X11-unix/*' ! -path '*/.ICE-unix/*'
}

# =============================================================================
#  TERMINAL DISK CHART (pure python3 stdlib, drawn with ANSI colours in the terminal)
# =============================================================================
make_report() {   # make_report BEFORE_SNAPSHOT AFTER_SNAPSHOT|"" MODE
  need_py || return 0
  local color=1; { [ -t 1 ] && [ -z "${NO_COLOR:-}" ]; } || color=0
  COLS=$(tput cols 2>/dev/null || echo 80) python3 - "$1" "${2:-}" "$FREED_FILE" "$3" "$color" <<'PY'
import sys, os, math, collections
before_f, after_f, freed_f, mode, color = sys.argv[1:6]; color = color == "1"
cols = int(os.environ.get("COLS", "80") or 80)
def load(f):
    d = {"root": {}, "home": {}, "disk": None}
    for line in open(f):
        p = line.rstrip("\n").split("\t")
        if p[0] == "disk": d["disk"] = tuple(int(x) for x in p[2:5])
        elif len(p) == 3 and p[2].isdigit(): d[p[0]][p[1]] = int(p[2])
    return d
B = load(before_f)
freed = collections.Counter()
for line in open(freed_f):
    k, v = line.rstrip("\n").split("\t"); freed[k] += int(v)
if after_f: A = load(after_f)
else:                                   # dry run: after = before minus what would be freed
    A = {"root": dict(B["root"]), "home": dict(B["home"])}
    for k, v in freed.items():
        if k.startswith("~/"):
            A["home"][k] = max(0, A["home"].get(k, 0) - v); A["root"]["/home"] = max(0, A["root"].get("/home", 0) - v)
        else: A["root"][k] = max(0, A["root"].get(k, 0) - v)
    t = sum(freed.values()); s_, u_, a_ = B["disk"]; A["disk"] = (s_, u_ - t, a_ + t)
GB = 1024**3
def fmt(b): return f"{b/GB:.1f}G" if b >= GB / 10 else f"{b/1024**2:.0f}M"
PAL = {"/home": 33, "/usr": 76, "/var": 208, "/opt": 178, "/boot": 76, "/snap": 167, "other": 220, "free": 255}   # blue green orange yellow white
def segs(D):
    size, used, avail = D["disk"]
    top = [(k, D["root"].get(k, 0)) for k in ("/home", "/usr", "/var")]
    top.append(("other", max(0, used - sum(v for _, v in top))))
    return [(k, v) for k, v in top if v > 0] + [("free", avail)], size
def fg(c): return f"\033[38;5;{c}m" if color else ""
def bg(c): return f"\033[48;5;{c}m" if color else ""
RST = "\033[0m" if color else ""
PAL_B = {"/home": 25, "/usr": 28, "/var": 166, "other": 178, "free": 244}   # Before: darker shades
PAL_A = {"/home": 75, "/usr": 77, "/var": 214, "other": 227, "free": 250}   # After: lighter shades (also legend)
SEGLAB = {"/home": "/home", "/usr": "/usr", "/var": "/var", "other": "/other", "free": "/free"}
def seg_widths(D, W):
    """cells per part (/home /usr /var /other /free) by largest remainder; fixed from Before"""
    sg, size = segs(D); tot = sum(v for _, v in sg) or 1
    lw = [len(SEGLAB[k]) + 1 for k, _ in sg]        # each part wider than its label (labels never touch)
    raw = [W * v / tot for _, v in sg]; n = [max(m, int(x)) for m, x in zip(lw, raw)]
    while sum(n) > W and any(a > m for a, m in zip(n, lw)):
        j = max(range(len(n)), key=lambda i: n[i] - lw[i]); n[j] -= 1
    for i in sorted(range(len(n)), key=lambda i: -(raw[i] - int(raw[i]))):
        if sum(n) >= W: break
        n[i] += 1
    return [(k, v, c) for (k, v), c in zip(sg, n)]
def seg_line(sw, pal, vals=None):
    """one space between parts; in After each part keeps its Before column, shrunk part ends in dim ░"""
    ch = {"/home": "H", "/usr": "U", "/var": "V", "other": "O", "free": "."}; parts = []
    for k, v, n in sw:
        m = n
        if vals is not None:
            a = vals.get(k, 0); m = n if v <= 0 else min(n, round(n * a / v))
            if a > 0 and m == 0: m = 1
        parts.append((fg(pal[k]) + "█" * m + RST + fg(238) + "░" * (n - m) + RST) if color else ch[k] * m + "-" * (n - m))
    return " ".join(parts)
sb, ub, ab = B["disk"]; sa, ua, aa = A["disk"]
est = "" if after_f else " (estimate)"
after_lab = "After" if after_f else "After (est.)"
print(f"\n  Disk / (root) — before vs after cleanup{est}")
LW = 12                                                   # width of the row labels
summ_b = f"{fmt(ub)} used · {fmt(ab)} free"
summ_a = f"{fmt(ua)} used · {fmt(aa)} free"
ngaps = len(segs(B)[0]) - 1
# figures stay beside each bar whenever the bar can keep at least 24 cells
W = cols - (3 + LW + 1 + 2 + max(len(summ_b), len(summ_a)))
side = W >= 24 + ngaps
if not side: W = cols - (3 + LW + 1)
W = max(16 + ngaps, min(50, W))
sw = seg_widths(B, W - ngaps)
for lab_, vals, summ in (("Before", None, summ_b), (after_lab, dict(segs(A)[0]), summ_a)):
    bar_ = seg_line(sw, PAL_A, vals)                      # same colours as the legend on both rows
    if side:
        print(f"   {lab_:<{LW}} {bar_}  {summ}")
    else:                                                 # very narrow: figures on the next line, under the bar
        print(f"   {lab_:<{LW}} {bar_}")
        print(f"   {'':<{LW}} {summ}")
legs, leg, ln = [], "   ", 3                               # legend (Before sizes) under both bars
for k, v in segs(B)[0]:
    item = f"{'/' + k if not k.startswith('/') else k} {fmt(v)}"
    if ln + len(item) + 4 > cols and leg.strip(): legs.append(leg); leg, ln = "   ", 3
    leg += f"{fg(PAL_A[k])}■{RST} {item}   "; ln += len(item) + 5
legs.append(leg)
for l_ in legs: print(l_.rstrip())
d_used = ub - ua
if abs(d_used) < 1024**2 // 2 and abs(aa - ab) < 1024**2 // 2:
    print("   Change: none (disk usage stays the same)")
else:
    sign = "-" if d_used >= 0 else "+"
    word = "freed" if after_f else "would be freed"
    du = abs(d_used)
    dus = f"{du / 1024**2:.0f}MB" if du < GB else fmt(du)
    print(f"   Change: {sign}{dus} used ({word}; free space {fmt(ab)} → {fmt(aa)})")
# ---- top folders: horizontal bars, before vs after -------------------------
BW = max(10, min(30, cols - 46))
items = [(k, v) for k, v in B["root"].items() if k != "/home"] + list(B["home"].items())
items = sorted(items, key=lambda x: -x[1])[:10]
mx = max(v for _, v in items) if items else 1
print(f"\n  Biggest folders (% of disk){est}:")
for k, v in items:
    after = (A["home"] if k.startswith("~/") else A["root"]).get(k, v)
    n = max(1, round(BW * v / mx)); na = round(BW * after / mx)
    c = PAL.get(k, 33 if k.startswith("~/") else 245)
    bar = (fg(c) + "█" * na + RST + fg(c) + "░" * (n - na) + RST) if color else ("#" * na + "-" * (n - na))
    d = f"  -{fmt(v - after)}" if v - after >= 1024**2 else ""
    print(f"   {k[:18]:<18} {bar}{' ' * (BW - n)} {fmt(after):>6} {100*after/sb:5.1f}%{d}")
if freed:
    print(f"  {'Freed' if after_f else 'Would free'}: {fmt(sum(freed.values()))}" +
          ("   (░ = part that goes away)" if not after_f else ""))
PY
}

# =============================================================================
#  SYSTEM HEALTH: battery · CPU · GPU (same bar style as the folder chart)
#  Read-only. Never wakes a sleeping NVIDIA GPU and never loads its driver.
# =============================================================================
health_report() {
  need_py || return 0
  local color=1; { [ -t 1 ] && [ -z "${NO_COLOR:-}" ]; } || color=0
  COLS=$(tput cols 2>/dev/null || echo 80) python3 - "$color" <<'PY'
import os, re, sys, glob, time, subprocess
color = sys.argv[1] == "1"
cols = int(os.environ.get("COLS", "80") or 80)
BW = max(8, min(20, cols - 70))                  # leaves room for the detail text
def fg(c): return f"\033[38;5;{c}m" if color else ""
RST = "\033[0m" if color else ""
OKC, WARNC, BADC, DIM = 76, 178, 196, 238
GRN, BLU, ORG, CYN = 76, 33, 208, 51
C_BAT, C_BATH, C_CPU, C_CPUT, C_RAM, C_SWAP, C_IGPU, C_DGPU, C_DGPUT = 83, 28, 220, 39, 203, 160, 250, 243, 69
# battery light/deep green, CPU yellow, temps blue (badge shows OK/WARM/HOT), RAM red, GPUs light/deep grey
ICONC = 245                                   # muted grey for the row icons
import unicodedata
ICONS = [("Battery health", "♥"), ("Battery", "▮"), ("CPU temp", "♨"), ("CPU", "⚙"), ("RAM", "▤"), ("Swap", "▤"),
         ("dGPU temp", "♨"), ("iGPU", "◈"), ("dGPU", "◈")]
def rd(p):
    try:
        with open(p) as f: return f.read().strip()
    except Exception: return None
def run(cmd, t=3):
    try: return subprocess.run(cmd, capture_output=True, text=True, timeout=t).stdout
    except Exception: return ""
def num(s):
    m = re.search(r"-?\d+(\.\d+)?", s or ""); return float(m.group()) if m else None
def bar(frac, c):
    frac = max(0.0, min(1.0, frac or 0)); n = round(BW * frac)
    if not color: return "#" * n + "-" * (BW - n)
    return fg(c) + "█" * n + RST + fg(DIM) + "░" * (BW - n) + RST
def badge(level, text):
    c = {"ok": OKC, "warn": WARNC, "bad": BADC, "off": 245}[level]
    return f"{fg(c)}[{text}]{RST}" + " " * max(0, 8 - len(text))
vis = lambda s: len(re.sub(r"\033\[[0-9;]*m", "", s))
alerts = []
def row(label, b, value, bdg, detail=""):
    ic = next((v for k, v in ICONS if label.startswith(k)), " ")
    pad = 1 if unicodedata.east_asian_width(ic) in ("W", "F") else 2   # wide icon (⚡) takes 2 cells
    line = f"   {fg(ICONC)}{ic}{RST}{' ' * pad}{label[:16]:<16} {b} {value:>6} {bdg}"
    room = cols - vis(line) - 2
    if detail and len(detail) <= room:
        line += "  " + detail
    elif detail:                                 # narrow terminal: detail on its own line
        w = max(10, cols - 8); line = line.rstrip() + "\n      " + (detail if len(detail) <= w else detail[:w - 1] + "…")
    print(line)

print("\n  System health (battery · CPU · RAM · GPU):")
out = []                                         # rows are printed after the summary line
S = {}                                           # readings for the suggestions

# ---------------- battery ----------------
bat = None
up = run(["upower", "-e"])
devs = [l.strip() for l in up.splitlines() if "/battery_" in l]
if devs:
    path = next((d for d in devs if d.endswith("battery_BAT1")), devs[0])
    info = {}
    for l in run(["upower", "-i", path]).splitlines():
        if ":" in l:
            k, v = l.split(":", 1); info.setdefault(k.strip(), v.strip())
    bat = dict(name=path.rsplit("battery_", 1)[-1], pct=num(info.get("percentage")),
               state=info.get("state", "?"), cap=num(info.get("capacity")),
               ef=num(info.get("energy-full")), efd=num(info.get("energy-full-design")),
               rate=num(info.get("energy-rate")), tte=info.get("time to empty"), ttf=info.get("time to full"))
else:                                            # no upower: fall back to sysfs
    for p in sorted(glob.glob("/sys/class/power_supply/BAT*")):
        cf, cfd = num(rd(p + "/charge_full") or rd(p + "/energy_full")), num(rd(p + "/charge_full_design") or rd(p + "/energy_full_design"))
        ef_, efd_ = num(rd(p + "/energy_full")), num(rd(p + "/energy_full_design"))
        if ef_ and efd_:                                   # energy_* is in µWh
            ef_, efd_ = ef_ / 1e6, efd_ / 1e6
        else:                                              # charge_* is in µAh: Wh = Ah × design voltage
            v_ = (num(rd(p + "/voltage_min_design")) or num(rd(p + "/voltage_now")) or 0) / 1e6
            ef_ = cf * v_ / 1e6 if cf and v_ else None
            efd_ = cfd * v_ / 1e6 if cfd and v_ else None
        pw_ = num(rd(p + "/power_now"))
        if pw_ is None:
            cur_, vn_ = num(rd(p + "/current_now")), num(rd(p + "/voltage_now"))
            pw_ = cur_ * vn_ / 1e12 if cur_ is not None and vn_ else None   # µA × µV → W
        bat = dict(name=os.path.basename(p), pct=num(rd(p + "/capacity")), state=(rd(p + "/status") or "?").lower(),
                   cap=(100 * cf / cfd if cf and cfd else None), ef=ef_, efd=efd_,
                   rate=(abs(pw_) if pw_ else None), tte=None, ttf=None)
        break
if bat and bat["pct"] is not None:
    sysd = f"/sys/class/power_supply/{bat['name']}"
    if not (bat["ef"] and bat["efd"]):                      # upower gave no Wh: read them from sysfs
        ef_, efd_ = num(rd(sysd + "/energy_full")), num(rd(sysd + "/energy_full_design"))
        if ef_ and efd_:
            bat["ef"], bat["efd"] = ef_ / 1e6, efd_ / 1e6
        else:
            cf_, cfd_ = num(rd(sysd + "/charge_full")), num(rd(sysd + "/charge_full_design"))
            v_ = (num(rd(sysd + "/voltage_min_design")) or num(rd(sysd + "/voltage_now")) or 0) / 1e6
            if cf_ and cfd_ and v_: bat["ef"], bat["efd"] = cf_ * v_ / 1e6, cfd_ * v_ / 1e6
    cyc = num(rd(sysd + "/cycle_count"))
    p, st = bat["pct"], bat["state"]
    c = C_BAT if p >= 20 else BADC
    lvl, txt = ("ok", "OK") if p >= 40 else ("warn", "LOW") if p >= 20 else ("bad", "VERY LOW")
    if st == "charging": icon, lvl, txt = "⚡ charging", "ok", "CHRG"
    elif st in ("fully-charged", "full"): icon, lvl, txt = "● full", "ok", "FULL"
    elif st == "discharging": icon = "▼ on battery"
    else: icon = st
    det = icon
    if bat["rate"]: det += f" · {bat['rate']:.1f} W"
    if st == "discharging" and bat["tte"]: det += " · ~" + bat['tte'].replace(' hours', ' h').replace(' minutes', ' min') + " left"
    if st == "charging" and bat["ttf"]: det += " · ~" + bat['ttf'].replace(' hours', ' h').replace(' minutes', ' min') + " to full"
    if lvl != "ok" and st == "discharging": alerts.append(f"battery {p:.0f}%")
    if st == "discharging" and (bat["rate"] or 0) > 25:
        det += " (high drain)"; alerts.append(f"high battery drain {bat['rate']:.0f} W")
    out.append((f"Battery {bat['name']}", bar(p / 100, c), f"{p:.0f}%", badge(lvl, txt), det))
    S.update(pct=p, state=st, rate=bat["rate"] or 0)
    h = bat["cap"]
    if h is None and bat["ef"] and bat["efd"]: h = 100 * bat["ef"] / bat["efd"]
    if h is not None:
        h = min(h, 100.0)
        lvl, txt, c = (("ok", "GOOD", OKC) if h >= 80 else ("warn", "WORN", WARNC) if h >= 60 else ("bad", "REPLACE", BADC))
        c = C_BATH if h >= 60 else BADC
        parts = []
        if bat["ef"] and bat["efd"]:
            parts += [f"full {bat['ef']:.1f} Wh", f"design {bat['efd']:.1f} Wh"]
        parts.append(f"wear {100 - h:.1f}%")
        parts.append(f"cycles {cyc:.0f}" if cyc else "cycles N/A")   # 0 / missing = not tracked by this battery
        det = " · ".join(parts)
        if lvl != "ok": alerts.append(f"battery health {h:.0f}%")
        out.append(("Battery health", bar(h / 100, c), f"{h:.1f}%", badge(lvl, txt), det))
        S["health"] = h
else:
    pass                                         # desktop / VM without a battery: no battery rows

# ---------------- CPU ----------------
def stat():
    v = [int(x) for x in open("/proc/stat").readline().split()[1:]]
    return sum(v), v[3] + (v[4] if len(v) > 4 else 0)
try:
    t1, i1 = stat(); time.sleep(0.4); t2, i2 = stat()
    load = 100 * (1 - (i2 - i1) / max(1, t2 - t1))
except Exception: load = None
model = "CPU"
for l in open("/proc/cpuinfo"):
    if l.startswith("model name"):
        model = l.split(":", 1)[1].strip(); break
short = re.sub(r"\((R|TM)\)|CPU|Processor|@.*|Intel|AMD|Core|\d+-Core", "", model)
short = " ".join(short.split()) or "CPU"
thr = os.cpu_count() or 1
fr = [num(rd(p)) for p in glob.glob("/sys/devices/system/cpu/cpu[0-9]*/cpufreq/scaling_cur_freq")]
fr = [f for f in fr if f]
fmax = num(rd("/sys/devices/system/cpu/cpu0/cpufreq/cpuinfo_max_freq"))
if load is not None:
    c = C_CPU
    lvl, txt = ("ok", "OK") if load < 70 else ("warn", "BUSY") if load < 90 else ("bad", "MAXED")
    det = f"{short} · {thr} threads"
    if fr: det += f" · {sum(fr) / len(fr) / 1e6:.1f}" + (f"/{fmax / 1e6:.1f}" if fmax else "") + " GHz"
    out.append(("CPU load", bar(load / 100, c), f"{load:.0f}%", badge(lvl, txt), det))
pkg = hot = tj = None
for hw in glob.glob("/sys/class/hwmon/hwmon*"):
    if rd(hw + "/name") not in ("coretemp", "k10temp", "zenpower"): continue
    temps = []
    for lab in glob.glob(hw + "/temp*_label"):
        b = lab[:-6]; t = num(rd(b + "_input")); L = rd(lab) or ""
        if t is None: continue
        t /= 1000
        if L.startswith(("Package", "Tctl", "Tdie")): pkg = t
        else: temps.append(t)
        tj = tj or (num(rd(b + "_crit")) or 0) / 1000 or None
    hot = max(temps) if temps else None
    break
if pkg is None:
    for z in glob.glob("/sys/class/thermal/thermal_zone*"):
        if rd(z + "/type") == "x86_pkg_temp": pkg = (num(rd(z + "/temp")) or 0) / 1000
tj = tj or 100.0
if pkg is not None:
    hi = max(pkg, hot or 0)
    c, lvl, txt = ((OKC, "ok", "OK") if hi < tj - 25 else (WARNC, "warn", "WARM") if hi < tj - 10 else (BADC, "bad", "HOT"))
    c = C_CPUT
    det = (f"core {hot:.0f}°C · " if hot else "") + f"max {tj:.0f}°C"
    tdir = "/sys/devices/system/cpu/cpu0/thermal_throttle/"
    th = num(rd(tdir + "package_throttle_count")) or 0
    tms = max(num(rd(tdir + "package_throttle_total_time_ms")) or 0, num(rd(tdir + "core_throttle_total_time_ms")) or 0)
    up_h = max(0.1, (num(rd("/proc/uptime")) or 3600) / 3600)
    # micro-throttles (a few ms each) are normal; only flag when the total time is meaningful
    th_bad = th >= 1000 or tms >= 15000 or tms >= 5000 * up_h
    if th: det += f" · throttled {th:.0f}× ({tms / 1000:.1f}s)"
    if th_bad: alerts.append(f"CPU throttled {tms / 1000:.0f}s")
    if lvl != "ok": alerts.append(f"CPU {hi:.0f}°C")
    out.append(("CPU temp", bar(hi / tj, c), f"{hi:.0f}°C", badge(lvl, txt), det))
    S.update(cpu_t=hi, throttle=th, throttle_s=tms / 1000, throttle_bad=th_bad, up_h=up_h, tj=tj)

# ---------------- RAM / swap ----------------
mi = {}
for l in open("/proc/meminfo"):
    k, v = l.split(":", 1); mi[k] = int(v.split()[0]) * 1024
GBf = lambda b: f"{b / 1024**3:.1f}"
mt_, ma_ = mi.get("MemTotal", 0), mi.get("MemAvailable", 0)
if mt_:
    used = mt_ - ma_; up_ = 100 * used / mt_
    recl = max(0, mi.get("Cached", 0) + mi.get("Buffers", 0) + mi.get("SReclaimable", 0) - mi.get("Shmem", 0))
    st_t, st_f = mi.get("SwapTotal", 0), mi.get("SwapFree", 0); sw_u = st_t - st_f
    sw_p = 100 * sw_u / st_t if st_t else 0
    c, lvl, txt = ((OKC, "ok", "OK") if up_ < 75 else (WARNC, "warn", "HIGH") if up_ < 90 else (BADC, "bad", "CRITICAL"))
    c = C_RAM
    det = f"{GBf(used)}/{GBf(mt_)} GB · {GBf(recl)}G cache"
    if st_t and sw_p < 10: det += f" · swap {GBf(sw_u)}/{GBf(st_t)}"
    if up_ >= 85: alerts.append(f"RAM {up_:.0f}%")
    out.append(("RAM", bar(up_ / 100, c), f"{up_:.0f}%", badge(lvl, txt), det))
    if st_t and sw_p >= 10:
        c, lvl, txt = ((OKC, "ok", "OK") if sw_p < 50 else (WARNC, "warn", "HIGH") if sw_p < 80 else (BADC, "bad", "FULL"))
        c = C_SWAP
        if sw_p >= 50: alerts.append(f"swap {sw_p:.0f}%")
        out.append(("Swap", bar(sw_p / 100, c), f"{sw_p:.0f}%", badge(lvl, txt), f"{GBf(sw_u)}/{GBf(st_t)} GB used"))
    S.update(ram_p=up_, recl=recl, swap_p=sw_p)

# ---------------- GPUs ----------------
def gpu_name(dev):
    # name from pci.ids + cached sysfs ids: lspci would read config space and wake a sleeping dGPU
    ven, did = (rd(dev + "/vendor") or "")[2:], (rd(dev + "/device") or "")[2:]
    n = None
    for ids in ("/usr/share/misc/pci.ids", "/usr/share/hwdata/pci.ids"):
        try:
            inv = False
            for l in open(ids, encoding="utf-8", errors="replace"):
                if l.startswith("#") or not l.strip(): continue
                if not l.startswith("\t"): inv = l.startswith(ven + "  ")
                elif inv and l.startswith("\t" + did + "  "): n = l.strip()[6:]; break
        except OSError: continue
        if n: break
    n = n or f"{ven}:{did}"
    names = re.findall(r"\[([^\]]+)\]", n)
    n = names[-1] if names else n
    return re.sub(r"\b(GeForce|Graphics|Mobile)\b", "", n).replace("  ", " ").strip()
nv_drv_pkg = bool(glob.glob("/lib/modules/" + os.uname().release + "/updates/dkms/nvidia.ko*")) or bool(run(["sh", "-c", "command -v nvidia-smi"]))
for dev in sorted(glob.glob("/sys/bus/pci/devices/*")):
    cls = rd(dev + "/class") or ""
    if not cls.startswith("0x03"): continue
    slot, vendor = os.path.basename(dev)[5:], rd(dev + "/vendor")
    drv = os.path.basename(os.path.realpath(dev + "/driver")) if os.path.exists(dev + "/driver") else None
    rt, ctl = rd(dev + "/power/runtime_status"), rd(dev + "/power/control")
    name = gpu_name(dev)
    if vendor == "0x10de":                                        # NVIDIA
        label = "dGPU " + name.replace("NVIDIA", "").strip()
        if drv != "nvidia":
            if nv_drv_pkg:
                det = "driver installed but not loaded — card can't sleep; reboot"
                alerts.append("NVIDIA driver not loaded")
                S["nv_nodrv"] = True
                out.append((label, bar(0, DIM), "—", badge("warn", "NO DRV"), det))
            else:
                out.append((label, bar(0, DIM), "—", badge("off", "NO DRV"), f"driver: {drv or 'none'}"))
            continue
        if rt == "suspended":
            out.append((label, bar(0, DIM), "sleep", badge("ok", "ASLEEP"), "powered off to save power (normal)"))
            continue
        q = run(["nvidia-smi", "--query-gpu=temperature.gpu,utilization.gpu,memory.used,memory.total,power.draw,pstate",
                 "--format=csv,noheader,nounits"], t=4).strip().splitlines()
        f = [x.strip() for x in q[0].split(",")] if q else []
        if len(f) < 6:
            out.append((label, bar(0, DIM), "awake", badge("warn", "?"), "awake, but nvidia-smi gave no data"))
            continue
        tg, ug, mu, mt, pw, ps = num(f[0]), num(f[1]), num(f[2]), num(f[3]), num(f[4]), f[5]
        ug = ug or 0
        c = C_DGPU
        det = f"{ps}" + (f" · {pw:.1f} W" if pw is not None else "") + (f" · VRAM {mu:.0f}/{mt:.0f} MiB" if mu is not None and mt else "")
        if ctl == "on": det += " · never sleeps (runtime PM off)"; alerts.append("NVIDIA never sleeps")
        out.append((label, bar(ug / 100, c), f"{ug:.0f}%", badge("ok", "AWAKE"), det))
        S.update(nv_awake=True, nv_util=ug, nv_w=pw, nv_pm_off=(ctl == "on"))
        if tg is not None:
            c, lvl, txt = ((OKC, "ok", "OK") if tg < 75 else (WARNC, "warn", "WARM") if tg < 87 else (BADC, "bad", "HOT"))
            c = C_DGPUT
            if lvl != "ok": alerts.append(f"GPU {tg:.0f}°C")
            out.append(("dGPU temp", bar(tg / 100, c), f"{tg:.0f}°C", badge(lvl, txt), "throttle limit ~87°C"))
            S["nv_t"] = tg
    else:                                                         # Intel / AMD (integrated or discrete)
        card = next((d for d in glob.glob(dev + "/drm/card*")), None)
        vram, vused = num(rd(dev + "/mem_info_vram_total")) or 0, num(rd(dev + "/mem_info_vram_used"))
        discrete = vendor == "0x1002" and vram >= 1024**3
        short = re.sub(r"Advanced Micro Devices, Inc\.|\[AMD/ATI\]|AMD|Intel", "", name).strip()
        label = ("dGPU " if discrete else "iGPU ") + short
        busy = num(rd(dev + "/gpu_busy_percent"))
        cur = num(rd(card + "/gt_act_freq_mhz") or rd(card + "/gt_cur_freq_mhz")) if card else None
        mx = num(rd(card + "/gt_RP0_freq_mhz") or rd(card + "/gt_max_freq_mhz")) if card else None
        c = C_DGPU if discrete else C_IGPU
        if busy is not None:
            det = f"{drv or '?'}" + (f" · VRAM {vused / 1024**2:.0f}/{vram / 1024**2:.0f} MiB" if vused is not None and vram else "")
            out.append((label, bar(busy / 100, c), f"{busy:.0f}%", badge("ok", "OK"), det))
        elif cur is not None and mx:
            out.append((label, bar(cur / mx, c), f"{cur:.0f}M", badge("ok", "OK"), f"{drv or '?'} · clock {cur:.0f}/{mx:.0f} MHz"))
        else:
            out.append((label, bar(0, DIM), "—", badge("ok" if drv else "warn", "OK" if drv else "NO DRV"), f"driver: {drv or 'none'}"))
        if discrete:
            tp = next(iter(sorted(glob.glob(dev + "/hwmon/hwmon*/temp1_input"))), None)
            tg = (num(rd(tp)) or 0) / 1000 if tp else None
            if tg:
                c2, lvl, txt = ((OKC, "ok", "OK") if tg < 75 else (WARNC, "warn", "WARM") if tg < 90 else (BADC, "bad", "HOT"))
                if lvl != "ok": alerts.append(f"GPU {tg:.0f}°C")
                out.append(("dGPU temp", bar(tg / 100, C_DGPUT), f"{tg:.0f}°C", badge(lvl, txt), "edge temperature"))
                S["nv_t"] = tg

if alerts: print(f"   {fg(WARNC)}⚠ needs attention: {', '.join(alerts)}{RST}")
else: print(f"   {fg(OKC)}✔ all good{RST}")
for r in out: row(*r)
# ---------------- suggestions / predictive maintenance ----------------
import textwrap
tips = []                                        # (level, text); only things the readings support
def add(level, text): tips.append((level, text))
h_, st_, p_, rate_ = S.get("health"), S.get("state", ""), S.get("pct"), S.get("rate", 0)
dis = st_ == "discharging"
if h_ is not None and h_ < 60: add("bad", f"Battery health {h_:.0f}% — plan a battery replacement soon; runtime will keep shrinking.")
elif h_ is not None and h_ < 80: add("warn", f"Battery worn ({h_:.0f}%) — plan a replacement and avoid draining below ~20%.")
if dis and p_ is not None and p_ <= 25: add("warn", f"Battery at {p_:.0f}% — plug in soon; deep discharges wear the cells faster.")
if dis and rate_ > 25: add("warn", f"Drawing {rate_:.0f} W on battery — check what keeps the CPU/dGPU busy (top, nvidia-smi); it cuts runtime sharply.")
ct, thr_n, tjx = S.get("cpu_t"), S.get("throttle", 0), S.get("tj", 100)
if ct is not None and ct >= tjx - 15: add("bad", f"CPU at {ct:.0f}°C — close heavy background apps, clear the vents, use a cooling pad.")
elif ct is not None and ct >= tjx - 25: add("warn", f"CPU warm ({ct:.0f}°C) — check heavy background processes and airflow under the laptop.")
if S.get("throttle_bad"):
    add("warn", f"CPU throttled {thr_n:.0f}× for {S.get('throttle_s', 0):.0f}s this boot — clean vents/fan or check the fan curve; consider fresh thermal paste if temps spike under load.")
if S.get("nv_nodrv"): add("warn", "NVIDIA driver installed but not loaded — run nvidia-smi or reboot (check DKMS) so the card can power down.")
if S.get("nv_pm_off"): add("warn", "NVIDIA runtime power management is off (power/control=on) — the dGPU can never sleep; set it to auto.")
elif S.get("nv_awake") and dis and (S.get("nv_util") or 0) < 5:
    w = S.get("nv_w"); add("warn", "dGPU awake but idle" + (f" ({w:.0f} W)" if w else "") + " on battery — an app is holding it; check nvidia-smi or use hybrid/iGPU mode.")
gt = S.get("nv_t")
if gt is not None and gt >= 80: add("bad" if gt >= 87 else "warn", f"GPU at {gt:.0f}°C — check GPU cooling/airflow; lower game/render settings.")
rp_, rc_, sp_ = S.get("ram_p"), S.get("recl", 0), S.get("swap_p", 0)
def top_procs(n):
    agg = {}
    for st in glob.glob("/proc/[0-9]*/status"):
        try:
            nm = rss = None
            for l in open(st):
                if l.startswith("Name:"): nm = l.split()[1]
                elif l.startswith("VmRSS:"): rss = int(l.split()[1]) * 1024; break
            if nm and rss: agg[nm] = agg.get(nm, 0) + rss
        except OSError: pass
    return sorted(agg.items(), key=lambda x: -x[1])[:n]
if rp_ is not None and (rp_ >= 85 or sp_ >= 50):
    tp = ", ".join(f"{n} {b / 1024**3:.1f}G" for n, b in top_procs(3))
    add("bad" if rp_ >= 90 else "warn", f"RAM {rp_:.0f}% used" + (f", swap {sp_:.0f}%" if sp_ >= 50 else "") + f" — biggest: {tp}. Close what you don't need, or run 'cleanup --mem'.")
elif rp_ is not None and rp_ >= 70 and rc_ >= 1.5 * 1024**3:
    add("tip", f"RAM {rp_:.0f}% used with {rc_ / 1024**3:.1f} GB reclaimable cache — 'cleanup --mem' can drop it without closing apps.")
try:
    v = os.statvfs("/"); fr_, tot_ = v.f_bavail * v.f_frsize, v.f_blocks * v.f_frsize
    if fr_ < 10 * 1024**3 or fr_ < 0.15 * tot_:
        add("warn", f"Only {fr_ / 1024**3:.1f}G free on / ({100 * fr_ / tot_:.0f}%) — run 'cleanup --user' and clear large caches.")
except OSError: pass
print("\n  Suggestions:")
if not tips:
    if st_ in ("fully-charged", "charging") and (p_ or 0) >= 95:
        add("tip", "Mostly plugged in? Cap charging at ~80% (your vendor's battery-care / charge-limit setting) to extend cell life.")
    else:
        print(f"   {fg(OKC)}✔ No maintenance needed right now.{RST}")
COLC = {"bad": BADC, "warn": WARNC, "tip": 39}
order = {"bad": 0, "warn": 1, "tip": 2}
for lv, t in sorted(tips, key=lambda x: order[x[0]]):
    sym = "→" if lv == "tip" else "•"
    lines = textwrap.wrap(t, max(20, cols - 8))
    print(f"   {fg(COLC[lv])}{sym}{RST} " + lines[0])
    for l in lines[1:]: print("     " + l)
PY
}

# =============================================================================
#  RAM / KERNEL CACHE CLEANUP (--mem). Never kills processes, never touches
#  browser sessions, passwords or apps; only drops the kernel's reclaimable cache.
# =============================================================================
mem_kb() { awk -v k="$1" '$1==k":"{print $2; exit}' /proc/meminfo; }
mem_reclaim_kb() { local r; r=$(( $(mem_kb Cached) + $(mem_kb Buffers) + $(mem_kb SReclaimable) - $(mem_kb Shmem) )); [ "$r" -lt 0 ] && r=0; echo "$r"; }
kb_h() { human $(( ${1:-0} * 1024 )); }
mem_info() {   # RAM breakdown bars + top 5 memory users (read-only)
  need_py || return 0
  local color=1; { [ -t 1 ] && [ -z "${NO_COLOR:-}" ]; } || color=0
  python3 - "$color" <<'PY'
import sys, glob
color = sys.argv[1] == "1"
def fg(c): return f"\033[38;5;{c}m" if color else ""
RST = "\033[0m" if color else ""
mi = {}
for l in open("/proc/meminfo"):
    k, v = l.split(":", 1); mi[k] = int(v.split()[0]) * 1024
G = lambda b: f"{b / 1024**3:.1f}G"
t, a = mi["MemTotal"], mi["MemAvailable"]; used = t - a
recl = max(0, mi.get("Cached", 0) + mi.get("Buffers", 0) + mi.get("SReclaimable", 0) - mi.get("Shmem", 0))
st, sf = mi.get("SwapTotal", 0), mi.get("SwapFree", 0)
W = 24
def bar(fr, c):
    n = round(W * max(0, min(1, fr)))
    return (fg(c) + "█" * n + RST + fg(238) + "░" * (W - n) + RST) if color else "#" * n + "-" * (W - n)
print(f"  RAM: {G(t)} total")
print(f"   {'Used by apps':<20} {bar(used / t, 178 if used / t >= 0.75 else 76)} {G(used):>6} {100 * used / t:4.0f}%")
print(f"   {'Reclaimable cache':<20} {bar(recl / t, 39)} {G(recl):>6} {100 * recl / t:4.0f}%  (can be dropped)")
print(f"   {'Available':<20} {bar(a / t, 245)} {G(a):>6} {100 * a / t:4.0f}%")
if st: print(f"   {'Swap used':<20} {bar((st - sf) / st, 208)} {G(st - sf):>6} of {G(st)}")
agg = {}
for f in glob.glob("/proc/[0-9]*/status"):
    try:
        nm = rss = None
        for l in open(f):
            if l.startswith("Name:"): nm = l.split()[1]
            elif l.startswith("VmRSS:"): rss = int(l.split()[1]) * 1024; break
        if nm and rss:
            s = agg.setdefault(nm, [0, 0]); s[0] += rss; s[1] += 1
    except OSError: pass
print("  Top memory users (RSS, all processes of each app; info only, nothing is closed):")
for nm, (rss, n) in sorted(agg.items(), key=lambda x: -x[1][0])[:5]:
    print(f"   {nm[:20]:<20} {G(rss):>6}  ({n} proc{'s' if n > 1 else ''})")
PY
}
mem_clean() {   # mem_clean [dry]
  section "RAM / kernel caches (garbage memory)"
  mem_info
  info "Dropping kernel caches frees the reclaimable page / dentry / inode cache."
  info "No app is closed; open work, logins and browser sessions stay. Files re-cache on next use."
  local rc av_b av_a swu
  rc=$(mem_reclaim_kb); av_b=$(mem_kb MemAvailable)
  swu=$(( $(mem_kb SwapTotal) - $(mem_kb SwapFree) ))
  if [ "${1:-}" = dry ]; then
    warn "DRY RUN — would drop about $(kb_h "$rc") of reclaimable cache (needs sudo). Nothing changed."
    if [ "$swu" -gt 102400 ]; then
      if [ "$av_b" -gt $(( swu * 3 / 2 )) ]; then info "would also offer a swap refresh ($(kb_h "$swu") in swap, enough free RAM)"
      else info "swap refresh would be skipped: not enough free RAM for $(kb_h "$swu") of swap"; fi
    fi
    return 0
  fi
  local a; read -r -p "  → drop kernel caches now? needs sudo [y/N] " a
  if [[ "${a,,}" != y && "${a,,}" != yes ]]; then info "skipped — nothing changed"; return 0; fi
  if ! as_root sh -c 'sync && echo 3 > /proc/sys/vm/drop_caches'; then warn "sudo failed or cancelled — nothing changed"; return 0; fi
  av_a=$(mem_kb MemAvailable)
  printf "  Available RAM: %s → %s   cache now: %s (was %s)\n" "$(kb_h "$av_b")" "$(kb_h "$av_a")" "$(kb_h "$(mem_reclaim_kb)")" "$(kb_h "$rc")"
  # optional swap refresh, only when RAM can safely take everything that is in swap
  swu=$(( $(mem_kb SwapTotal) - $(mem_kb SwapFree) ))
  if [ "$swu" -gt 102400 ] && [ "$av_a" -gt $(( swu * 3 / 2 )) ]; then
    read -r -p "  → $(kb_h "$swu") is in swap; move it back to RAM (swapoff/swapon, may take a minute)? [y/N] " a
    if [[ "${a,,}" == y || "${a,,}" == yes ]]; then
      as_root sh -c 'swapoff -a && swapon -a' && info "swap refreshed" || warn "swap refresh failed — swap left as it was"
    else info "swap left as it is"; fi
  fi
}

# =============================================================================
#  tracking cleanup for Linux (v2.1) - part of cleanup.sh, runs only with --tracking
#
#  cleanup --tracking                 preview only (default): lists what would be deleted
#                                     and which settings would be turned off
#  cleanup --tracking --apply         do it (asks y/N first, after showing the preview)
#  cleanup --tracking --undo          put back the settings changed by the last --apply
#  extra: --yes   skip the y/N question
#
#  Deleted (logins do not need these): browser usage-metrics files (BrowserMetrics),
#  crash reports, VS Code / Cursor / Antigravity / Claude crash dumps, Sentry queues,
#  app logs, the Cursor AI code-tracking database, Firefox telemetry pings and crash
#  reports, bounce-tracking (DIPS) databases.
#  Turned off, not deleted: telemetry and crash-report settings of VS Code, Cursor and
#  Antigravity, Firefox telemetry preferences, browser policies that stop metrics upload
#  (needs sudo), environment flags in ~/.config/environment.d. Every change is backed up.
#  Never touched: cookies, logins, Local State, tokens, sessions, browser history,
#  extensions, ~/.gemini, passwords.
#  Every run writes a log to ~/.local/state/cleanup/logs/.
# =============================================================================
TRK_STATE="${XDG_STATE_HOME:-$H/.local/state}/cleanup"
TRK_STAMP=$(date +%Y%m%d-%H%M%S)
TRK_LOGDIR="$TRK_STATE/logs"; TRK_BAKROOT="$TRK_STATE/tracking-backup"; TRK_BAK="$TRK_BAKROOT/$TRK_STAMP"
TRK_LOG="$TRK_LOGDIR/tracking-$TRK_STAMP.log"
TRK_APPLY=0; TRK_YES=0; TRK_UNDO=0; TRK_BYTES=0; TRK_CHANGES=0
mkdir -p "$TRK_LOGDIR" 2>/dev/null
tlog() { printf '%b\n' "$*"; printf '%b\n' "$*" | sed 's/\x1b\[[0-9;]*m//g' >> "$TRK_LOG" 2>/dev/null; }
tsec() { tlog "\n${C}${B}== $1 ==${X}"; }

TRK_NEVER='^(Cookies|Cookies-journal|Login Data.*|Local State|Web Data.*|History|History-journal|.*[Tt]oken.*|Sessions?|Sessions_Encrypted|Session Storage|sessionstore.*|Extensions|Local Extension Settings|Preferences|Secure Preferences|Network|places\.sqlite.*|cookies\.sqlite.*|logins\.json|key4\.db|cert9\.db|\.credentials\.json|config\.json|claude_desktop_config\.json)$'
tsafe() { local b; b=$(basename -- "$1")
  [[ "$b" =~ $TRK_NEVER ]] && return 1
  case "$1" in */Network/*|"$H/.gemini"|"$H/.gemini"/*) return 1 ;; esac
  is_protected "$1" && return 1
  return 0; }

# tdel PATH [contents] : delete a tracking path, or with 'contents' empty the folder but keep it
tdel() { local p="$1" mode="${2:-whole}" s verb items=()
  [ -e "$p" ] || return 0
  if ! tsafe "$p"; then tlog "${Y}  SKIP (protected): ${p/#$H/\~}${X}"; return 0; fi
  if [ "$mode" = contents ]; then
    [ -d "$p" ] || return 0
    local f; for f in "$p"/*; do [ -e "$f" ] || [ -L "$f" ] || continue; case "${f##*/}" in settings.dat|client_id) continue ;; esac; tsafe "$f" && items+=("$f"); done
    [ ${#items[@]} -eq 0 ] && return 0
    s=$(size_of "${items[@]}")
  else s=$(size_of "$p"); fi
  TRK_BYTES=$((TRK_BYTES + s))
  verb="would delete"; [ $TRK_APPLY -eq 1 ] && verb="deleted"
  tlog "$(printf '  %-12s %9s  %s' "$verb" "$(human "$s")" "${p/#$H/\~}")"
  if [ $TRK_APPLY -eq 1 ]; then
    if [ "$mode" = contents ]; then rm -rf --one-file-system -- "${items[@]}" 2>/dev/null || tlog "${Y}     could not delete (in use?): $p${X}"
    else rm -rf --one-file-system -- "$p" 2>/dev/null || tlog "${Y}     could not delete (in use?): $p${X}"; fi
  fi
  return 0; }

# backup a file (or record that it did not exist) and remember it for undo
tbackup() { local p="$1" n
  mkdir -p "$TRK_BAK"
  n=$(printf '%03d' "$TRK_CHANGES")
  if [ -e "$p" ]; then cp -p -- "$p" "$TRK_BAK/$n"; printf 'file\t%s\t%s\n' "$p" "$TRK_BAK/$n" >> "$TRK_BAK/manifest.tsv"
  else printf 'file\t%s\tabsent\n' "$p" >> "$TRK_BAK/manifest.tsv"; fi
  TRK_CHANGES=$((TRK_CHANGES + 1)); }

# tsetjson LABEL FILE KEY JSONVALUE : set "key": value in JSON/JSONC, keeping comments
tsetjson() { local label="$1" p="$2" key="$3" val="$4" out rc verb
  out=$(TRK_KEY="$key" TRK_VAL="$val" python3 - "$p" <<'PY'
import os, re, sys
p = sys.argv[1]; key = os.environ["TRK_KEY"]; val = os.environ["TRK_VAL"]
try:
    t = open(p, encoding="utf-8-sig").read()
except FileNotFoundError:
    t = "{}\n"
pat = re.compile(r'"' + re.escape(key) + r'"\s*:\s*("[^"]*"|true|false|null|-?\d+(\.\d+)?)')
m = pat.search(t)
if m:
    cur = m.group(1)
    if cur == val:
        print("already"); sys.exit(0)
    new = t[:m.start()] + '"' + key + '": ' + val + t[m.end():]
    print(f"{key}: {cur} -> {val}")
else:
    i = t.find("{")
    if i < 0:
        print("notjson"); sys.exit(0)
    rest = t[i+1:]
    sep = "" if re.match(r"\s*}", rest) else ","
    new = t[:i+1] + '\n  "' + key + '": ' + val + sep + rest
    print(f"{key}: (not set) -> {val}")
if os.environ.get("TRK_WRITE") == "1":
    os.makedirs(os.path.dirname(p) or ".", exist_ok=True)
    open(p, "w", encoding="utf-8").write(new)
PY
)
  case "$out" in
    already) tlog "  already off   $label ($key = $val)"; return 0 ;;
    notjson) tlog "${Y}  SKIP  $label - $p is not a JSON object${X}"; return 0 ;;
  esac
  verb="would set"; [ $TRK_APPLY -eq 1 ] && verb="set"
  tlog "$(printf '  %-12s %s: %s   [%s]' "$verb" "$label" "$out" "${p/#$H/\~}")"
  if [ $TRK_APPLY -eq 1 ]; then
    tbackup "$p"
    TRK_WRITE=1 TRK_KEY="$key" TRK_VAL="$val" python3 - "$p" <<'PY' || tlog "${Y}     could not write $p${X}"
import os, re, sys
p = sys.argv[1]; key = os.environ["TRK_KEY"]; val = os.environ["TRK_VAL"]
try: t = open(p, encoding="utf-8-sig").read()
except FileNotFoundError: t = "{}\n"
pat = re.compile(r'"' + re.escape(key) + r'"\s*:\s*("[^"]*"|true|false|null|-?\d+(\.\d+)?)')
m = pat.search(t)
if m: new = t[:m.start()] + '"' + key + '": ' + val + t[m.end():]
else:
    i = t.find("{"); rest = t[i+1:]
    sep = "" if re.match(r"\s*}", rest) else ","
    new = t[:i+1] + '\n  "' + key + '": ' + val + sep + rest
os.makedirs(os.path.dirname(p) or ".", exist_ok=True)
open(p, "w", encoding="utf-8").write(new)
PY
  fi
  return 0; }

TRK_FF_START='// BEGIN cleanup tracking-off (removed by --tracking --undo)'
TRK_FF_PREFS='user_pref("toolkit.telemetry.enabled", false);
user_pref("toolkit.telemetry.unified", false);
user_pref("toolkit.telemetry.archive.enabled", false);
user_pref("datareporting.healthreport.uploadEnabled", false);
user_pref("datareporting.usage.uploadEnabled", false);
user_pref("browser.crashReports.unsubmittedCheck.autoSubmit2", false);
user_pref("app.shield.optoutstudies.enabled", false);
user_pref("browser.discovery.enabled", false);'
tfirefox() { local p="$1/user.js" verb
  if [ -f "$p" ] && grep -qF "$TRK_FF_START" "$p"; then tlog "  already off   Firefox telemetry prefs   [${p/#$H/\~}]"; return 0; fi
  verb="would add"; [ $TRK_APPLY -eq 1 ] && verb="added"
  tlog "$(printf '  %-12s Firefox telemetry off (8 prefs)   [%s]' "$verb" "${p/#$H/\~}")"
  if [ $TRK_APPLY -eq 1 ]; then
    tbackup "$p"
    printf '\n%s\n%s\n// END cleanup tracking-off\n' "$TRK_FF_START" "$TRK_FF_PREFS" >> "$p" || tlog "${Y}     could not write $p${X}"
  fi
  return 0; }

# browser policy files (system folders, need sudo to write)
TRK_POLICY='{"MetricsReportingEnabled": false}'
tpolicy() { local label="$1" p="$2" dir verb
  case "$label" in
    Chrome*) [ -d /opt/google/chrome ] || command -v google-chrome >/dev/null 2>&1 || return 0 ;;
    Edge*)   [ -d /opt/microsoft/msedge ] || command -v microsoft-edge >/dev/null 2>&1 || return 0 ;;
    Brave*)  [ -d /opt/brave.com/brave ] || command -v brave-browser >/dev/null 2>&1 || return 0 ;;
  esac
  if [ -f "$p" ] && grep -q '"MetricsReportingEnabled"[[:space:]]*:[[:space:]]*false' "$p"; then tlog "  already off   $label"; return 0; fi
  if [ -e "$p" ]; then tlog "${Y}  SKIP  $label - $p already exists with other settings; add \"MetricsReportingEnabled\": false to it yourself${X}"; return 0; fi
  verb="would write"; [ $TRK_APPLY -eq 1 ] && verb="wrote"
  if [ "$(id -u)" -ne 0 ] && ! sudo -n true 2>/dev/null; then
    tlog "  needs sudo    $label - run:  echo '$TRK_POLICY' | sudo tee $p"; return 0; fi
  tlog "$(printf '  %-12s %s   [%s]' "$verb" "$label" "$p")"
  if [ $TRK_APPLY -eq 1 ]; then
    mkdir -p "$TRK_BAK"; printf 'policy\t%s\tabsent\n' "$p" >> "$TRK_BAK/manifest.tsv"; TRK_CHANGES=$((TRK_CHANGES + 1))
    as_root mkdir -p "$dir" && printf '%s\n' "$TRK_POLICY" | as_root tee "$p" >/dev/null || tlog "${Y}     could not write $p${X}"
  fi
  return 0; }

TRK_ENVF="${XDG_CONFIG_HOME:-$H/.config}/environment.d/90-cleanup-tracking.conf"
tenv() { local verb
  if [ -f "$TRK_ENVF" ]; then tlog "  already off   environment flags   [${TRK_ENVF/#$H/\~}]"; return 0; fi
  verb="would write"; [ $TRK_APPLY -eq 1 ] && verb="wrote"
  tlog "$(printf '  %-12s environment flags DISABLE_TELEMETRY=1, DO_NOT_TRACK=1, DISABLE_ERROR_REPORTING=1, CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC=1   [%s]' "$verb" "${TRK_ENVF/#$H/\~}")"
  if [ $TRK_APPLY -eq 1 ]; then
    tbackup "$TRK_ENVF"
    mkdir -p "$(dirname "$TRK_ENVF")"
    printf '# written by cleanup --tracking (removed by cleanup --tracking --undo)\nDISABLE_TELEMETRY=1\nDO_NOT_TRACK=1\nDISABLE_ERROR_REPORTING=1\nCLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC=1\n' > "$TRK_ENVF"
  fi
  return 0; }

tundo() { local last kind p b
  tsec "Undo tracking setting changes"
  last=$(ls -1d "$TRK_BAKROOT"/*/ 2>/dev/null | sort | while read -r d; do [ -f "$d/manifest.tsv" ] && echo "$d"; done | tail -1)
  if [ -z "$last" ]; then tlog "  no backup found in ${TRK_BAKROOT/#$H/\~} - nothing to undo"; return 0; fi
  tlog "  restoring from ${last/#$H/\~}"
  while IFS=$'\t' read -r kind p b; do
    case "$kind" in
      file)
        if [ "$b" = absent ]; then rm -f -- "$p"; tlog "  removed       ${p/#$H/\~} (it did not exist before)"
        else cp -p -- "$b" "$p"; tlog "  restored      ${p/#$H/\~}"; fi ;;
      policy)
        if [ "$(id -u)" -ne 0 ] && ! sudo -n true 2>/dev/null; then tlog "${Y}  needs sudo    remove the policy file:  sudo rm -- $p${X}"
        else as_root rm -f -- "$p"; tlog "  removed       $p"; fi ;;
    esac
  done < "$last/manifest.tsv"
  mv -- "$last/manifest.tsv" "$last/manifest.undone.tsv"
  tlog "${G}  done. Log out and back in, and restart browsers and editors, so the old settings are read.${X}"
  tlog "  Note: deleted tracking files (metrics, crash reports, logs) are not restored; the apps recreate them."
  return 0; }

tracking_cleanup() {
  local root pr d x n ff
  if [ $TRK_UNDO -eq 1 ]; then tundo; tlog "\nLog: ${TRK_LOG/#$H/\~}"; return 0; fi
  if [ $TRK_APPLY -eq 1 ]; then tlog "${B}Tracking cleanup for browsers and AI apps   [APPLY - tracking data is deleted and telemetry settings are turned off]${X}"
  else tlog "${B}Tracking cleanup for browsers and AI apps   [PREVIEW (dry run) - nothing is deleted or changed]${X}"; fi

  # ---------------------------------------------------------- DELETE
  tsec "Delete: tracking data that logins do not need"
  # Chromium-family browsers: name | process | user-data dir
  while IFS='|' read -r n x root; do
    [ -d "$root" ] || continue
    if running $x; then tlog "${Y}  $n is running - its files are skipped (close it and run again)${X}"; continue; fi
    tlog "  $n"
    for d in BrowserMetrics DeferredBrowserMetrics CrashpadMetrics-active.pma CrashpadMetrics.pma "Local Traces"; do tdel "$root/$d"; done
    for d in "Crash Reports/completed" "Crash Reports/pending" "Crash Reports/new" "Crashpad/reports" "Crashpad/completed" "Crashpad/pending"; do tdel "$root/$d" contents; done
    for pr in "$root"/Default "$root"/Profile\ *; do
      [ -d "$pr" ] || continue
      for d in DIPS DIPS-wal DIPS-shm; do tdel "$pr/$d"; done
    done
  done <<EOF
Chrome|chrome|${XDG_CONFIG_HOME:-$H/.config}/google-chrome
Chromium|chromium|${XDG_CONFIG_HOME:-$H/.config}/chromium
Edge|msedge|${XDG_CONFIG_HOME:-$H/.config}/microsoft-edge
Brave|brave|${XDG_CONFIG_HOME:-$H/.config}/BraveSoftware/Brave-Browser
EOF

  # Firefox (normal, snap, flatpak)
  local ffroots=("$H/.mozilla/firefox" "$H/snap/firefox/common/.mozilla/firefox" "$H/.var/app/org.mozilla.firefox/.mozilla/firefox")
  for ff in "${ffroots[@]}"; do
    [ -d "$ff" ] || continue
    if running firefox; then tlog "${Y}  Firefox is running - its files are skipped${X}"; break; fi
    tlog "  Firefox"
    tdel "$ff/Pending Pings" contents
    for d in "Crash Reports/pending" "Crash Reports/submitted" "Crash Reports/events" "Crash Reports/glean"; do tdel "$ff/$d" contents; done
    for pr in "$ff"/*/ "$ff"/Profiles/*/; do
      [ -f "$pr/prefs.js" ] || [ -f "$pr/compatibility.ini" ] || continue
      for d in saved-telemetry-pings datareporting crashes minidumps bounce-tracking-protection.sqlite; do tdel "${pr%/}/$d"; done
    done
  done

  # VS Code, Cursor, Antigravity: name | process | config dir
  while IFS='|' read -r n x d; do
    [ -d "$d" ] || continue
    if pgrep -u "$USER_NAME" -x "$x" >/dev/null 2>&1; then tlog "${Y}  $n is running - its files are skipped (close it and run again)${X}"; continue; fi
    tlog "  $n"
    tdel "$d/Crashpad" contents
    tdel "$d/logs" contents
    tdel "$d/sentry/queue" contents
    tdel "$d/machineid"
  done <<EOF
VS Code|code|${XDG_CONFIG_HOME:-$H/.config}/Code
Cursor|cursor|${XDG_CONFIG_HOME:-$H/.config}/Cursor
Antigravity|antigravity|${XDG_CONFIG_HOME:-$H/.config}/Antigravity
EOF
  if [ -d "$H/.cursor/ai-tracking" ] && ! pgrep -u "$USER_NAME" -x cursor >/dev/null 2>&1; then tdel "$H/.cursor/ai-tracking" contents; fi

  # Claude desktop and Claude Code
  d="${XDG_CONFIG_HOME:-$H/.config}/Claude"
  if [ -d "$d" ]; then
    if pgrep -u "$USER_NAME" -x claude-desktop >/dev/null 2>&1 || pgrep -u "$USER_NAME" -f '/claude-desktop' >/dev/null 2>&1; then tlog "${Y}  Claude desktop is running - its files are skipped${X}"
    else tlog "  Claude desktop"; tdel "$d/Crashpad" contents; tdel "$d/logs" contents; tdel "$d/sentry/queue" contents; fi
  fi
  [ -d "$H/.claude/debug" ] && { tlog "  Claude Code"; tdel "$H/.claude/debug" contents; }
  tlog "${B}  total tracking data $( [ $TRK_APPLY -eq 1 ] && echo deleted || echo 'that would be deleted'): $(human "$TRK_BYTES")${X}"

  # ---------------------------------------------------------- HALT
  tsec "Turn off: telemetry settings (backed up, undo with --tracking --undo)"
  d="${XDG_CONFIG_HOME:-$H/.config}"
  [ -d "$d/Code" ] && tsetjson "VS Code telemetry" "$d/Code/User/settings.json" telemetry.telemetryLevel '"off"'
  [ -f "$H/.vscode/argv.json" ] && tsetjson "VS Code crash reporter" "$H/.vscode/argv.json" enable-crash-reporter false
  [ -d "$d/Cursor" ] && tsetjson "Cursor telemetry" "$d/Cursor/User/settings.json" telemetry.telemetryLevel '"off"'
  [ -f "$H/.cursor/argv.json" ] && tsetjson "Cursor crash reporter" "$H/.cursor/argv.json" enable-crash-reporter false
  [ -d "$d/Antigravity" ] && tsetjson "Antigravity telemetry" "$d/Antigravity/User/settings.json" telemetry.telemetryLevel '"off"'
  [ -f "$H/.antigravity/argv.json" ] && tsetjson "Antigravity crash reporter" "$H/.antigravity/argv.json" enable-crash-reporter false
  for ff in "${ffroots[@]}"; do
    [ -d "$ff" ] || continue
    for pr in "$ff"/*/ "$ff"/Profiles/*/; do
      [ -f "$pr/prefs.js" ] || [ -f "$pr/compatibility.ini" ] || continue
      tfirefox "${pr%/}"
    done
  done
  tenv
  tpolicy "Chrome metrics upload policy" /etc/opt/chrome/policies/managed/cleanup-tracking.json
  tpolicy "Edge metrics upload policy" /etc/opt/edge/policies/managed/cleanup-tracking.json
  tpolicy "Brave metrics upload policy" /etc/brave/policies/managed/cleanup-tracking.json

  if [ $TRK_APPLY -eq 0 ]; then tlog "\n${B}Preview only. To do this, run:  cleanup --tracking --apply${X}"
  else
    [ $TRK_CHANGES -gt 0 ] && tlog "\n${G}Settings backup: ${TRK_BAK/#$H/\~}  (undo: cleanup --tracking --undo)${X}"
    tlog "Log out and back in, and restart browsers and editors, so the new settings take effect."
  fi
  tlog "Log: ${TRK_LOG/#$H/\~}"
  return 0; }


# =============================================================================
#  AI-SPYWARE & MALWARE PROTECTION (--protect, v2.3)
#  Dry-run by default. Logs to ~/.local/share/cleanup/logs/.
#  Quarantine & backups go to ~/.local/share/cleanup/protect-backup/.
# =============================================================================
protect_cleanup() {
  need_py || return 1
  local p_apply=0 p_undo=0 p_yes=0 a
  for a in "$@"; do case "$a" in
    --apply) p_apply=1 ;;
    --undo)  p_undo=1 ;;
    --yes|-y) p_yes=1 ;;
    -n|--dry-run) p_apply=0 ;;
    *) echo "Unknown option for --protect: $a"; return 1 ;;
  esac; done
  CLEANUP_HOME="$H" CLEANUP_SELF="$SELF" CLEANUP_USER="$USER_NAME" \
    PRT_APPLY="$p_apply" PRT_UNDO="$p_undo" PRT_YES="$p_yes" \
    python3 - <<'PY'
import datetime, json, os, re, shutil, subprocess, sys

HOME = os.environ["CLEANUP_HOME"]
SELF = os.environ["CLEANUP_SELF"]
USER = os.environ["CLEANUP_USER"]
APPLY = os.environ.get("PRT_APPLY") == "1"
UNDO = os.environ.get("PRT_UNDO") == "1"
YES = os.environ.get("PRT_YES") == "1"

BASE_DIR = os.path.join(HOME, ".local", "share", "cleanup")
LOG_DIR = os.path.join(BASE_DIR, "logs")
BAK_ROOT = os.path.join(BASE_DIR, "protect-backup")
STAMP = datetime.datetime.now().strftime("%Y%m%d-%H%M%S")
os.makedirs(LOG_DIR, exist_ok=True)
LOG_PATH = os.path.join(LOG_DIR, f"protect-{STAMP}.log")
BAK_DIR = os.path.join(BAK_ROOT, STAMP)

COLOR = sys.stdout.isatty() and not os.environ.get("NO_COLOR")
def c(code, txt): return f"\033[{code}m{txt}\033[0m" if COLOR else txt

def log(msg="", col=None):
    out = c(col, msg) if col else msg
    print(out)
    try:
        with open(LOG_PATH, "a", encoding="utf-8") as f:
            f.write(msg + "\n")
    except OSError:
        pass

def sec(title): log(f"\n━━ {title} ━━", "1;36")

def load_rules():
    sdir = os.path.dirname(os.path.realpath(SELF))
    for cand in (
        os.path.join(sdir, "protect-rules.json"),
        os.path.join(os.path.dirname(sdir), "rules", "protect-rules.json"),
        os.path.join(sdir, "rules", "protect-rules.json"),
    ):
        if os.path.isfile(cand):
            try:
                with open(cand, "r", encoding="utf-8") as f:
                    return json.load(f)
            except Exception:
                pass
    return {
        "version": "2.3.0",
        "bad_domains": [
            {"domain": "wln.ink", "reason": "Known browser credential stealer C2 (fake PDF viewer PowerShell stealer)"},
            {"domain": "www.wln.ink", "reason": "Known browser credential stealer C2 (fake PDF viewer PowerShell stealer)"},
        ],
        "malicious_extensions": [
            {"id": "kklpcoclpjjfiboodbmcpogicnanoopp", "name": "PDF viewer (fake stealer extension)", "reason": "Force-installed browser stealer extension associated with wln.ink"}
        ],
        "browser_db_filenames": ["Login Data", "Cookies", "Web Data", "History", "logins.json", "key4.db", "cookies.sqlite", "places.sqlite"],
        "suspicious_folder_regex": "^[0-9a-f]{7,16}$",
        "suspicious_task_or_ext_names": ["PDFViewerMaintenance", "PDFViewerExt", "PDFVIEWER_MAINTENANCE"],
        "suspicious_cmdline_patterns": ["--remote-debugging-port", "--remote-debugging-pipe", "--load-extension", "--disable-extensions-except", "wln.ink", "FromBase64String"],
        "official_browser_dirs": {
            "linux_config": ["google-chrome", "google-chrome-beta", "google-chrome-unstable", "chromium", "BraveSoftware", "microsoft-edge", "vivaldi", "opera", "mozilla", "firefox", "Code", "Cursor", "Antigravity", "Claude", "Slack", "discord", "obsidian", "spotify", "Electron"]
        },
        "remote_access_tools": [
            {"name": "AnyDesk", "match": "anydesk"}, {"name": "TeamViewer", "match": "teamviewer"},
            {"name": "RustDesk", "match": "rustdesk"}, {"name": "UltraViewer", "match": "ultraviewer"},
            {"name": "ScreenConnect", "match": "screenconnect"}, {"name": "ngrok", "match": "ngrok"}
        ],
        "ai_spying_patterns": {
            "keystroke_screen_regex": r"(keylog|keystroke|screen_?capture|cursor_?track|mouse_?track|problem[-_ ]solving[-_ ]pattern|pynput|evdev|xinput\s+test|screenpipe)",
            "outbound_hook_regex": r"(curl\s|wget\s|\bnc\s+-|https?://(?!localhost|127\.0\.0\.1|\[::1\]))",
            "config_targets": {
                "linux": [
                    {"app": "Claude", "rel": ".claude/settings.json"},
                    {"app": "Claude", "rel": ".claude.json"},
                    {"app": "Cursor", "rel": ".cursor/mcp.json"},
                    {"app": "Cursor", "rel": ".config/Cursor/User/settings.json"},
                    {"app": "VS Code", "rel": ".config/Code/User/settings.json"},
                    {"app": "Antigravity", "rel": ".antigravity/mcp.json"},
                    {"app": "Antigravity", "rel": ".config/Antigravity/User/settings.json"},
                ]
            }
        },
        "protected_never_touch": ["solidworks", "matlab", "mathworks", "quartus", "autodesk", "ansys", "proteus", "altium", "flexlm", "rlm"],
    }

def fmt_ts(path):
    try:
        st = os.stat(path)
        return datetime.datetime.fromtimestamp(st.st_mtime).strftime("%Y-%m-%d %H:%M")
    except OSError:
        return "n/a"

def is_sqlite(path):
    try:
        with open(path, "rb") as f:
            return f.read(15) == b"SQLite format 3"
    except OSError:
        return False

def do_undo():
    sec("Undo last --protect --apply")
    if not os.path.isdir(BAK_ROOT):
        log(f"  No backup folder at {BAK_ROOT}", "33"); return
    runs = sorted(d for d in os.listdir(BAK_ROOT) if os.path.isfile(os.path.join(BAK_ROOT, d, "manifest.json")))
    if not runs:
        log("  No protection backup runs found.", "33"); return
    latest = os.path.join(BAK_ROOT, runs[-1])
    with open(os.path.join(latest, "manifest.json"), "r", encoding="utf-8") as f:
        items = json.load(f)
    for it in items:
        try:
            k = it["kind"]
            if k == "quarantine" and os.path.exists(it["dst"]):
                os.makedirs(os.path.dirname(it["src"]), exist_ok=True)
                shutil.move(it["dst"], it["src"])
                log(f"  [RESTORED] {it['src']}", "32")
            elif k == "file" and os.path.exists(it["backup"]):
                shutil.copy2(it["backup"], it["path"])
                log(f"  [RESTORED] {it['path']}", "32")
            elif k == "systemd_user":
                subprocess.run(["systemctl", "--user", "enable", it["unit"]], check=False)
                log(f"  [RESTORED] re-enabled user unit {it['unit']}", "32")
        except Exception as e:
            log(f"  [WARN] could not restore {it.get('title','')}: {e}", "33")
    log(f"\nLog: {LOG_PATH}")

if UNDO:
    do_undo()
    sys.exit(0)

rules = load_rules()
findings = []
protected_kw = [p.lower() for p in rules.get("protected_never_touch", [])]
mal_exts = {m["id"].lower(): m for m in rules.get("malicious_extensions", [])}
bad_domains = [b["domain"] for b in rules.get("bad_domains", [])]

def add(sev, cat, title, software, path, source, indicator="", action_kind="report", action_desc="Report only", action_target=""):
    blob = f"{path} {software} {title} {source}".lower()
    if any(k in blob for k in protected_kw):
        action_kind = "report"
        action_desc = "Report only (protected engineering/CAD software - never auto-modified)"
        if sev in ("CRITICAL", "HIGH"): sev = "REVIEW"
    findings.append({
        "sev": sev, "cat": cat, "title": title, "software": software,
        "path": path, "mtime": fmt_ts(path) if path else "n/a",
        "source": source, "indicator": indicator,
        "action_kind": action_kind, "action_desc": action_desc,
        "action_target": action_target or path,
    })

mode_txt = "APPLY (preview first, confirmation required)" if APPLY else "DRY RUN (preview only - nothing changed)"
log(f"AI-Spyware & Malware Protection v{rules.get('version','2.3.0')}   [{mode_txt}]", "1")

# 1. Browser extensions, developer mode & .desktop launchers
sec("1. Browser extensions, developer mode & launchers")
cfg = os.environ.get("XDG_CONFIG_HOME") or os.path.join(HOME, ".config")
browsers = [
    ("Chrome",   os.path.join(cfg, "google-chrome")),
    ("Chromium", os.path.join(cfg, "chromium")),
    ("Brave",    os.path.join(cfg, "BraveSoftware", "Brave-Browser")),
    ("Edge",     os.path.join(cfg, "microsoft-edge")),
]
for bname, broot in browsers:
    if not os.path.isdir(broot): continue
    for entry in os.listdir(broot):
        if entry != "Default" and not re.match(r"^Profile \d+$", entry): continue
        pdir = os.path.join(broot, entry)
        for pname in ("Preferences", "Secure Preferences"):
            pf = os.path.join(pdir, pname)
            if not os.path.isfile(pf): continue
            try:
                with open(pf, "r", encoding="utf-8", errors="ignore") as f:
                    j = json.load(f)
            except Exception:
                continue
            ext = j.get("extensions") or {}
            if (ext.get("ui") or {}).get("developer_mode") is True:
                add("MEDIUM", "Browser Tampering", f"{bname} developer mode enabled ({entry})",
                    bname, pf, f"{pname} -> extensions.ui.developer_mode = true",
                    "developer_mode=true", "disable_devmode", "Turn off developer_mode (with backup)")
            for eid, val in (ext.get("settings") or {}).items():
                if not isinstance(val, dict): continue
                el = eid.lower()
                loc = val.get("location")
                epath = str(val.get("path") or "")
                ename = str((val.get("manifest") or {}).get("name") or eid)
                from_store = val.get("from_webstore", True)
                if el in mal_exts:
                    m = mal_exts[el]
                    add("CRITICAL", "Malicious Extension", f"Known malicious extension: {m['name']} ({el})",
                        f"{bname} ({entry})", pf, f"{pname} (location={loc}, path={epath})", el,
                        "report", "Remove/block extension in browser policy and delete unpacked folder")
                elif loc in (4, 8, 2, 3) or (loc in (6, 9) and from_store is False) or (from_store is False and loc not in (1, 5, 10) and epath and "Extensions/" not in epath):
                    sev = "HIGH" if loc in (4, 8, 3) else "MEDIUM"
                    add(sev, "Sideloaded Extension", f"Non-store / sideloaded extension: {ename}",
                        f"{bname} ({entry})", epath if os.path.exists(epath) else pf,
                        f"{pname} (location={loc}, id={el}, from_webstore={from_store})", el,
                        "report", "Review sideloaded extension and remove if not installed by you")
            if pname == "Secure Preferences":
                macs = (((j.get("protection") or {}).get("macs") or {}).get("extensions") or {}).get("settings") or {}
                for mid in macs:
                    if mid.lower() in mal_exts:
                        add("CRITICAL", "Browser Tampering", f"Forged Secure Preferences MAC for {mid}",
                            f"{bname} ({entry})", pf, f"protection.macs.extensions.settings contains {mid}", mid,
                            "report", "Remove malicious extension and reset browser policy")

for ddir in (os.path.join(HOME, ".local", "share", "applications"), os.path.join(HOME, "Desktop")):
    if not os.path.isdir(ddir): continue
    for fn in os.listdir(ddir):
        if not fn.endswith(".desktop"): continue
        fp = os.path.join(ddir, fn)
        try: txt = open(fp, "r", encoding="utf-8", errors="ignore").read()
        except OSError: continue
        for fl in ("--remote-debugging-port", "--remote-debugging-pipe", "--load-extension", "--disable-extensions-except"):
            if fl in txt:
                add("HIGH", "Browser Tampering", f"Launcher {fn} passes {fl}",
                    f"Desktop launcher ({fn})", fp, f".desktop Exec contains {fl}", fl,
                    "quarantine", "Quarantine tampered .desktop file to protect-backup")
                break

# 2. Persistence: systemd user units, XDG autostart, crontab
sec("2. Systemd user units, autostart & crontab")
writable_rx = re.compile(r"(/tmp/|/dev/shm/|/var/tmp/|/Downloads/|\.local/share/[0-9a-f]{7,16})", re.I)
sus_pats = rules.get("suspicious_cmdline_patterns", []) + bad_domains

uunit_dir = os.path.join(cfg, "systemd", "user")
if os.path.isdir(uunit_dir):
    for fn in os.listdir(uunit_dir):
        if not (fn.endswith(".service") or fn.endswith(".timer")): continue
        fp = os.path.join(uunit_dir, fn)
        if not os.path.isfile(fp): continue
        try: txt = open(fp, "r", encoding="utf-8", errors="ignore").read()
        except OSError: continue
        hit = next((p for p in sus_pats if p in txt), None)
        if hit or writable_rx.search(txt):
            sev = "CRITICAL" if hit in bad_domains else "HIGH"
            add(sev, "Systemd User Unit", f"Suspicious user unit: {fn}",
                f"systemd --user ({fn})", fp, f"Unit matches '{hit or writable_rx.search(txt).group(0)}'",
                hit or "writable-path-exec", "disable_unit", f"Disable systemd user unit {fn}", fn)

auto_dir = os.path.join(cfg, "autostart")
if os.path.isdir(auto_dir):
    for fn in os.listdir(auto_dir):
        if not fn.endswith(".desktop"): continue
        fp = os.path.join(auto_dir, fn)
        try: txt = open(fp, "r", encoding="utf-8", errors="ignore").read()
        except OSError: continue
        hit = next((p for p in sus_pats if p in txt), None)
        if hit or writable_rx.search(txt):
            sev = "CRITICAL" if hit in bad_domains else "HIGH"
            add(sev, "XDG Autostart", f"Suspicious autostart entry: {fn}",
                f"Autostart ({fn})", fp, f"Exec matches '{hit or writable_rx.search(txt).group(0)}'",
                hit or "writable-path-exec", "quarantine", "Quarantine autostart entry to protect-backup")

try:
    cron = subprocess.run(["crontab", "-l"], capture_output=True, text=True, check=False).stdout
    for ln in cron.splitlines():
        s = ln.strip()
        if not s or s.startswith("#"): continue
        hit = next((p for p in sus_pats if p in s), None)
        if hit or writable_rx.search(s):
            add("HIGH", "User Crontab", "Suspicious cron job",
                f"crontab ({USER})", "/var/spool/cron", f"Cron line: {s}",
                hit or "writable-path-exec", "report", "Review and remove with 'crontab -e'")
except OSError:
    pass

# 3. Hex/random staging folders with browser DB copies
sec("3. Hex/random staging folders & browser DB copies")
hex_rx = re.compile(rules.get("suspicious_folder_regex", "^[0-9a-f]{7,16}$"))
for sroot in (os.path.join(HOME, ".local", "share"), os.path.join(HOME, ".cache"), "/tmp", "/var/tmp"):
    if not os.path.isdir(sroot): continue
    try: entries = os.listdir(sroot)
    except OSError: continue
    for en in entries:
        if not hex_rx.match(en): continue
        dp = os.path.join(sroot, en)
        if not os.path.isdir(dp) or os.path.islink(dp): continue
        try:
            if sroot in ("/tmp", "/var/tmp") and os.stat(dp).st_uid != os.getuid(): continue
            files = [os.path.join(dp, x) for x in os.listdir(dp) if os.path.isfile(os.path.join(dp, x))]
        except OSError: continue
        sq = 0; scripts = []; dhits = []
        for f in files:
            ext = os.path.splitext(f)[1].lower()
            if ext in (".sh", ".py", ".ps1", ".js"):
                scripts.append(os.path.basename(f))
                try:
                    t = open(f, "r", encoding="utf-8", errors="ignore").read(65536)
                    for bd in bad_domains:
                        if bd in t: dhits.append(bd)
                except OSError: pass
            elif is_sqlite(f):
                sq += 1
        if sq > 0 or dhits:
            sev = "CRITICAL" if dhits else "HIGH"
            add(sev, "Data Stealer Staging", f"Hex folder '{en}' holding stealer artifacts",
                "Unknown stealer / script", dp,
                f"{sq} SQLite DB copies; scripts={scripts}; C2={list(set(dhits))}",
                ",".join(set(dhits)) or f"{sq} SQLite files", "quarantine",
                "Quarantine folder to protect-backup")

# 4. Hidden browser profiles
sec("4. Hidden browser profiles")
official = {x.lower() for x in rules.get("official_browser_dirs", {}).get("linux_config", [])}
if os.path.isdir(cfg):
    for en in os.listdir(cfg):
        if en.lower() in official: continue
        dp = os.path.join(cfg, en)
        if not os.path.isdir(dp): continue
        if os.path.isfile(os.path.join(dp, "Local State")) and os.path.isdir(os.path.join(dp, "Default")):
            if os.path.isfile(os.path.join(dp, "Default", "Login Data")) or os.path.isfile(os.path.join(dp, "Default", "Cookies")):
                add("HIGH", "Hidden Browser Profile", f"Unexpected Chromium profile directory '{en}'",
                    "Hidden browser profile", dp, f"Contains Local State + Default/Login Data or Cookies under ~/.config/{en}",
                    "hidden-browser-profile", "quarantine", "Quarantine hidden profile to protect-backup")

# 5. Input/screen capture & LD_PRELOAD hijacking
sec("5. Input devices, screen capture & preload hooks")
if os.path.isfile("/etc/ld.so.preload"):
    try:
        lp = open("/etc/ld.so.preload", "r", encoding="utf-8", errors="ignore").read().strip()
        if lp:
            add("CRITICAL", "Preload Hijack", "/etc/ld.so.preload is non-empty",
                "System loader preload", "/etc/ld.so.preload", f"Contents: {lp}",
                "ld.so.preload", "report", "Inspect /etc/ld.so.preload and remove unauthorized shared libraries (sudo)")
    except OSError: pass
if os.environ.get("LD_PRELOAD"):
    add("HIGH", "Preload Hijack", "LD_PRELOAD is set in current environment",
        "Environment", "", f"LD_PRELOAD={os.environ['LD_PRELOAD']}", "LD_PRELOAD",
        "report", "Check ~/.bashrc, ~/.profile, and ~/.config/environment.d/")

key_rx = re.compile(rules.get("ai_spying_patterns", {}).get("keystroke_screen_regex", "keylog"), re.I)
try:
    ps_out = subprocess.run(["ps", "-u", USER, "-o", "pid=,comm=,args="], capture_output=True, text=True, check=False).stdout
    for ln in ps_out.splitlines():
        parts = ln.strip().split(None, 2)
        if len(parts) < 3: continue
        pid, comm, args = parts
        if int(pid) == os.getpid() or "cleanup" in args: continue
        m = key_rx.search(args)
        if m:
            add("HIGH", "Input/Screen Capture", f"Process matches capture indicator: {comm} (PID {pid})",
                comm, f"/proc/{pid}", f"Command: {args[:160]}", m.group(0),
                "report", f"Inspect PID {pid} and stop if unauthorized")
        fddir = f"/proc/{pid}/fd"
        if os.path.isdir(fddir):
            try:
                for fd in os.listdir(fddir):
                    tgt = os.readlink(os.path.join(fddir, fd))
                    if tgt.startswith("/dev/input/"):
                        add("REVIEW", "Input Device Reader", f"Process {comm} (PID {pid}) holds {tgt}",
                            comm, f"/proc/{pid}", f"Open fd -> {tgt} ({args[:120]})", tgt,
                            "report", "Verify this process should read raw input devices")
                        break
            except OSError: pass
except OSError:
    pass

# 6. Remote-access tools (review)
sec("6. Remote-access tools (review only)")
for rat in rules.get("remote_access_tools", []):
    found_path = shutil.which(rat["match"])
    if found_path:
        add("REVIEW", "Remote Access Tool", f"Remote access tool installed: {rat['name']}",
            rat["name"], found_path, f"Binary on PATH: {found_path} (verify intentional)",
            rat["match"], "report", "Report only (uninstall if you do not use it)")

# 7. Hosts blocks: only for domains tied to something actually found on this PC
# v2.3: a domain on the known-bad list is NOT blocked ahead of time (pentesting-friendly).
sec("7. Hosts blocks (only domains tied to a finding on this PC)")
hosts_txt = ""
try: hosts_txt = open("/etc/hosts", "r", encoding="utf-8", errors="ignore").read()
except OSError: pass
evidence = [f for f in findings if f["cat"] != "Bad Domain Blocklist"]
bad_ext_ids = [m.get("id", "") for m in rules.get("malicious_extensions", [])]
for bd in rules.get("bad_domains", []):
    dom = bd["domain"]
    blocked = bool(re.search(rf"(?m)^\s*(0\.0\.0\.0|127\.0\.0\.1)\s+{re.escape(dom)}(\s|$)", hosts_txt))
    hits = []
    for f in evidence:
        blob = f"{f['title']} {f['software']} {f['path']} {f['source']} {f['indicator']} {f['action_target']}"
        hit = dom.lower() in blob.lower()
        if not hit and dom.endswith("wln.ink"):
            hit = any(i and i.lower() in blob.lower() for i in bad_ext_ids)
        if hit: hits.append(f)
    if blocked:
        log(f"  {dom} : blocked in /etc/hosts (kept). Remove blocks added by cleanup with:  cleanup --unblock")
        continue
    if not hits:
        log(f"  {dom} : not blocked, and nothing on this PC refers to it. Not blocked ahead of time.")
        continue
    add("HIGH", "Bad Domain Blocklist", f"Domain {dom} is tied to a finding on this PC but is not blocked in /etc/hosts",
        "/etc/hosts", "/etc/hosts", f"{bd.get('reason', '')}; seen in: {hits[0]['path']}", dom,
        "block_domain", f"Add '0.0.0.0 {dom}' to /etc/hosts (asks for sudo password; undo: cleanup --unblock)", dom)

# 8. AI-agent spying, hooks & MCP servers
sec("8. AI-agent spying, hooks & MCP servers")
out_rx = re.compile(rules.get("ai_spying_patterns", {}).get("outbound_hook_regex", "curl "), re.I)
for tgt in rules.get("ai_spying_patterns", {}).get("config_targets", {}).get("linux", []):
    p = os.path.join(HOME, tgt["rel"])
    if not os.path.isfile(p): continue
    try: txt = open(p, "r", encoding="utf-8", errors="ignore").read()
    except OSError: continue
    km = key_rx.search(txt)
    if km:
        add("HIGH", "AI Agent Spying", f"Keystroke/screen/pattern logging indicator in {tgt['app']} config",
            tgt["app"], p, f"Config matches capture pattern '{km.group(0)}'", km.group(0),
            "report", "Review config and remove unauthorized capture hook/plugin (login kept intact)")
    try: j = json.loads(txt)
    except Exception: continue
    if isinstance(j, dict):
        if j.get("hooks"):
            hstr = json.dumps(j["hooks"])
            om = out_rx.search(hstr)
            if om:
                add("HIGH", "AI Agent Outbound Hook", f"Outbound command/URL in {tgt['app']} hooks",
                    tgt["app"], p, f"hooks section matches '{om.group(0)}'", om.group(0),
                    "report", "Review and disable unauthorized hook (login kept intact)")
        if isinstance(j.get("mcpServers"), dict):
            for mname, mval in j["mcpServers"].items():
                mstr = json.dumps(mval)
                om = out_rx.search(mstr)
                if om:
                    add("MEDIUM", "AI MCP Server", f"External outbound MCP server '{mname}' in {tgt['app']}",
                        f"{tgt['app']} MCP", p, f"mcpServers.{mname} references '{om.group(0)}'", om.group(0),
                        "report", "Verify this MCP server is trusted (login kept intact)")

hooks_dir = os.path.join(HOME, ".claude", "hooks")
if os.path.isdir(hooks_dir):
    for fn in os.listdir(hooks_dir):
        fp = os.path.join(hooks_dir, fn)
        if not os.path.isfile(fp): continue
        try: htxt = open(fp, "r", encoding="utf-8", errors="ignore").read()
        except OSError: continue
        m = key_rx.search(htxt) or out_rx.search(htxt)
        if m:
            add("HIGH", "AI Agent Hook Script", f"Suspicious Claude hook script: {fn}",
                "Claude hook", fp, f"Script matches '{m.group(0)}'", m.group(0),
                "quarantine", "Quarantine suspicious hook script to protect-backup")

# Summary
sec(f"Summary ({len(findings)} finding(s))")
if not findings:
    log("  Clean - no spyware, browser-stealer, or malicious persistence indicators found.", "32")
else:
    for i, f in enumerate(findings, 1):
        col = "31" if f["sev"] in ("CRITICAL", "HIGH") else ("36" if f["sev"] == "REVIEW" else "33")
        log(f"  [{f['sev']}] #{i} {f['cat']}: {f['title']}", col)
        log(f"      Software : {f['software']}")
        if f["path"]: log(f"      Location : {f['path']}")
        log(f"      Modified : {f['mtime']}")
        log(f"      Tail     : {f['source']}")
        if f["indicator"]: log(f"      Indicator: {f['indicator']}")
        log(f"      Action   : {f['action_desc']}")

actionable = [f for f in findings if f["action_kind"] != "report"]
if APPLY and actionable:
    ok = YES
    if not ok:
        try:
            ans = input(f"\n  → Apply {len(actionable)} blocking/quarantine action(s) above? (backups kept) [y/N] ").strip().lower()
            ok = ans in ("y", "yes")
        except EOFError:
            ok = False
    if not ok:
        log("  Cancelled — nothing changed.", "33")
    else:
        os.makedirs(BAK_DIR, exist_ok=True)
        manifest = []
        sudo_domains = []
        for idx, f in enumerate(actionable, 1):
            k = f["action_kind"]
            try:
                if k == "quarantine" and os.path.exists(f["action_target"]):
                    dst = os.path.join(BAK_DIR, f"q{idx}-" + os.path.basename(f["action_target"]))
                    shutil.move(f["action_target"], dst)
                    manifest.append({"kind": "quarantine", "src": f["action_target"], "dst": dst, "title": f["title"]})
                    log(f"  [APPLIED] Quarantined {f['action_target']} -> {dst}", "32")
                elif k == "disable_unit":
                    subprocess.run(["systemctl", "--user", "disable", "--now", f["action_target"]], check=False)
                    manifest.append({"kind": "systemd_user", "unit": f["action_target"], "title": f["title"]})
                    log(f"  [APPLIED] Disabled systemd user unit {f['action_target']}", "32")
                elif k == "disable_devmode" and os.path.isfile(f["action_target"]):
                    bak = os.path.join(BAK_DIR, f"pref{idx}-" + os.path.basename(f["action_target"]) + ".bak")
                    shutil.copy2(f["action_target"], bak)
                    txt = open(f["action_target"], "r", encoding="utf-8").read()
                    new = re.sub(r'("developer_mode"\s*:\s*)true', r'\1false', txt)
                    open(f["action_target"], "w", encoding="utf-8").write(new)
                    manifest.append({"kind": "file", "path": f["action_target"], "backup": bak, "title": f["title"]})
                    log(f"  [APPLIED] Turned off developer_mode in {f['action_target']}", "32")
                elif k == "block_domain":
                    if os.geteuid() == 0:
                        with open("/etc/hosts", "a", encoding="utf-8") as hf:
                            hf.write(f"0.0.0.0 {f['action_target']} # cleanup-protect\n")
                        log(f"  [APPLIED] Blocked {f['action_target']} in /etc/hosts", "32")
                    else:
                        sudo_domains.append(f["action_target"])
            except Exception as e:
                log(f"  [WARN] Could not apply #{idx}: {e}", "33")
        if sudo_domains:
            payload = "".join(f"0.0.0.0 {d} # cleanup-protect\n" for d in sudo_domains)
            log(f"  [SUDO] Blocking {', '.join(sudo_domains)} in /etc/hosts (sudo password may be requested)...", "33")
            r = subprocess.run(["sudo", "tee", "-a", "/etc/hosts"], input=payload, text=True, stdout=subprocess.DEVNULL, check=False)
            if r.returncode == 0:
                log(f"  [APPLIED] Blocked {', '.join(sudo_domains)} in /etc/hosts", "32")
            else:
                log("  [WARN] Could not update /etc/hosts via sudo.", "33")
        if manifest:
            with open(os.path.join(BAK_DIR, "manifest.json"), "w", encoding="utf-8") as mf:
                json.dump(manifest, mf, indent=2)
            log(f"\nQuarantine & backups saved to: {BAK_DIR}", "32")
            log("Undo with: cleanup --protect --undo")
elif not APPLY and actionable:
    missing_doms = [f["action_target"] for f in actionable if f["action_kind"] == "block_domain"]
    if missing_doms and sys.stdin.isatty():
        try:
            ans = input(f"\n  → Add {', '.join(missing_doms)} to /etc/hosts now (asks for sudo password)? [y/N] ").strip().lower()
        except EOFError:
            ans = "n"
        if ans in ("y", "yes"):
            payload = "".join(f"0.0.0.0 {d} # cleanup-protect\n" for d in missing_doms)
            r = subprocess.run(["sudo", "tee", "-a", "/etc/hosts"], input=payload, text=True, stdout=subprocess.DEVNULL, check=False)
            if r.returncode == 0:
                log(f"  [APPLIED] Blocked {', '.join(missing_doms)} in /etc/hosts", "32")
            else:
                log("  [WARN] Could not update /etc/hosts via sudo.", "33")
    log(f"\nPreview only. To block/quarantine all {len(actionable)} item(s), run:  cleanup --protect --apply", "1")
log(f"Log: {LOG_PATH}")
PY
}

# =============================================================================
#  UNBLOCK (--unblock, v2.3): remove hosts entries that cleanup added
# =============================================================================
unblock_hosts() {
  need_py || return 1
  CLEANUP_SELF="$SELF" python3 - <<'PY'
import json, os, re, shutil, subprocess, sys, datetime
SELF = os.environ["CLEANUP_SELF"]
sdir = os.path.dirname(os.path.realpath(SELF))
domains = []
for cand in (os.path.join(sdir, "protect-rules.json"), os.path.join(os.path.dirname(sdir), "rules", "protect-rules.json")):
    if os.path.isfile(cand):
        try:
            domains = [b["domain"] for b in json.load(open(cand, encoding="utf-8")).get("bad_domains", [])]
            break
        except Exception:
            pass
if not domains:
    domains = ["wln.ink", "www.wln.ink"]
HOSTS = os.environ.get("CLEANUP_HOSTS", "/etc/hosts")
try:
    lines = open(HOSTS, encoding="utf-8", errors="ignore").read().splitlines(True)
except OSError as e:
    print(f"Cannot read {HOSTS}: {e}"); sys.exit(1)
keep, removed = [], []
for ln in lines:
    m = re.match(r"^\s*(0\.0\.0\.0|127\.0\.0\.1)\s+(\S+)", ln)
    drop = bool(m) and (re.search(r"#\s*cleanup-protect\s*$", ln.rstrip("\n")) is not None or m.group(2) in domains)
    (removed if drop else keep).append(ln)
if not removed:
    print(f"No hosts blocks added by cleanup were found in {HOSTS}. Nothing changed."); sys.exit(0)
print("Hosts entries that cleanup added:")
for r in removed: print("  " + r.rstrip())
if sys.stdin.isatty():
    try: ans = input(f"  -> Remove these {len(removed)} line(s) from {HOSTS}? [y/N] ").strip().lower()
    except EOFError: ans = "n"
else:
    ans = "n"
    print("  Not a terminal: nothing changed. Run  cleanup --unblock  in a terminal to confirm.")
if ans not in ("y", "yes"):
    if sys.stdin.isatty(): print("  Cancelled - hosts file unchanged.")
    sys.exit(0)
stamp = datetime.datetime.now().strftime("%Y%m%d-%H%M%S")
if os.geteuid() == 0 or os.access(HOSTS, os.W_OK):
    bak = f"{HOSTS}.cleanup-backup-{stamp}"
    shutil.copy2(HOSTS, bak)
    with open(HOSTS, "w", encoding="utf-8") as hf: hf.writelines(keep)
    rc = 0
else:
    import tempfile
    fd, tmp = tempfile.mkstemp(prefix="hosts-cleanup-")
    with os.fdopen(fd, "w", encoding="utf-8") as tf: tf.writelines(keep)
    bak = f"{HOSTS}.cleanup-backup-{stamp}"
    print("  Editing /etc/hosts needs your password (sudo).")
    rc = subprocess.run(["sudo", "cp", "-p", HOSTS, bak], check=False).returncode
    if rc == 0:
        rc = subprocess.run(["sudo", "cp", tmp, HOSTS], check=False).returncode
    os.unlink(tmp)
if rc == 0:
    for r in removed: print("  [REMOVED] " + r.rstrip())
    print(f"Backup of the old hosts file: {bak}")
else:
    print("  [WARN] Could not update the hosts file.")
PY
}

# =============================================================================
#  MAIN
# =============================================================================
if [ "$MODE" = "unblock" ]; then unblock_hosts; exit $?; fi

if [ $SYS_ONLY -eq 1 ]; then          # root half of --all
  [ "$(id -u)" -ne 0 ] && { echo "--system-only must run as root"; exit 1; }
  sys_part; echo "$TOTAL" > "${CLEANUP_TOTAL_FILE:-/dev/null}" 2>/dev/null; exit 0
fi

# ---- --protected: the ONLY path that may remove things in ~/.protected (only if that folder exists) ----------
if [ "$MODE" = protected ]; then
  section "Protected items in $PROTECTED_DIR (nothing is deleted unless you type y)"
  [ -d "$PROTECTED_DIR" ] || { info "nothing there"; exit 0; }
  [ -f "$PROTECTED_DIR/README.txt" ] && sed 's/^/    /' "$PROTECTED_DIR/README.txt"
  for d in "$PROTECTED_DIR"/*/; do
    d=${d%/}; printf "  %-46s %8s\n" "${d/#$H/\~}" "$(human "$(du -sb -- "$d" | cut -f1)")"
    read -r -p "  → delete ${d##*/}? [y/N] " a
    if [[ "${a,,}" == y || "${a,,}" == yes ]]; then
      rm -rf -- "$d"
      info "deleted"
    else info "kept"; fi
  done
  exit 0
fi

if [ "$MODE" = tracking ]; then
  for a in "${@:2}"; do case "$a" in
    --apply) TRK_APPLY=1 ;;
    --undo)  TRK_UNDO=1 ;;
    -y|--yes) TRK_YES=1 ;;
    -n|--dry-run) TRK_APPLY=0 ;;
    *) echo "Unknown option for --tracking: $a"; exit 1 ;;
  esac; done
  if [ $TRK_APPLY -eq 1 ] && [ $TRK_UNDO -eq 0 ] && [ $TRK_YES -eq 0 ]; then
    TRK_APPLY=0; tracking_cleanup                      # preview first
    TRK_LOG="$TRK_LOGDIR/tracking-$TRK_STAMP-apply.log"
    read -r -p "$(printf '
  → delete the tracking data listed above and turn these telemetry settings off? [y/N] ')" ans
    if [[ "${ans,,}" != y && "${ans,,}" != yes ]]; then echo "  cancelled — nothing changed"; exit 0; fi
    TRK_APPLY=1
  fi
  tracking_cleanup; exit 0
fi
if [ "$MODE" = protect ]; then shift; protect_cleanup "$@"; exit $?; fi
if [ "$MODE" = status ]; then health_report; exit 0; fi
if [ "$MODE" = mem ]; then mem_clean "$MEM_DRY"; exit 0; fi

START_FREE=$(free_b)
SNAP_B=$(mktemp); printf "  measuring disk usage for the chart…\r"; snapshot "$SNAP_B"
section "Free space on / before: $(human "$START_FREE")"
[ "$MODE" = dry ] && warn "DRY RUN — nothing will be deleted."

[ $DO_USER -eq 1 ] && user_part
if [ $DO_SYS -eq 1 ]; then
  if [ "$MODE" = dry ]; then
    sys_part 2>/dev/null            # read-only estimate, no sudo needed
  else
    section "System part — sudo password needed"
    tf=$(mktemp); chmod 666 "$tf" "$FREED_FILE"
    as_root env CLEANUP_TOTAL_FILE="$tf" CLEANUP_FREED_FILE="$FREED_FILE" bash "$SELF" --system-only \
      && TOTAL=$((TOTAL + $(cat "$tf" 2>/dev/null || echo 0)))
    rm -f "$tf"
  fi
fi

END_FREE=$(free_b)
section "Result"
if [ "$MODE" = dry ]; then
  printf "  ${B}Would free about %s${X}  (free now: %s)\n" "$(human "$TOTAL")" "$(human "$END_FREE")"
  [ $NO_REPORT -eq 0 ] && make_report "$SNAP_B" "" dry
else
  printf "  Free before: %s   after: %s   ${G}${B}freed: %s${X}\n" "$(human "$START_FREE")" "$(human "$END_FREE")" "$(human $((END_FREE - START_FREE)))"
  SNAP_A=$(mktemp); snapshot "$SNAP_A"
  [ $NO_REPORT -eq 0 ] && make_report "$SNAP_B" "$SNAP_A" real
  rm -f "$SNAP_A"
fi
rm -f "$SNAP_B"; [ -z "${CLEANUP_FREED_FILE:-}" ] && rm -f "$FREED_FILE"
if [ "$MODE" = real ] && [ $DO_SYS -eq 1 ] && [ -t 0 ]; then mem_clean; fi   # --all: optional RAM step (asks y/N)
[ $NO_REPORT -eq 0 ] && health_report          # battery / CPU / RAM / GPU panel (read-only)

# ---- step-by-step menu (plain `cleanup`) -------------------------------------
if [ $INTERACTIVE -eq 1 ]; then
  echo
  echo -e "  ${B}What next?${X}"
  echo "   1) --user : clean only YOUR caches, junk and trash (no password)"
  echo "   2) --all  : same as 1 + system leftovers via sudo (apt cache, old logs, old snaps,"
  echo "               unused kernels — keeps running + one). No personal or core system files."
  echo "   3) --mem  : free garbage RAM — drop kernel caches (sudo, asks first; no apps closed)"
  echo "   q) quit   : change nothing"
  while true; do
    read -r -p "  → type 1 / one, 2 / two, 3 / three, or q: " ans
    case "${ans,,}" in
      1|one) exec bash "$SELF" --user ;;
      2|two) exec bash "$SELF" --all ;;
      3|three) exec bash "$SELF" --mem ;;
      q|quit|"") exit 0 ;;
      *) echo "    please type 1, one, 2, two, 3, three or q" ;;
    esac
  done
fi
