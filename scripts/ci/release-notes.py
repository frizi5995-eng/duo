"""Prints the CHANGELOG.md section of one version (the text between its heading and the next one)."""
import re
import sys

version, path = sys.argv[1], sys.argv[2] if len(sys.argv) > 2 else "CHANGELOG.md"
text = open(path, encoding="utf-8").read()
m = re.search(r"^## " + re.escape(version) + r"\b[^\n]*\n(.*?)(?=^## |\Z)", text, re.M | re.S)
if not m or not m.group(1).strip():
    sys.exit(f"CHANGELOG.md has no section for {version}")
print(m.group(1).strip())
