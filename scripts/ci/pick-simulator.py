"""Picks the iOS Simulator for the test run and prints GitHub step outputs (udid=..., name=...).

Duo's target phone is an iPhone 14 (6.1", 390x844 pt). Preference order:
  1. create an "iPhone 14" device on the newest plain iOS runtime that is not newer than the SDK and supports it,
  2. otherwise a preinstalled phone with the same screen (iPhone 17e / 16e),
  3. otherwise any regular "iPhone <number>", then any iPhone.
Usage: pick-simulator.py <iphonesimulator sdk version, e.g. 27.1>
"""
import json
import re
import subprocess
import sys

sdk = tuple(int(x) for x in sys.argv[1].split(".")[:2])
data = json.loads(subprocess.check_output(["xcrun", "simctl", "list", "-j"]))

plain = re.compile(r"\.iOS-(\d+)-(\d+)$")
runtimes = []  # (version, runtime dict)
for r in data.get("runtimes", []):
    m = plain.search(r.get("identifier", ""))
    if not m or not r.get("isAvailable", False):
        continue
    runtimes.append(((int(m.group(1)), int(m.group(2))), r))
# Runtimes the selected Xcode can certainly drive first (<= SDK), newest first; newer ones as a last resort.
runtimes.sort(key=lambda x: (x[0] > sdk, tuple(-v for v in x[0])))

IPHONE14 = "com.apple.CoreSimulator.SimDeviceType.iPhone-14"
have_type = any(t.get("identifier") == IPHONE14 for t in data.get("devicetypes", []))


def emit(udid, name, ver):
    print(f"udid={udid}")
    print(f"name={name} (iOS {ver[0]}.{ver[1]}, SDK {sys.argv[1]})")
    sys.exit(0)


if have_type:
    for ver, r in runtimes:
        supported = {t.get("identifier") for t in r.get("supportedDeviceTypes", [])}
        if supported and IPHONE14 not in supported:
            continue
        try:
            udid = subprocess.check_output(
                ["xcrun", "simctl", "create", "Duo iPhone 14", IPHONE14, r["identifier"]],
                stderr=subprocess.STDOUT).decode().strip()
        except subprocess.CalledProcessError as e:
            sys.stderr.write(f"could not create iPhone 14 on {r['identifier']}: {e.output.decode(errors='replace')}\n")
            continue
        if udid:
            emit(udid, "iPhone 14", ver)

preferences = [re.compile(p) for p in (r"^iPhone 17e$", r"^iPhone 16e$", r"^iPhone \d+$", r"^iPhone \d+", r"^iPhone")]
for pattern in preferences:
    for ver, r in runtimes:
        for d in data.get("devices", {}).get(r["identifier"], []):
            if d.get("isAvailable", True) and pattern.search(d.get("name", "")):
                emit(d["udid"], d["name"], ver)

sys.exit("no iPhone simulator available")
