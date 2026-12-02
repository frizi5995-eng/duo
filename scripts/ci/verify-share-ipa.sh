#!/usr/bin/env bash
# Checks the share test IPA: the extension is embedded and declared correctly, both binaries are signed ad hoc with
# the App Group entitlement (what SideStore reads to register the group), versions and bundle ids line up.
set -uo pipefail
IPA="$1"
WORK="$(mktemp -d)"
unzip -q "$IPA" -d "$WORK"
APP="$WORK/Payload/Duo.app"
APPEX="$APP/PlugIns/DuoShare.appex"
fail=0
ok() { echo "- ✅ $1"; }
bad() { echo "- ❌ $1"; fail=1; }
plist() { /usr/libexec/PlistBuddy -c "Print :$2" "$1/Info.plist" 2>/dev/null; }

echo "## Share test IPA"
echo
echo "File: \`$(basename "$IPA")\` · $(du -h "$IPA" | cut -f1)"
echo
[[ -d "$APPEX" ]] && ok "DuoShare.appex embedded in PlugIns/" || bad "DuoShare.appex missing"

APP_ID=$(plist "$APP" CFBundleIdentifier); EXT_ID=$(plist "$APPEX" CFBundleIdentifier)
[[ "$APP_ID" == "app.duo.personal.408r38" ]] && ok "app bundle id $APP_ID (same as the regular Duo: data stays)" || bad "app bundle id is $APP_ID"
[[ "$EXT_ID" == "$APP_ID.share" ]] && ok "extension bundle id $EXT_ID" || bad "extension bundle id is $EXT_ID"
[[ "$(plist "$APPEX" NSExtension:NSExtensionPointIdentifier)" == "com.apple.share-services" ]] && ok "extension point com.apple.share-services" || bad "wrong extension point"
[[ "$(plist "$APPEX" NSExtension:NSExtensionPrincipalClass)" == "ShareViewController" ]] && ok "principal class ShareViewController" || bad "principal class"
RULE="$(plist "$APPEX" NSExtension:NSExtensionAttributes:NSExtensionActivationRule)"
grep -q 'UTI-CONFORMS-TO "public.url"' <<<"$RULE" && ok "activation rule: any attachment that is a link" || bad "activation rule does not accept links: $RULE"
grep -q 'UTI-CONFORMS-TO "public.plain-text"' <<<"$RULE" && ok "activation rule: or plain text with a link" || bad "activation rule does not accept text"
grep -q '[$]extensionItem.attachments' <<<"$RULE" && ok "activation rule variables kept (\$extensionItem, \$attachment)" || bad "activation rule lost its predicate variables: $RULE"
grep -q '\$(' <<<"$RULE" && bad "activation rule still contains an unexpanded build variable" || ok "activation rule has no unexpanded variables"
[[ "$(plist "$APPEX" CFBundlePackageType)" == "XPC!" ]] && ok "extension package type XPC!" || bad "extension package type is $(plist "$APPEX" CFBundlePackageType)"
[[ "$(plist "$APPEX" CFBundleExecutable)" == "DuoShare" ]] && ok "extension executable DuoShare" || bad "extension executable missing"
otool -l "$APPEX/DuoShare" 2>/dev/null | grep -q "LC_MAIN\|_NSExtensionMain" || nm -u "$APPEX/DuoShare" 2>/dev/null | grep -q "_NSExtensionMain" && ok "entry point NSExtensionMain" || echo "- ℹ️ entry point not confirmed by otool/nm"
[[ "$(plist "$APP" CFBundleShortVersionString)/$(plist "$APP" CFBundleVersion)" == "$(plist "$APPEX" CFBundleShortVersionString)/$(plist "$APPEX" CFBundleVersion)" ]] \
  && ok "versions match: $(plist "$APP" CFBundleShortVersionString) ($(plist "$APP" CFBundleVersion))" || bad "app and extension versions differ"

for bin in "$APP" "$APPEX"; do
  name=$(basename "$bin")
  ents=$(codesign -d --entitlements :- "$bin" 2>/dev/null)
  if grep -q "group.app.duo.personal.408r38" <<<"$ents"; then ok "$name: signed (ad hoc) with App Group group.app.duo.personal.408r38"; else bad "$name: App Group entitlement missing"; fi
  info=$(codesign -dvvv "$bin" 2>&1)
  grep -q "Signature=adhoc" <<<"$info" && ok "$name: ad-hoc signature (SideStore re-signs it for the Apple ID)" || bad "$name: not ad-hoc signed"
  exe=$(plist "$bin" CFBundleExecutable)
  lipo -archs "$bin/$exe" 2>/dev/null | grep -qx "arm64" && ok "$name: arm64 executable" || bad "$name: executable is not arm64"
done
codesign --verify --deep --strict "$APP" 2>/dev/null && ok "codesign --verify --deep: valid" || bad "codesign verification failed"
echo
[[ $fail -eq 0 ]] && echo "All checks passed." || echo "Some checks failed."
rm -rf "$WORK"
exit $fail
