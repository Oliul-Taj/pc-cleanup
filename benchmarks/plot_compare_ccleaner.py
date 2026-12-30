#!/usr/bin/env python3
"""Draw the pc-cleanup vs CCleaner chart from benchmarks/compare_ccleaner_results.json.

Usage: python3 benchmarks/plot_compare_ccleaner.py
"""
import json
from pathlib import Path

import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent
res = json.loads((HERE / "compare_ccleaner_results.json").read_text(encoding="utf-8-sig"))
pc, cc = res["pc-cleanup"], res["CCleaner"]
MB = 1024 * 1024
total = res["seed_junk_bytes"]

fig, axes = plt.subplots(1, 3, figsize=(11, 3.8))
labels = ["pc-cleanup\n" + pc["version"], "CCleaner\n" + ".".join(cc["version"].split(".")[:2])]
panels = [
    ("Seeded junk removed", [pc["junk_removed_bytes"] / MB, cc["junk_removed_bytes"] / MB], "MB", "{:.1f}"),
    ("Keep files removed", [len(pc["keep_removed"] or []), len(cc["keep_removed"] or [])], "files (of %d)" % res["seed_keep_files"], "{:.0f}"),
    ("Run time", [pc["user_seconds"], cc["auto_seconds"]], "seconds", "{:.2f}"),
]
colors = ["#2e7d32", "#607d8b"]
for ax, (title, vals, unit, fmt) in zip(axes, panels):
    bars = ax.bar(labels, vals, color=colors, width=0.6)
    for b, v in zip(bars, vals):
        ax.text(b.get_x() + b.get_width() / 2, v, fmt.format(v), ha="center", va="bottom", fontsize=10)
    ax.set_title(title, fontsize=11)
    ax.set_ylabel(unit)
    ax.set_ylim(0, max(max(vals) * 1.25, 1))
    ax.spines[["top", "right"]].set_visible(False)
fig.suptitle("pc-cleanup vs CCleaner on Windows: same seeded files (%.1f MB junk, %d keep files)" % (total / MB, res["seed_keep_files"]), fontsize=11)
fig.tight_layout()
fig.savefig(ROOT / "assets" / "compare-ccleaner.png", dpi=130)
print("wrote assets/compare-ccleaner.png")
