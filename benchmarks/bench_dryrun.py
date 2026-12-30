"""Reproducible wall-clock benchmark for linux/cleanup.sh --dry-run (deletes nothing)."""
import json, subprocess, time
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]

def run(trials: int = 5):
    script = ROOT / "linux" / "cleanup.sh"
    secs = []
    for _ in range(trials):
        t0 = time.perf_counter()
        subprocess.run(["bash", str(script), "--dry-run"], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, check=False)
        secs.append(round(time.perf_counter() - t0, 2))
    out = {"runs_s": secs, "median_s": sorted(secs)[len(secs) // 2], "script_bytes": script.stat().st_size}
    print(json.dumps(out, indent=2))

if __name__ == "__main__":
    run()
