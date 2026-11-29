"""Adds a released version to the SideStore / AltStore source (sidestore/source.json).

SideStore checks that the downloaded IPA matches the source exactly: version, build number, SHA-256 and the
privacy permissions declared in Info.plist. All of them are therefore read from the IPA itself.

Usage: update-source.py <ipa> <download-url> <release-notes.md> <source.json>
"""
import datetime
import hashlib
import json
import os
import plistlib
import re
import sys
import zipfile

ipa, url, notes_path, source_path = sys.argv[1:5]
REPO = os.environ.get("GITHUB_REPOSITORY", "frizi5995-eng/duo")
RAW = f"https://raw.githubusercontent.com/{REPO}/main"

with zipfile.ZipFile(ipa) as z:
    plist_name = next(n for n in z.namelist() if re.fullmatch(r"Payload/[^/]+\.app/Info\.plist", n))
    info = plistlib.loads(z.read(plist_name))
data = open(ipa, "rb").read()
notes = open(notes_path, encoding="utf-8").read().strip()

version = {
    "version": info["CFBundleShortVersionString"],
    "buildVersion": info["CFBundleVersion"],
    "date": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
    "localizedDescription": notes,
    "downloadURL": url,
    "size": len(data),
    "sha256": hashlib.sha256(data).hexdigest(),
    "minOSVersion": info.get("MinimumOSVersion", "17.0"),
}
privacy = {k: v for k, v in info.items() if re.fullmatch(r"NS\w+UsageDescription", k)}

if os.path.exists(source_path):
    source = json.load(open(source_path, encoding="utf-8"))
else:
    source = {"apps": [], "news": []}
source.update({
    "name": "Duo",
    "identifier": "app.duo.personal.408r38.source",
    "subtitle": "Тренды, wishlist и идеи для двоих",
    "description": "Источник обновлений Duo. Добавьте его в SideStore, чтобы получать новые версии одним нажатием.",
    "iconURL": f"{RAW}/Duo/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon.png",
    "website": f"https://github.com/{REPO}",
    "tintColor": "#CC5D3B",
})
apps = [a for a in source.get("apps", []) if a.get("bundleIdentifier") == info["CFBundleIdentifier"]]
app = apps[0] if apps else {}
previous = app.get("versions", [])
if any(v.get("version") == version["version"] or v.get("buildVersion") == version["buildVersion"] for v in previous):
    sys.exit(f"version {version['version']} ({version['buildVersion']}) is already in the source")
app.update({
    "name": "Duo",
    "bundleIdentifier": info["CFBundleIdentifier"],
    "developerName": "Duo",
    "subtitle": "Тренды, wishlist и идеи для двоих",
    "localizedDescription": "Сохраняйте тренды из TikTok, Instagram, Pinterest и YouTube, ведите wishlist и копите идеи. Всё хранится только на iPhone.",
    "iconURL": source["iconURL"],
    "tintColor": "#CC5D3B",
    "category": "lifestyle",
    "screenshots": [],
    "versions": [version] + previous,
    "appPermissions": {"entitlements": [], "privacy": privacy},
})
source["apps"] = [app]
source.setdefault("news", [])
json.dump(source, open(source_path, "w", encoding="utf-8"), ensure_ascii=False, indent=2)
open(source_path, "a", encoding="utf-8").write("\n")
print(f"source updated: Duo {version['version']} ({version['buildVersion']}), {version['size']} bytes, sha256 {version['sha256']}")
