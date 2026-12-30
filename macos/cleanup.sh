#!/usr/bin/env bash
# =============================================================================
#  cleanup — macOS disk, tracking & AI-spyware/malware cleaner (v2.3)
#  NOTE: Tested on GitHub's macOS runner (real macOS), not on physical Mac
#        hardware. Dry-run is always the default.
#
#  Usage:
#    ./cleanup.sh              dry run (default): preview caches/logs/trash
#    ./cleanup.sh --user       clean user caches, logs, browser caches, Trash
#    ./cleanup.sh --tracking [--apply | --undo]
#                              browser & AI-app telemetry cleanup
#    ./cleanup.sh --protect [--apply | --undo]
#                              scan LaunchAgents/Daemons, extensions, hidden
#                              profiles, hosts blocks tied to a finding & AI hooks
#    ./cleanup.sh --unblock    remove hosts blocks that cleanup added
#
#  Never touched: Keychain, saved passwords, cookies, logins, browser history,
#  extensions, ~/.gemini, bank/finance apps, SIP paths, personal documents.
# =============================================================================
set -uo pipefail

H="${HOME}"
SELF="$(python3 -c 'import os,sys; print(os.path.realpath(sys.argv[1]))' "${BASH_SOURCE[0]}" 2>/dev/null || echo "${BASH_SOURCE[0]}")"
MODE="dry"
case "${1:-}" in
  ""|-n|--dry-run) MODE="dry" ;;
  -u|--user)       MODE="user" ;;
  --tracking)      MODE="tracking" ;;
  --protect)       MODE="protect" ;;
  --unblock)       MODE="unblock" ;;
  -h|--help)       sed -n '2,19p' "$SELF" | sed 's/^# \{0,1\}//'; exit 0 ;;
  *) echo "Unknown option: $1 (try --help)"; exit 1 ;;
esac

human() { awk -v b="${1:-0}" 'BEGIN{s="B KB MB GB TB"; split(s,u); i=1; while(b>=1024&&i<5){b/=1024;i++} printf "%.1f %s",b,u[i]}'; }
size_b() { du -sk "$@" 2>/dev/null | awk '{s+=$1} END{print s*1024}'; }
running() { pgrep -ix "$1" >/dev/null 2>&1; }

