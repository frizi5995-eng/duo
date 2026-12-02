"""Writes project-share.yml: the regular project plus the Share extension (DuoShare) and the App Group entitlement.

The stable build (project.yml, distributed through the SideStore source) has no extension. The share build is the
same app with one more target, for testing on a phone before it can become part of a release.
Usage: python3 scripts/ci/make-share-project.py  → project-share.yml (then: xcodegen generate --spec project-share.yml)
"""
import os

root = os.path.normpath(os.path.join(os.path.dirname(__file__), "..", ".."))
spec = open(os.path.join(root, "project.yml"), encoding="utf-8").read()


def replace_once(text, old, new):
    assert text.count(old) == 1, f"expected exactly one occurrence of: {old!r}"
    return text.replace(old, new)


# The app embeds the extension and carries the App Group entitlement.
spec = replace_once(spec, """    dependencies:
      - package: DuoCore
    info:
      path: Duo/Resources/Info.plist""", """    dependencies:
      - package: DuoCore
      - target: DuoShare
    info:
      path: Duo/Resources/Info.plist""")
spec = replace_once(spec, """        PRODUCT_BUNDLE_IDENTIFIER: $(DUO_BUNDLE_ID)
""", """        PRODUCT_BUNDLE_IDENTIFIER: $(DUO_BUNDLE_ID)
        CODE_SIGN_ENTITLEMENTS: Config/Duo-share.entitlements
        SWIFT_ACTIVE_COMPILATION_CONDITIONS: "$(inherited) DUO_SHARE_BUILD"
""")

extension = """  DuoShare:
    type: app-extension
    platform: iOS
    sources:
      - path: DuoShare
      - path: Shared
    dependencies:
      - package: DuoCore
    info:
      path: DuoShare/Info.plist
      properties:
        CFBundleDisplayName: Duo
        CFBundleShortVersionString: $(MARKETING_VERSION)
        CFBundleVersion: $(CURRENT_PROJECT_VERSION)
        NSExtension:
          NSExtensionPointIdentifier: com.apple.share-services
          NSExtensionPrincipalClass: ShareViewController
          NSExtensionAttributes:
            # A predicate, not the key dictionary: with the dictionary (version 1 semantics) iOS hides the extension
            # unless *every* attachment is supported, and apps such as Safari share a link together with other
            # representations of the page. This shows Duo whenever any attachment is a link or text.
            NSExtensionActivationRule: >-
              SUBQUERY (extensionItems, $extensionItem, SUBQUERY ($extensionItem.attachments, $attachment,
              ANY $attachment.registeredTypeIdentifiers UTI-CONFORMS-TO "public.url"
              OR ANY $attachment.registeredTypeIdentifiers UTI-CONFORMS-TO "public.plain-text").@count >= 1).@count >= 1
    settings:
      base:
        PRODUCT_BUNDLE_IDENTIFIER: $(DUO_BUNDLE_ID).share
        CODE_SIGN_ENTITLEMENTS: Config/DuoShare.entitlements
        APPLICATION_EXTENSION_API_ONLY: YES
        SKIP_INSTALL: YES
  DuoTests:
"""
spec = replace_once(spec, "  DuoTests:\n", extension)
open(os.path.join(root, "project-share.yml"), "w", encoding="utf-8").write(spec)
print("wrote project-share.yml")
