"""Summarises the app's own measurements (Duo/Services/PerfProbe.swift) from the CI performance step.
Input: perf-probe.txt with lines "label.key=value". Output: Markdown (medians per label)."""
import statistics
import sys
from collections import defaultdict

values = defaultdict(list)
try:
    for line in open(sys.argv[1], encoding="utf-8"):
        line = line.strip()
        if "=" not in line:
            continue
        key, value = line.split("=", 1)
        label, _, metric = key.partition(".")
        try:
            values[(label, metric)].append(float(value))
        except ValueError:
            pass
except FileNotFoundError:
    pass


def med(label, metric):
    v = values.get((label, metric))
    return (statistics.median(v), len(v)) if v else (None, 0)


def cell(label, metric, unit=""):
    m, n = med(label, metric)
    return "–" if m is None else f"{m:.0f}{unit} (n={n})"


print("### Performance — Release build, iPhone simulator on the CI runner\n")
print("Measured by the app itself (process start → first frame, tap → first Wishlist row, frame pacing during fast")
print("scrolling, memory footprint). Simulator on a shared runner: compare themes off vs on, not with a phone.\n")
print("| | 0 % (no theme) | 65 % | 100 % |")
print("|---|---|---|---|")
print(f"| Launch to first frame | {cell('plain', 'launch_ms', ' ms')} | {cell('themed65', 'launch_ms', ' ms')} | {cell('themed100', 'launch_ms', ' ms')} |")
print(f"| First Wishlist render (200+ wishes) | {cell('plain', 'wishlist_first_render_ms', ' ms')} | {cell('themed65', 'wishlist_first_render_ms', ' ms')} | {cell('themed100', 'wishlist_first_render_ms', ' ms')} |")
print()
print("| Fast scrolling, 10 s window | frames | hitches | hitch time, ms/s | memory, MB |")
print("|---|---|---|---|---|")
for label, name in [("scroll_trends_plain", "400 trends, 0 %"), ("scroll_trends_winter100", "400 trends in «Зима», 100 %"),
                    ("scroll_wishlist_plain", "Wishlist 200+, 0 %"), ("scroll_wishlist_romance100", "Wishlist 200+, романтика 100 %")]:
    print(f"| {name} | {cell(label, 'frames')} | {cell(label, 'hitches')} | {cell(label, 'hitch_ms_per_s')} | {cell(label, 'memory_mb')} |")
if not values:
    print("\n(no measurements were written)")