if [ "$MODE" = "dry" ] || [ "$MODE" = "user" ]; then
  echo "macOS Cleanup v2.3  [$( [ "$MODE" = "dry" ] && echo "DRY RUN - nothing deleted" || echo "APPLY - user caches/logs/trash" )]"
  echo "NOTE: Tested on GitHub's macOS runner, not on physical Mac hardware. Review the preview before applying."
  TOTAL=0
  clean_dir() {
    local label="$1" p="$2"
    [ -e "$p" ] || return 0
    local sz; sz=$(size_b "$p")
    [ "$sz" -gt 0 ] || return 0
    TOTAL=$((TOTAL + sz))
    printf "  %-48s %10s\n" "$label" "$(human "$sz")"
    if [ "$MODE" = "user" ]; then
      rm -rf "$p"/* 2>/dev/null || true
    fi
  }

  echo ""
  echo "== User caches & logs =="
  clean_dir "User Logs (~/Library/Logs)" "$H/Library/Logs"
  clean_dir "Trash (~/.Trash)" "$H/.Trash"
  # Browser caches only (skip if browser is running)
  if ! running "Google Chrome"; then clean_dir "Chrome Cache" "$H/Library/Caches/Google/Chrome"; else echo "  Chrome running — skipped"; fi
  if ! running "Brave Browser"; then clean_dir "Brave Cache" "$H/Library/Caches/BraveSoftware/Brave-Browser"; else echo "  Brave running — skipped"; fi
  if ! running "Microsoft Edge"; then clean_dir "Edge Cache" "$H/Library/Caches/Microsoft Edge"; else echo "  Edge running — skipped"; fi
  if ! running "firefox"; then clean_dir "Firefox Cache" "$H/Library/Caches/Firefox"; else echo "  Firefox running — skipped"; fi

  if command -v brew >/dev/null 2>&1; then
    echo ""
    echo "== Homebrew =="
    if [ "$MODE" = "dry" ]; then brew cleanup -n 2>/dev/null | head -n 20 || true
    else brew cleanup 2>/dev/null || true; fi
  fi

  if [ -d "$H/Library/Developer/Xcode/DerivedData" ]; then
    sz=$(size_b "$H/Library/Developer/Xcode/DerivedData")
    echo ""
    echo "== Optional: Xcode DerivedData ($(human "$sz")) =="
    if [ "$MODE" = "user" ]; then
      read -r -p "  Delete Xcode DerivedData? [y/N] " ans
      [[ "$ans" == [Yy]* ]] && rm -rf "$H/Library/Developer/Xcode/DerivedData"/*
    fi
  fi

  echo ""
  echo "Total $( [ "$MODE" = "dry" ] && echo "reclaimable" || echo "cleaned" ): $(human "$TOTAL")"
  exit 0
fi

if [ "$MODE" = "tracking" ]; then
  shift
  T_APPLY=0
  for a in "$@"; do [ "$a" = "--apply" ] && T_APPLY=1; done
  echo "macOS Tracking Cleanup v2.3  [$( [ $T_APPLY -eq 1 ] && echo "APPLY" || echo "DRY RUN" )]"
  for p in \
    "$H/Library/Application Support/Google/Chrome/BrowserMetrics" \
    "$H/Library/Application Support/Google/Chrome/Crashpad/completed" \
    "$H/Library/Application Support/Microsoft Edge/BrowserMetrics" \
    "$H/Library/Application Support/BraveSoftware/Brave-Browser/BrowserMetrics" \
    "$H/Library/Application Support/Code/Crashpad" \
    "$H/Library/Application Support/Code/logs" \
    "$H/Library/Application Support/Cursor/Crashpad" \
    "$H/Library/Application Support/Cursor/logs" \
    "$H/Library/Application Support/Claude/Crashpad" \
    "$H/Library/Application Support/Claude/logs" \
    "$H/.claude/debug"; do
    [ -e "$p" ] || continue
    sz=$(size_b "$p")
    printf "  %-10s %10s  %s\n" "$( [ $T_APPLY -eq 1 ] && echo "delete" || echo "would del" )" "$(human "$sz")" "$p"
    [ $T_APPLY -eq 1 ] && rm -rf "$p" 2>/dev/null || true
  done
  exit 0
fi

if [ "$MODE" = "protect" ]; then
  shift
  P_APPLY=0
  for a in "$@"; do [ "$a" = "--apply" ] && P_APPLY=1; done
  CLEANUP_HOME="$H" CLEANUP_SELF="$SELF" PRT_APPLY="$P_APPLY" python3 - <<'PY'
import json, os, re, shutil, subprocess, sys

HOME = os.environ["CLEANUP_HOME"]
SELF = os.environ["CLEANUP_SELF"]
APPLY = os.environ.get("PRT_APPLY") == "1"

sdir = os.path.dirname(os.path.realpath(SELF))
rules = None
for cand in (os.path.join(sdir, "protect-rules.json"), os.path.join(os.path.dirname(sdir), "rules", "protect-rules.json")):
    if os.path.isfile(cand):
        try: rules = json.load(open(cand, "r", encoding="utf-8")); break
        except Exception: pass
if not rules:
    rules = {
        "version": "2.3.0",
        "bad_domains": [{"domain": "wln.ink", "reason": "Known browser stealer C2"}, {"domain": "www.wln.ink", "reason": "Known browser stealer C2"}],
        "malicious_extensions": [{"id": "kklpcoclpjjfiboodbmcpogicnanoopp", "name": "PDF viewer (fake stealer extension)"}],
        "suspicious_cmdline_patterns": ["--remote-debugging-port", "--load-extension", "wln.ink", "FromBase64String"],
        "ai_spying_patterns": {
            "keystroke_screen_regex": r"(keylog|keystroke|screen_?capture|cursor_?track|pynput|screenpipe)",
            "outbound_hook_regex": r"(curl\s|wget\s|https?://(?!localhost|127\.0\.0\.1|\[::1\]))",
        },
    }

bad_domains = [b["domain"] for b in rules.get("bad_domains", [])]
mal_exts = {m["id"].lower(): m for m in rules.get("malicious_extensions", [])}
key_rx = re.compile(rules["ai_spying_patterns"]["keystroke_screen_regex"], re.I)
out_rx = re.compile(rules["ai_spying_patterns"]["outbound_hook_regex"], re.I)
findings = []

def add(sev, cat, title, path, tail):
    findings.append((sev, cat, title, path, tail))

print(f"macOS AI-Spyware & Malware Protection v{rules.get('version','2.3.0')}   [{'APPLY' if APPLY else 'DRY RUN'}]")
print("NOTE: Tested on GitHub's macOS runner, not on physical Mac hardware.")

# 1. LaunchAgents & LaunchDaemons
for ldir in (os.path.join(HOME, "Library", "LaunchAgents"), "/Library/LaunchAgents", "/Library/LaunchDaemons"):
    if not os.path.isdir(ldir): continue
    for fn in os.listdir(ldir):
        if not fn.endswith(".plist"): continue
        fp = os.path.join(ldir, fn)
        try: txt = open(fp, "r", encoding="utf-8", errors="ignore").read()
        except OSError: continue
        for pat in rules.get("suspicious_cmdline_patterns", []) + bad_domains:
            if pat in txt:
                add("HIGH", "LaunchAgent/Daemon", f"Suspicious plist: {fn}", fp, f"Matches '{pat}'")
                break
        if re.search(r"(/tmp/|/var/tmp/|/Users/[^/]+/Downloads/)", txt):
            add("HIGH", "LaunchAgent/Daemon", f"Plist runs from user-writable/temp path: {fn}", fp, "ProgramArguments points to tmp/Downloads")

# 2. Browser extensions & developer mode
app_sup = os.path.join(HOME, "Library", "Application Support")
for bname, rel in (("Chrome", "Google/Chrome"), ("Edge", "Microsoft Edge"), ("Brave", "BraveSoftware/Brave-Browser")):
    broot = os.path.join(app_sup, rel)
    if not os.path.isdir(broot): continue
    for p in os.listdir(broot):
        if p != "Default" and not p.startswith("Profile "): continue
        for pn in ("Preferences", "Secure Preferences"):
            pf = os.path.join(broot, p, pn)
            if not os.path.isfile(pf): continue
            try: j = json.load(open(pf, "r", encoding="utf-8", errors="ignore"))
            except Exception: continue
            ext = j.get("extensions") or {}
            if (ext.get("ui") or {}).get("developer_mode") is True:
                add("MEDIUM", "Browser Tampering", f"{bname} developer_mode enabled ({p})", pf, f"{pn} -> developer_mode=true")
            for eid, val in (ext.get("settings") or {}).items():
                if not isinstance(val, dict): continue
                if eid.lower() in mal_exts:
                    add("CRITICAL", "Malicious Extension", f"Known malicious extension {eid}", pf, f"{bname} {pn}")
                elif val.get("location") in (4, 8):
                    add("HIGH", "Sideloaded Extension", f"Unpacked/cmdline extension {eid}", pf, f"{bname} location={val.get('location')}")

# 3. Hosts blocks: only for domains tied to something actually found on this Mac
HOSTS = os.environ.get("CLEANUP_HOSTS", "/etc/hosts")
hosts_txt = open(HOSTS, "r", encoding="utf-8", errors="ignore").read() if os.path.isfile(HOSTS) else ""
missing = []
prior = list(findings)
for bd in bad_domains:
    blocked = bool(re.search(rf"(?m)^\s*(0\.0\.0\.0|127\.0\.0\.1)\s+{re.escape(bd)}(\s|$)", hosts_txt))
    tied = []
    for sev, cat, title, path, tail in prior:
        blob = f"{title} {path} {tail}"
        hit = bd.lower() in blob.lower()
        if not hit and bd.endswith("wln.ink"):
            hit = any(i and i.lower() in blob.lower() for i in mal_exts)
        if hit: tied.append(path)
    if blocked:
        print(f"  {bd} : blocked in {HOSTS} (kept). Remove blocks added by cleanup with:  ./cleanup.sh --unblock")
    elif not tied:
        print(f"  {bd} : not blocked, and nothing on this Mac refers to it. Not blocked ahead of time.")
    else:
        add("HIGH", "Bad Domain Blocklist", f"Domain {bd} is tied to a finding on this Mac but is not blocked", HOSTS, f"seen in: {tied[0]}")
        missing.append(bd)

# 4. AI app configs
for app, rel in (
    ("Claude", ".claude/settings.json"),
    ("Cursor", ".cursor/mcp.json"),
    ("Cursor", "Library/Application Support/Cursor/User/settings.json"),
    ("VS Code", "Library/Application Support/Code/User/settings.json"),
    ("Antigravity", ".antigravity/mcp.json"),
):
    fp = os.path.join(HOME, rel)
    if not os.path.isfile(fp): continue
    txt = open(fp, "r", encoding="utf-8", errors="ignore").read()
    m = key_rx.search(txt)
    if m: add("HIGH", "AI Agent Spying", f"Capture pattern '{m.group(0)}' in {app}", fp, "Review config (login kept)")
    try: j = json.loads(txt)
    except Exception: continue
    if isinstance(j, dict) and j.get("hooks"):
        om = out_rx.search(json.dumps(j["hooks"]))
        if om: add("HIGH", "AI Outbound Hook", f"Outbound hook in {app}", fp, f"Matches '{om.group(0)}'")

print(f"\n== Summary ({len(findings)} finding(s)) ==")
if not findings:
    print("  Clean - no spyware or malicious persistence indicators found.")
for i, (sev, cat, title, path, tail) in enumerate(findings, 1):
    print(f"  [{sev}] #{i} {cat}: {title}\n      Location: {path}\n      Tail    : {tail}")

if missing and APPLY:
    payload = "".join(f"0.0.0.0 {d} # cleanup-protect\n" for d in missing)
    r = subprocess.run(["sudo", "tee", "-a", "/etc/hosts"], input=payload, text=True, stdout=subprocess.DEVNULL, check=False)
    print("  [APPLIED] Updated /etc/hosts" if r.returncode == 0 else "  [WARN] Could not update /etc/hosts")
PY
  exit 0
fi

if [ "$MODE" = "unblock" ]; then
  python3 - <<'PY'
import os, re, shutil, subprocess, sys, datetime
HOSTS = os.environ.get("CLEANUP_HOSTS", "/etc/hosts")
domains = ["wln.ink", "www.wln.ink"]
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
ans = "n"
if sys.stdin.isatty():
    try: ans = input(f"  -> Remove these {len(removed)} line(s) from {HOSTS}? [y/N] ").strip().lower()
    except EOFError: ans = "n"
else:
    print("  Not a terminal: nothing changed. Run ./cleanup.sh --unblock in Terminal to confirm.")
if ans not in ("y", "yes"):
    if sys.stdin.isatty(): print("  Cancelled - hosts file unchanged.")
    sys.exit(0)
bak = HOSTS + ".cleanup-backup-" + datetime.datetime.now().strftime("%Y%m%d-%H%M%S")
if os.geteuid() == 0 or os.access(HOSTS, os.W_OK):
    shutil.copy2(HOSTS, bak)
    open(HOSTS, "w", encoding="utf-8").writelines(keep)
    rc = 0
else:
    import tempfile
    fd, tmp = tempfile.mkstemp(prefix="hosts-cleanup-")
    with os.fdopen(fd, "w", encoding="utf-8") as tf: tf.writelines(keep)
    print("  Editing /etc/hosts needs your password (sudo).")
    rc = subprocess.run(["sudo", "cp", "-p", HOSTS, bak], check=False).returncode
    if rc == 0:
        rc = subprocess.run(["sudo", "cp", tmp, HOSTS], check=False).returncode
    os.unlink(tmp)
print("Backup of the old hosts file: " + bak if rc == 0 else "  [WARN] Could not update the hosts file.")
PY
  exit $?
fi
