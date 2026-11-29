#!/usr/bin/env bash
# Measures metadata extraction on real public links: this build vs. the previous release (PREVIOUS_RELEASE, default
# v1.1.0). Writes report/probe-new.jsonl, report/probe-old.jsonl and report/probe-summary.md.
# Network answers from a datacenter runner can differ from a phone on a home connection; the summary says so.
set -euo pipefail
root="$(cd "$(dirname "$0")/../.." && pwd)"
prev="${PREVIOUS_RELEASE:-v1.1.0}"
links="$root/scripts/ci/probe-links.txt"
mkdir -p "$root/report"

echo "== this build"
(cd "$root/Packages/DuoCore" && swift build -c release --product duo-probe >/dev/null && .build/release/duo-probe "$links") > "$root/report/probe-new.jsonl"

echo "== $prev"
old="$(mktemp -d)/old"
git -C "$root" worktree add --detach "$old" "$prev" >/dev/null
pkg="$old/Packages/DuoCore"
mkdir -p "$pkg/Sources/duo-probe"
cp "$root/Packages/DuoCore/Sources/duo-probe/main.swift" "$pkg/Sources/duo-probe/main.swift"
# The previous release has none of the 1.2 fields.
printf 'import DuoCore\nfunc probeExtras(_ r: MetadataResolution) -> [String: Any] { [:] }\n' > "$pkg/Sources/duo-probe/Extras.swift"
python3 - "$pkg/Package.swift" <<'EOF'
import sys
p = sys.argv[1]
s = open(p).read()
if "duo-probe" not in s:
    s = s.replace("    targets: [\n", '    targets: [\n        .executableTarget(name: "duo-probe", dependencies: ["DuoCore"], path: "Sources/duo-probe"),\n', 1)
open(p, "w").write(s)
EOF
(cd "$pkg" && swift build -c release --product duo-probe >/dev/null && .build/release/duo-probe "$links") > "$root/report/probe-old.jsonl"
git -C "$root" worktree remove --force "$old"

python3 "$root/scripts/ci/probe-summary.py" "$root/report/probe-old.jsonl" "$root/report/probe-new.jsonl" "$prev" > "$root/report/probe-summary.md"
cat "$root/report/probe-summary.md"
