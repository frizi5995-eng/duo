"""Lists every Russian string literal in the app sources (these are the localization keys).

Usage: python scripts/list-strings.py            -> prints all keys
       python scripts/list-strings.py --missing  -> prints keys without an entry in en.lproj/Localizable.strings,
                                                    and entries of that file that no source uses any more
"""
import glob
import io
import os
import re
import sys

sys.stdout = io.TextIOWrapper(sys.stdout.buffer, encoding="utf-8")
root = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")

BS = chr(92)  # backslash, spelled out so the patterns below stay readable
LITERAL = re.compile('"((?:[^"' + BS + BS + chr(10) + ']|' + BS + BS + '.)*)"')
INTERPOLATION = re.compile(BS + BS + "[(]((?:[^()]|[(][^()]*[)])*)[)]")
COMMENT = re.compile("//[^" + chr(10) + "]*")
ENTRY = re.compile('^"((?:[^"' + BS + BS + ']|' + BS + BS + '.)*)"[ ]*=', re.M)
CYRILLIC = re.compile("[А-Яа-яЁё]")
NUMERIC = re.compile("[.](count|trends|wishes|ideas|total|collections)$")


def to_key(literal):
    """Swift literal -> strings-file key: interpolations become format specifiers."""
    def spec(m):
        return "%lld" if NUMERIC.search(m.group(1).strip()) else "%@"
    return INTERPOLATION.sub(spec, literal)


keys = []
for path in sorted(glob.glob(os.path.join(root, "Duo", "**", "*.swift"), recursive=True)):
    src = COMMENT.sub("", open(path, encoding="utf-8").read())
    for m in LITERAL.finditer(src):
        if CYRILLIC.search(m.group(1)):
            keys.append((os.path.basename(path), to_key(m.group(1))))

existing = set()
strings = os.path.join(root, "Duo", "Resources", "en.lproj", "Localizable.strings")
if os.path.exists(strings):
    existing = set(ENTRY.findall(open(strings, encoding="utf-8").read()))

missing_only = "--missing" in sys.argv
seen = set()
for name, key in keys:
    if key in seen:
        continue
    seen.add(key)
    if missing_only and key in existing:
        continue
    print(name + chr(9) + key)
if missing_only:
    for key in sorted(existing - seen):
        print("(unused in code)" + chr(9) + key)
