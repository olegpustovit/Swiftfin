#!/usr/bin/env python3
"""Preserve app capabilities when distribution signing is deferred to export."""

import argparse
from datetime import datetime, timezone
from fnmatch import fnmatchcase
import json
from pathlib import Path
import plistlib
import subprocess
import tempfile
import zipfile


def run(command, **kwargs):
    return subprocess.run(command, check=True, capture_output=True, **kwargs)


def bundles(app):
    return [*sorted(app.glob("PlugIns/*.appex")), app]


def metadata(bundle):
    return plistlib.loads((bundle / "Info.plist").read_bytes())


def prepare(archive, team):
    root = Path(__file__).resolve().parent.parent
    apps = list((archive / "Products/Applications").glob("*.app"))
    if len(apps) != 1:
        raise ValueError("Expected one app in archive")
    with tempfile.TemporaryDirectory(prefix="swiftfin-entitlements-") as directory:
        for bundle in bundles(apps[0]):
            info = metadata(bundle)
            source = root / ("TopShelf/TopShelf.entitlements" if bundle.suffix == ".appex"
                             else "Swiftfin tvOS/Resources/Swiftfin.entitlements")
            text = source.read_text()
            values = {
                "AppIdentifierPrefix": team + ".",
                "PRODUCT_BUNDLE_IDENTIFIER": info["CFBundleIdentifier"],
                "SWIFTFIN_APP_GROUP": info["SwiftfinAppGroup"],
                "SWIFTFIN_SHARED_KEYCHAIN_ACCESS_GROUP": info["SwiftfinSharedKeychainGroup"],
            }
            for key, value in values.items():
                text = text.replace("$(" + key + ")", value)
            if "$(" in text:
                raise ValueError("Unresolved entitlement build setting")
            entitlements = plistlib.loads(text.encode())
            entitlements["application-identifier"] = team + "." + info["CFBundleIdentifier"]
            entitlements["com.apple.developer.team-identifier"] = team
            entitlements["get-task-allow"] = False
            path = Path(directory) / (bundle.name + ".plist")
            path.write_bytes(plistlib.dumps(entitlements))
            # Export replaces this temporary signature with distribution signing.
            run(["/usr/bin/codesign", "--force", "--sign", "-", "--generate-entitlement-der",
                 "--entitlements", str(path), str(bundle)])
    verify_app(apps[0], team)


def verify_app(app, team, distribution=False):
    team = team or metadata(app)["SwiftfinSharedKeychainGroup"].split(".", 1)[0]
    run(["/usr/bin/codesign", "--verify", "--deep", "--strict", str(app)])
    # Security reads both XML and DER signatures, unlike codesign's text display.
    reader = r'''
import Foundation
import Security
var output: [[String: Any]] = []
for path in CommandLine.arguments.dropFirst() {
    var code: SecStaticCode?
    guard SecStaticCodeCreateWithPath(URL(fileURLWithPath: path) as CFURL, [], &code) == errSecSuccess,
          let code else { fatalError("Cannot read code signature") }
    var information: CFDictionary?
    guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &information) == errSecSuccess,
          let information = information as? [String: Any],
          let entitlements = information[kSecCodeInfoEntitlementsDict as String] as? [String: Any]
    else { fatalError("Cannot read signature entitlements") }
    output.append(entitlements)
}
let data = try JSONSerialization.data(withJSONObject: output)
FileHandle.standardOutput.write(data)
'''
    with tempfile.TemporaryDirectory(prefix="swiftfin-signature-reader-") as directory:
        script = Path(directory) / "read.swift"
        script.write_text(reader)
        result = run(["/usr/bin/swift", "-module-cache-path", str(Path(directory) / "modules"),
                      str(script), *map(str, bundles(app))])
        signatures = json.loads(result.stdout)
    signed_bundles = bundles(app)
    if len(signed_bundles) != len(signatures):
        raise ValueError("Incomplete signature inspection")
    for bundle, signature in zip(signed_bundles, signatures):
        info = metadata(bundle)
        capabilities = info.get("UIRequiredDeviceCapabilities", [])
        has_arm64 = capabilities.get("arm64") is True if isinstance(capabilities, dict) else "arm64" in capabilities
        if not has_arm64:
            raise ValueError(f"{bundle.name}: missing required arm64 device capability")
        if info["CFBundleVersion"] != metadata(app)["CFBundleVersion"]:
            raise ValueError(f"{bundle.name}: build number differs from the app")
        required = {
            "com.apple.security.application-groups": info["SwiftfinAppGroup"],
            "keychain-access-groups": info["SwiftfinSharedKeychainGroup"],
            "com.apple.developer.user-management": "runs-as-current-user-with-user-independent-keychain",
        }
        for key, value in required.items():
            if value not in signature.get(key, []):
                raise ValueError(f"{bundle.name}: missing required entitlement {key}")
        if signature.get("application-identifier") != team + "." + info["CFBundleIdentifier"]:
            raise ValueError(f"{bundle.name}: unexpected application identifier")
        if distribution:
            profile = plistlib.loads(run(["/usr/bin/security", "cms", "-D", "-i",
                                          str(bundle / "embedded.mobileprovision")]).stdout)
            grants = profile["Entitlements"]
            for key, value in required.items():
                if not any(fnmatchcase(value, grant) for grant in grants.get(key, [])):
                    raise ValueError(f"{bundle.name}: profile does not grant {key}")
            if team not in profile.get("TeamIdentifier", []):
                raise ValueError(f"{bundle.name}: unexpected profile team")
            if grants.get("get-task-allow") is not False or signature.get("get-task-allow") is not False:
                raise ValueError(f"{bundle.name}: distribution signing allows debugging")
            if profile["ExpirationDate"].replace(tzinfo=timezone.utc) <= datetime.now(timezone.utc):
                raise ValueError(f"{bundle.name}: provisioning profile expired")
        print(f"{bundle.name}: signature and shared capabilities verified")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("action", choices=["prepare", "verify"])
    parser.add_argument("path", type=Path)
    parser.add_argument("--team")
    args = parser.parse_args()
    if args.action == "prepare":
        if not args.team:
            parser.error("prepare requires --team")
        prepare(args.path, args.team)
    elif args.path.suffix == ".ipa":
        with tempfile.TemporaryDirectory(prefix="swiftfin-ipa-") as directory:
            with zipfile.ZipFile(args.path) as package:
                package.extractall(directory)
            apps = list((Path(directory) / "Payload").glob("*.app"))
            if len(apps) != 1:
                raise ValueError("Expected one app in package")
            verify_app(apps[0], args.team, distribution=True)
    else:
        verify_app(args.path, args.team)


if __name__ == "__main__":
    main()
