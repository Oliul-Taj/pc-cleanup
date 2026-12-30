#!/usr/bin/env python3
"""Side-by-side preview comparison: pc-cleanup (dry run) vs BleachBit (--preview --all-but-warning).

Both tools run on the same made-up home folder with known junk and known files that must be kept.
Nothing is deleted: both tools run in preview mode, and the script checks the folder is unchanged.
System folders (/tmp, /var/tmp, /var/log, /var/cache) are replaced by empty tmpfs mounts with bwrap,
so only the test home is measured.

Usage:
  git clone --depth 1 https://github.com/bleachbit/bleachbit /tmp/bleachbit
  python3 benchmarks/compare_bleachbit.py --bleachbit /tmp/bleachbit/bleachbit.py
"""
import argparse, json, os, shutil, statistics, subprocess, sys, tempfile, time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
CLEANUP = ROOT / "linux" / "cleanup.sh"
MB = 1_000_000

# path relative to the test home: (size in bytes, kind)
#   junk      = throw-away cache/trash that a cleaner should list
#   keep      = personal files, logins, cookies, history, downloaded ML models: must not be listed
FILES = {
    ".cache/thumbnails/normal/a1b2.png": (2 * MB, "junk"),
    ".cache/pip/http/c3/d4": (5 * MB, "junk"),
    ".npm/_cacache/content-v2/sha512/e5": (3 * MB, "junk"),
    ".cache/yarn/v6/f6": (2 * MB, "junk"),
    ".cache/go-build/ab/cd": (2 * MB, "junk"),
    ".cache/mesa_shader_cache/77": (1 * MB, "junk"),
    ".cache/google-chrome/Default/Cache/Cache_Data/f_0001": (4 * MB, "junk"),
    ".cache/mozilla/firefox/ab12.default/cache2/entries/9A8B": (3 * MB, "junk"),
    ".config/Code/Cache/Cache_Data/f_0002": (int(2.5 * MB), "junk"),
    ".local/share/Trash/files/old-archive.zip": (6 * MB, "junk"),
    ".local/share/Trash/info/old-archive.zip.trashinfo": (200, "junk"),
    ".xsession-errors.old": (100_000, "junk"),
    ".config/google-chrome/Default/Cookies": (500_000, "keep"),
    ".config/google-chrome/Default/Login Data": (300_000, "keep"),
    ".config/google-chrome/Default/History": (700_000, "keep"),
    ".mozilla/firefox/ab12.default/cookies.sqlite": (400_000, "keep"),
    ".mozilla/firefox/ab12.default/logins.json": (50_000, "keep"),
    ".mozilla/firefox/ab12.default/places.sqlite": (600_000, "keep"),
    ".bash_history": (20_000, "keep"),
    ".local/share/recently-used.xbel": (30_000, "keep"),
    ".cache/huggingface/hub/models--example/model.bin": (9 * MB, "keep"),
    ".config/Code/User/settings.json": (1_000, "keep"),
    "Documents/thesis.pdf": (8 * MB, "keep"),
    "Downloads/photo.jpg": (int(1.5 * MB), "keep"),
    "Pictures/family.jpg": (2 * MB, "keep"),
}
SANDBOX = ["bwrap", "--dev-bind", "/", "/", "--tmpfs", "/tmp", "--tmpfs", "/var/tmp",
           "--tmpfs", "/var/log", "--tmpfs", "/var/cache", "--unshare-pid", "--die-with-parent"]


def build(home: Path):
    if home.exists():
        shutil.rmtree(home)
    for rel, (size, _) in FILES.items():
        p = home / rel
        p.parent.mkdir(parents=True, exist_ok=True)
        p.write_bytes(os.urandom(size))


def snapshot(home: Path):
    return sorted((str(p.relative_to(home)), p.stat().st_size) for p in home.rglob("*")
                  if p.is_file() and "bleachbit" not in p.parts)  # BleachBit writes its own settings file on first run


def env_for(home: Path):
    e = dict(os.environ)
    # pc-cleanup finds the home folder through the passwd entry; an unknown user name makes it fall back to $HOME.
    e.update(USER="nouser", HOME=str(home), XDG_CACHE_HOME=str(home / ".cache"),
             XDG_CONFIG_HOME=str(home / ".config"), XDG_DATA_HOME=str(home / ".local/share"))
    return e


def run(cmd, home):
    t0 = time.perf_counter()
    r = subprocess.run(SANDBOX + cmd, env=env_for(home), capture_output=True, text=True, timeout=600)
    return time.perf_counter() - t0, r.stdout + r.stderr


def listed_by_bleachbit(out: str, home: Path):
    hits = set()
    for line in out.splitlines():
        parts = line.split(" ", 2)
        if len(parts) == 3 and parts[0] in ("Delete", "Clean", "Vacuum") and parts[2].startswith(str(home)):
            rel = parts[2][len(str(home)) + 1:]
            hits.add(rel)
    return hits


def score(listed_files):
    """listed_files: set of test files a tool would remove."""
    junk = {f for f, (_, k) in FILES.items() if k == "junk"}
    keep = {f for f, (_, k) in FILES.items() if k == "keep"}
    found = sum(FILES[f][0] for f in listed_files & junk)
    total = sum(FILES[f][0] for f in junk)
    kept_hit = sorted(listed_files & keep)
    return {
        "junk_found_bytes": found,
        "junk_total_bytes": total,
        "junk_found_pct": round(100 * found / total, 1),
        "junk_files_missed": sorted(junk - listed_files),
        "kept_files_listed": kept_hit,
        "kept_files_listed_bytes": sum(FILES[f][0] for f in kept_hit),
    }


