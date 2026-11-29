"""Copies screenshots exported by `xcresulttool export attachments` to readable names.

Usage: collect-screenshots.py <export dir with manifest.json> <target dir>
Screenshots the UI tests already wrote directly into the target dir are kept; only missing names are added.
"""
import json
import os
import re
import shutil
import sys

src, dst = sys.argv[1], sys.argv[2]
os.makedirs(dst, exist_ok=True)
manifest = os.path.join(src, "manifest.json")
if not os.path.exists(manifest):
    sys.exit(0)


def walk(node):
    if isinstance(node, dict):
        if "exportedFileName" in node:
            yield node
        for v in node.values():
            yield from walk(v)
    elif isinstance(node, list):
        for v in node:
            yield from walk(v)


copied = 0
for att in walk(json.load(open(manifest))):
    exported = att.get("exportedFileName", "")
    human = att.get("suggestedHumanReadableName") or exported
    if not exported.lower().endswith((".png", ".jpg", ".jpeg", ".heic")):
        continue
    # "trends-light_0_3F2504E0-....png" → "trends-light.png"
    base, ext = os.path.splitext(human)
    base = re.sub(r"_\d+_[0-9A-Fa-f-]{36}$", "", base)
    target = os.path.join(dst, base + ext)
    source = os.path.join(src, exported)
    if os.path.exists(source) and not os.path.exists(target):
        shutil.copyfile(source, target)
        copied += 1
print(f"copied {copied} screenshots from the result bundle")
