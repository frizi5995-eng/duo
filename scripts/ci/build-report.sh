#!/usr/bin/env bash
# Writes the human-readable build report (Markdown) from the logs of the macOS job. Never fails the job by itself.
set -uo pipefail
W="${GITHUB_WORKSPACE:-$PWD}"
st() { case "${1:-}" in success) echo "✅ success";; failure) echo "❌ failure";; skipped|"") echo "⏭ not run";; cancelled) echo "⛔ cancelled";; *) echo "$1";; esac; }
rel() { sed -e "s#${W}/##g" -e "s#/Users/runner/work/[^/]*/[^/]*/##g"; }
errors() { [[ -f "$1" ]] && grep -E "(^|[ :])(error|fatal error):" "$1" | rel | sort -u | head -n "${2:-150}"; }

echo "# Duo — build report"
echo
echo "Commit \`${GITHUB_SHA:-?}\` · run [${GITHUB_RUN_ID:-?}](${GITHUB_SERVER_URL:-}/${GITHUB_REPOSITORY:-}/actions/runs/${GITHUB_RUN_ID:-}) · $(date -u +%FT%TZ)"
echo
cat report/toolchain.md 2>/dev/null
echo
echo "- Simulator: ${SIMNAME:-?}"
echo
echo "## Stages"
echo "| Stage | Result |"
echo "|---|---|"
echo "| DuoCore \`swift test\` (macOS) | $(st "${CORE:-}") |"
echo "| App + tests build, iOS Simulator (Debug) | $(st "${SIMBUILD:-}") |"
echo "| Upgrade test: previous release installed and filled | $(st "${OLDAPP:-}") |"
echo "| Upgrade test: this build over it, data checked | $(st "${UPGRADE:-}") |"
echo "| Unit tests in Simulator | $(st "${UNITTESTS:-}") |"
echo "| UI tests in Simulator | $(st "${UITESTS:-}") |"
echo "| iPhoneOS Release build (arm64, unsigned) | $(st "${DEVBUILD:-}") |"
echo "| IPA packaging + verification | $(st "${IPA:-}") |"
echo

if [[ -f logs/core-macos.log ]]; then
  echo "## DuoCore tests (macOS)"
  echo '```'
  grep -E "Executed [0-9]+ tests" logs/core-macos.log | tail -n 1
  grep -E "error:|' failed \(" logs/core-macos.log | rel | head -n 60
  echo '```'
fi

for pair in "sim-build:Simulator build" "device-build:iPhoneOS build"; do
  f="logs/${pair%%:*}.log"; title="${pair#*:}"
  [[ -f "$f" ]] || continue
  n_err=$(grep -cE "(^|[ :])(error|fatal error):" "$f" || true)
  n_warn=$(grep -E "warning:" "$f" | rel | sort -u | wc -l | tr -d ' ')
  echo "## $title — $n_err error lines, $n_warn unique warnings"
  if [[ "$n_err" != "0" ]]; then echo '```'; errors "$f" 200; echo '```'; fi
  grep -q "BUILD SUCCEEDED" "$f" && echo "BUILD SUCCEEDED" || true
  grep -q "BUILD FAILED" "$f" && echo "**BUILD FAILED**" || true
  echo
done

if [[ -f report/upgrade.txt ]]; then
  echo "## Upgrade test"
  echo '```'; cut -c1-160 report/upgrade.txt; echo '```'
fi

for pair in "upgrade-test:Upgrade test (Simulator)" "unit-tests:Unit tests (Simulator)" "ui-tests:UI tests (Simulator)"; do
  f="logs/${pair%%:*}.log"; title="${pair#*:}"
  [[ -f "$f" ]] || continue
  echo "## $title"
  echo '```'
  grep -E "Test Case .*(passed|failed)|Executed [0-9]+ tests|error: -\[|: error: |XCTAssert|Failing tests|\*\* TEST" "$f" | rel | tail -n 120
  echo '```'
done

if ls report/screenshots/hang-*.txt >/dev/null 2>&1; then
  echo "## ⚠️ Main-thread stalls recorded during UI tests"
  echo "The app's debug watchdog saw the main thread stop answering for more than 6 seconds. First lines of each record:"
  for f in report/screenshots/hang-*.txt; do
    echo; echo "**$(basename "$f")**"; echo '```'; head -n 70 "$f" | cut -c1-200; echo '```'
  done
  echo
else
  echo "## Main-thread stalls"
  echo "None recorded by the app's debug watchdog during UI tests."
  echo
fi

if [[ -d report/screenshots ]]; then
  echo "## Screenshots"
  ls report/screenshots | grep -v '^hang-' | sed 's/^/- /'
fi

[[ -f report/ipa-verification.md ]] && { echo; cat report/ipa-verification.md; }
[[ -f Duo-unsigned.ipa.sha256 ]] && { echo; echo "SHA-256: \`$(cut -d' ' -f1 Duo-unsigned.ipa.sha256)\`"; }
exit 0
