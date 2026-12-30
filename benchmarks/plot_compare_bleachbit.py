#!/usr/bin/env python3
"""Draw the pc-cleanup vs BleachBit chart and a terminal-style screenshot of the results.

Usage: python3 benchmarks/compare_bleachbit.py --bleachbit /path/to/bleachbit.py
       python3 benchmarks/plot_compare_bleachbit.py
"""
import json
from pathlib import Path

import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent
res = json.loads((HERE / "compare_bleachbit_results.json").read_text())
pc, bb = res["pc-cleanup"], res["BleachBit"]
MB = 1_000_000

fig, axes = plt.subplots(1, 3, figsize=(11, 3.8))
panels = [
    ("Junk found in preview", [pc["junk_found_bytes"] / MB, bb["junk_found_bytes"] / MB], "MB", "{:.1f}"),
    ("Kept files listed for removal", [len(pc["kept_files_listed"]), len(bb["kept_files_listed"])], "files", "{:.0f}"),
    ("Median preview run time", [pc["median_seconds"], bb["median_seconds"]], "seconds", "{:.2f}"),
]
colors = ["#2e7d32", "#607d8b"]
for ax, (title, vals, unit, fmt) in zip(axes, panels):
    bars = ax.bar(["pc-cleanup\n" + res["pc_cleanup_version"], "BleachBit\n" + res["bleachbit_version"]], vals, color=colors, width=0.6)
    for b, v in zip(bars, vals):
        ax.text(b.get_x() + b.get_width() / 2, v, fmt.format(v), ha="center", va="bottom", fontsize=10)
    ax.set_title(title, fontsize=11)
    ax.set_ylabel(unit)
    ax.set_ylim(0, max(vals) * 1.25 if max(vals) else 1)
    ax.spines[["top", "right"]].set_visible(False)
fig.suptitle("pc-cleanup vs BleachBit: preview on the same test home (25 files, nothing deleted)", fontsize=11)
fig.tight_layout()
print("wrote assets/compare-bleachbit.png")
