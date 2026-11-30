"""Turns XCTest performance output (logs/perf.log) into a small Markdown table.
Lines look like: Test Case '-[DuoUITests.PerformanceTests testLaunchThemed]' measured [Duration (AppLaunch), s]
average: 0.512, relative standard deviation: 3.2%, values: [...]"""
import re
import sys

text = open(sys.argv[1], encoding="utf-8", errors="replace").read()
rows = []
pattern = re.compile(r"PerformanceTests (test\w+)\]' measured \[([^\]]+)\] average: ([0-9.]+), relative standard deviation: ([0-9.]+)%")
for m in pattern.finditer(text):
    rows.append((m.group(1), m.group(2), float(m.group(3)), float(m.group(4))))

names = {
    "testLaunchPlain": "Запуск, оформление 0 %",
    "testLaunchThemed": "Запуск, оформление 65 %",
    "testFirstWishlistRenderPlain": "Первый показ Wishlist (200+ желаний), 0 %",
    "testFirstWishlistRenderThemed": "Первый показ Wishlist (200+ желаний), 100 %",
    "testScrollWinterCollectionPlain": "Прокрутка 400 трендов, 0 %",
    "testScrollWinterCollectionThemed": "Прокрутка 400 трендов в «Зиме», 100 %",
    "testScrollWishlistThemed": "Прокрутка Wishlist, романтика 100 %",
}
print("### Performance (Release build, iPhone simulator on the CI runner)\n")
print("Simulator numbers on a shared runner: compare the rows with each other (theme off vs on), not with a phone.\n")
print("| Measurement | Metric | Average | Spread |")
print("|---|---|---|---|")
for name, metric, avg, rsd in rows:
    print(f"| {names.get(name, name)} | {metric} | {avg:g} | ±{rsd:g} % |")
if not rows:
    print("| (no measurements found in the log) | | | |")
failed = re.findall(r"PerformanceTests (test\w+)\]' failed", text)
if failed:
    print(f"\nFailed: {', '.join(sorted(set(failed)))}")