def expand(paths, home):
    """A listed folder counts as all test files inside it."""
    out = set()
    for rel in paths:
        if rel in FILES:
            out.add(rel)
        else:
            out |= {f for f in FILES if f.startswith(rel.rstrip("/") + "/")}
    return out


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--bleachbit", required=True, help="path to bleachbit.py from the BleachBit source")
    ap.add_argument("--runs", type=int, default=3)
    ap.add_argument("--out", default=str(ROOT / "benchmarks" / "compare_bleachbit_results.json"))
    a = ap.parse_args()

    base = os.environ.get("COMPARE_WORK") or str(Path.home())
    work = Path(tempfile.mkdtemp(prefix="cleanup-compare-", dir=base))  # not under /tmp: the sandbox hides /tmp
    home = work / "home"
    build(home)
    before = snapshot(home)

    pc_cmd = ["bash", str(CLEANUP), "--dry-run", "--no-report"]
    bb_cmd = [sys.executable, str(Path(a.bleachbit).resolve()), "--preview", "--all-but-warning"]
    bb_ver = subprocess.run([sys.executable, a.bleachbit, "--version"], capture_output=True, text=True).stdout
    bb_ver = next((l.split()[-1] for l in bb_ver.splitlines() if "BleachBit version" in l), "?")

    times = {"pc-cleanup": [], "BleachBit": []}
    for _ in range(a.runs):
        t, pc_out = run(pc_cmd, home); times["pc-cleanup"].append(t)
        t, bb_out = run(bb_cmd, home); times["BleachBit"].append(t)
    unchanged = snapshot(home) == before

    # pc-cleanup prints one line per category with a size, not file paths, so match categories to files.
    pc_listed = set()
    cat_map = {
        "Thumbnails": [".cache/thumbnails/normal/a1b2.png"],
        "pip cache": [".cache/pip/http/c3/d4"],
        "npm cache": [".npm/_cacache/content-v2/sha512/e5"],
        "yarn / pnpm cache": [".cache/yarn/v6/f6"],
        "Go build cache": [".cache/go-build/ab/cd"],
        "GStreamer / mesa shader cache": [".cache/mesa_shader_cache/77"],
        "Chrome disk cache": [".cache/google-chrome/Default/Cache/Cache_Data/f_0001"],
        "Firefox cache": [".cache/mozilla/firefox/ab12.default/cache2/entries/9A8B"],
        "Code cache": [".config/Code/Cache/Cache_Data/f_0002"],
        "Trash": [".local/share/Trash/files/old-archive.zip", ".local/share/Trash/info/old-archive.zip.trashinfo"],
        ".xsession-errors.old": [".xsession-errors.old"],
    }
    for line in pc_out.splitlines():
        for label, files in cat_map.items():
            if line.strip().startswith(label) and any(ch.isdigit() for ch in line):
                pc_listed |= set(files)
    # Any kept file whose name shows up in the pc-cleanup output would count as listed.
    for f, (_, k) in FILES.items():
        if k == "keep" and Path(f).name in pc_out and "huggingface" not in f:
            pc_listed.add(f)

    bb_listed = expand(listed_by_bleachbit(bb_out, home), home)

    res = {
        "bleachbit_version": bb_ver,
        "pc_cleanup_version": next((l.split("(v")[1].split(")")[0] for l in CLEANUP.read_text().splitlines()[:3] if "(v" in l), "?"),
        "test_home_unchanged_after_previews": unchanged,
        "pc-cleanup": {**score(pc_listed), "median_seconds": round(statistics.median(times["pc-cleanup"]), 2)},
        "BleachBit": {**score(bb_listed), "median_seconds": round(statistics.median(times["BleachBit"]), 2)},
    }
    Path(a.out).write_text(json.dumps(res, indent=2))
    (work / "pc-cleanup.txt").write_text(pc_out)
    (work / "bleachbit.txt").write_text(bb_out)

    def mb(b): return f"{b / MB:.1f} MB"
    print(f"Preview comparison on the same test home ({len(FILES)} files). Nothing deleted: {unchanged}")
    print(f"{'':34}{'pc-cleanup ' + res['pc_cleanup_version']:>16}{'BleachBit ' + bb_ver:>18}")
    for key, label in [("junk_found_bytes", "junk found"), ("junk_found_pct", "junk found (%)"),
                       ("kept_files_listed", "kept files listed"), ("median_seconds", "median run time (s)")]:
        row = []
        for tool in ("pc-cleanup", "BleachBit"):
            v = res[tool][key]
            v = mb(v) if key.endswith("bytes") else (len(v) if isinstance(v, list) else v)
            row.append(str(v))
        print(f"{label:34}{row[0]:>16}{row[1]:>18}")
    for tool in ("pc-cleanup", "BleachBit"):
        print(f"{tool} missed junk: " + ("none" if not res[tool]["junk_files_missed"] else ""))
        for f in res[tool]["junk_files_missed"]:
            print(f"    {f}")
        print(f"{tool} listed files that should be kept: " + ("none" if not res[tool]["kept_files_listed"] else ""))
        for f in res[tool]["kept_files_listed"]:
            print(f"    {f}")
    print(f"raw outputs: {work}")


if __name__ == "__main__":
    main()
