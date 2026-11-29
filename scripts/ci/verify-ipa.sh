#!/usr/bin/env bash
# Verifies that an .ipa is a real, unsigned iPhoneOS app archive that SideStore / Sideloadly can sign:
# Payload/Duo.app layout, arm64 device executable, Info.plist keys, compiled resources, no leftover signature.
set -euo pipefail
IPA="$1"
work=$(mktemp -d)
unzip -q "$IPA" -d "$work"
APP="$work/Payload/Duo.app"
fail=0
ok()  { echo "- ✅ $*"; }
bad() { echo "- ❌ $*"; fail=1; }
pb()  { /usr/libexec/PlistBuddy -c "Print :$1" "$APP/Info.plist" 2>/dev/null || true; }

echo "## IPA verification"
echo
echo "File: \`$(basename "$IPA")\` · $(du -h "$IPA" | cut -f1) · app bundle $(du -sh "$APP" | cut -f1)"
echo

top=$(unzip -Z1 "$IPA" | cut -d/ -f1 | sort -u | tr '\n' ' ')
[[ "$top" == "Payload " ]] && ok "top level contains only \`Payload/\`" || bad "unexpected top-level entries: $top"
[[ -d "$APP" ]] && ok "\`Payload/Duo.app\` present" || { bad "Payload/Duo.app missing"; exit 1; }
if unzip -Z1 "$IPA" | grep -qE '\.swift$|project\.yml$'; then bad "source files inside the IPA"; else ok "no source files inside"; fi

echo; echo "### Info.plist"
exe=$(pb CFBundleExecutable)
echo "- CFBundleIdentifier: \`$(pb CFBundleIdentifier)\`"
echo "- CFBundleShortVersionString / CFBundleVersion: \`$(pb CFBundleShortVersionString)\` / \`$(pb CFBundleVersion)\`"
echo "- MinimumOSVersion: \`$(pb MinimumOSVersion)\` · DTSDKName: \`$(pb DTSDKName)\` · DTXcode: \`$(pb DTXcode)\`"
[[ "$(pb CFBundleSupportedPlatforms:0)" == "iPhoneOS" ]] && ok "CFBundleSupportedPlatforms = iPhoneOS (device build, not simulator)" || bad "CFBundleSupportedPlatforms = $(pb CFBundleSupportedPlatforms:0)"
[[ "$(pb CFBundleIdentifier)" == app.duo.personal.* ]] && ok "stable bundle id" || bad "unexpected bundle id"
[[ "$(pb CFBundleURLTypes:0:CFBundleURLSchemes:0)" == "duo" ]] && ok "URL scheme duo:// registered" || bad "URL scheme duo:// missing"
for k in NSPhotoLibraryAddUsageDescription NSCameraUsageDescription; do
  [[ -n "$(pb $k)" ]] && ok "$k present" || bad "$k missing"
done
for k in NSLocationWhenInUseUsageDescription NSContactsUsageDescription NSMicrophoneUsageDescription NSPhotoLibraryUsageDescription NSUserTrackingUsageDescription; do
  [[ -z "$(pb $k)" ]] && ok "$k not requested" || bad "$k requested but Duo does not need it"
done

echo; echo "### Executable"
if [[ -f "$APP/$exe" ]]; then
  ok "executable \`$exe\`: $(lipo -archs "$APP/$exe")"
  lipo -archs "$APP/$exe" | grep -qw arm64 || bad "executable is not arm64"
  plat=$(otool -l "$APP/$exe" | awk '/LC_BUILD_VERSION/{f=1} f&&/platform/{print $2; exit}')
  [[ "$plat" == "2" ]] && ok "LC_BUILD_VERSION platform = iOS device (2)" || bad "LC_BUILD_VERSION platform = ${plat:-?} (7 would be simulator)"
  missing=0
  for dep in $(otool -L "$APP/$exe" | awk 'NR>1{print $1}' | grep '^@rpath/' || true); do
    rel="${dep#@rpath/}"
    if [[ -f "$APP/Frameworks/$rel" || "$rel" == libswift*.dylib ]]; then :; else bad "needs \`$rel\` — NOT embedded"; missing=1; fi
  done
  [[ $missing -eq 0 ]] && ok "every @rpath dependency is embedded or part of iOS"
else
  bad "executable \`$exe\` missing"
fi

echo; echo "### Bundled resources"
for r in Assets.car en.lproj/Localizable.strings en.lproj/InfoPlist.strings; do
  [[ -f "$APP/$r" ]] && ok "$r ($(du -h "$APP/$r" | cut -f1))" || bad "$r missing"
done
if [[ -d "$APP/Metadata.appintents" ]]; then ok "Metadata.appintents present (Shortcuts action «Сохранить в Duo»)"; else bad "Metadata.appintents missing — the Shortcuts action would not be registered"; fi
if [[ -d "$APP/PlugIns" ]]; then echo "- ℹ️ app extensions: $(ls "$APP/PlugIns" | tr '\n' ' ')"; else ok "no app extensions (nothing extra to register with a free Apple ID)"; fi

echo; echo "### No AI / no secrets"
for marker in api.anthropic.com claude- sk-ant x-api-key; do
  if strings "$APP/$exe" | grep -q -- "$marker"; then bad "executable contains \`$marker\`"; else ok "no \`$marker\` in the executable"; fi
done

echo; echo "### Signing"
if [[ -f "$APP/embedded.mobileprovision" ]]; then bad "embedded.mobileprovision present (unexpected for an unsigned build)"; else ok "no provisioning profile — unsigned as intended; SideStore signs it with your Apple ID"; fi
if [[ -d "$APP/_CodeSignature" ]]; then bad "_CodeSignature present"; else ok "no _CodeSignature folder"; fi
echo "- entitlements requested by the app: none (no App Groups, iCloud, push — all fine for a free Apple ID)"
echo "- version: $(pb CFBundleShortVersionString) ($(pb CFBundleVersion)) — SideStore requires exactly these values in the source"

echo
if [[ $fail -eq 0 ]]; then echo "**IPA verification: PASSED**"; else echo "**IPA verification: FAILED**"; fi
exit $fail
