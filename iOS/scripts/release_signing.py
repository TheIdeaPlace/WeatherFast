#!/usr/bin/env python3
"""Signing steps for ios-release.yml that never need a development certificate.

Letting `xcodebuild archive` sign with automatic signing makes Apple issue a new
"Apple Development: Created via API" certificate on every CI run, because each
runner starts with an empty keychain. They pile up until the account hits its
limit and no iPhone app can be built. So the workflow archives with signing off,
and these two steps cover what that leaves out:

  prepare ARCHIVE   sign the archived app and widget ad hoc ("-", no certificate)
                    with their entitlements. The export step reads the
                    entitlements from this signature, then replaces it with the
                    Apple Distribution one.
  verify IPA        check the exported app and widget really are signed for
                    distribution and kept exactly their entitlements. Losing one
                    doesn't fail the build: WeatherKit, iCloud sync or the widget's
                    shared data would just stop working for users.

macOS only (uses codesign). Nothing here talks to Apple or changes the account.
"""
import argparse
import os
import plistlib
import subprocess
import sys
import tempfile
import zipfile

IOS_DIR = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
TEAM_ID = "P887QF74N8"

# Every signed bundle in the app, and the entitlements file its target uses.
ENTITLEMENTS = {
    "com.weatherfast.app": "FastWeather/FastWeather.entitlements",
    "com.weatherfast.app.widget": "FastWeatherWidget/FastWeatherWidget.entitlements",
}


# The export adds these itself: TestFlight's marker, and the debugger switch, turned off.
ADDED_BY_EXPORT = {"beta-reports-active", "get-task-allow"}


def fail(message):
    sys.exit(f"::error::{message}")


def codesign(*args):
    """Run codesign and return its result, showing what it said if it fails."""
    result = subprocess.run(["codesign", *args], capture_output=True)
    if result.returncode:
        fail(f"codesign {args[0]} failed: {result.stderr.decode(errors='replace').strip()}")
    return result


def bundle_id(bundle):
    with open(os.path.join(bundle, "Info.plist"), "rb") as f:
        return plistlib.load(f)["CFBundleIdentifier"]


def expand(value, identifier):
    """Fill in the build variables Xcode would, and refuse any it doesn't know."""
    if isinstance(value, str):
        value = value.replace("$(TeamIdentifierPrefix)", f"{TEAM_ID}.")
        value = value.replace("$(CFBundleIdentifier)", identifier)
        if "$(" in value:
            fail(f"release_signing.py can't fill in {value!r} in {identifier}'s entitlements")
        return value
    if isinstance(value, list):
        return [expand(v, identifier) for v in value]
    if isinstance(value, dict):
        return {k: expand(v, identifier) for k, v in value.items()}
    return value


def wanted_entitlements(identifier):
    if identifier not in ENTITLEMENTS:
        fail(f"{identifier} isn't in release_signing.py's ENTITLEMENTS list; add it with its entitlements file")
    with open(os.path.join(IOS_DIR, ENTITLEMENTS[identifier]), "rb") as f:
        wanted = expand(plistlib.load(f), identifier)
    # Xcode adds these two itself when it signs.
    wanted["application-identifier"] = f"{TEAM_ID}.{identifier}"
    wanted["com.apple.developer.team-identifier"] = TEAM_ID
    return wanted


def code_items(app):
    """Everything in the app that carries its own signature, innermost first."""
    found = [app]
    for root, dirs, files in os.walk(app):
        found += [os.path.join(root, d) for d in dirs if d.endswith((".appex", ".framework", ".app"))]
        found += [os.path.join(root, f) for f in files if f.endswith(".dylib")]
    return sorted(found, key=lambda p: p.count(os.sep), reverse=True)


def is_app(path):
    return path.endswith((".app", ".appex"))


def the_app(folder):
    apps = [d for d in os.listdir(folder) if d.endswith(".app")] if os.path.isdir(folder) else []
    if len(apps) != 1:
        fail(f"expected one app in {folder}, found {apps}")
    return os.path.join(folder, apps[0])


def check_all_present(items):
    present = {bundle_id(i) for i in items if is_app(i)}
    if present != set(ENTITLEMENTS):
        fail(f"expected {sorted(ENTITLEMENTS)} in the app, found {sorted(present)}")


def prepare(archive):
    items = code_items(the_app(os.path.join(archive, "Products", "Applications")))
    check_all_present(items)
    for item in items:
        command = ["--force", "--sign", "-", "--timestamp=none"]
        with tempfile.TemporaryDirectory() as tmp:
            if is_app(item):
                path = os.path.join(tmp, "entitlements.plist")
                with open(path, "wb") as f:
                    plistlib.dump(wanted_entitlements(bundle_id(item)), f)
                command += ["--entitlements", path, "--generate-entitlement-der"]
            codesign(*command, item)
        print(f"Signed ad hoc: {os.path.basename(item)}")


def entitlement_problems(wanted, got):
    """How the exported entitlements differ. An empty list grants nothing, so Apple may drop it."""
    problems = [f"{key} should be {value!r} but is {got.get(key)!r}"
                for key, value in wanted.items()
                if got.get(key) != value and not (value == [] and key not in got)]
    problems += [f"{key} isn't in the entitlements file" for key in sorted(set(got) - set(wanted) - ADDED_BY_EXPORT)]
    if got.get("get-task-allow"):
        problems.append("get-task-allow is on, which is only for development builds")
    return problems


def verify(ipa):
    with tempfile.TemporaryDirectory() as tmp:
        with zipfile.ZipFile(ipa) as z:
            z.extractall(tmp)
        app = the_app(os.path.join(tmp, "Payload"))
        items = code_items(app)
        check_all_present(items)
        problems = []
        for item in filter(is_app, items):
            identifier = bundle_id(item)
            # codesign describes the signature on stderr.
            about = codesign("-dvv", item).stderr.decode(errors="replace")
            if "Authority=Apple Distribution:" not in about:
                problems.append(f"{identifier} isn't signed with Apple Distribution")
            if f"TeamIdentifier={TEAM_ID}" not in about:
                problems.append(f"{identifier} isn't signed by team {TEAM_ID}")
            if not os.path.isfile(os.path.join(item, "embedded.mobileprovision")):
                problems.append(f"{identifier} has no provisioning profile")
            xml = codesign("-d", "--entitlements", "-", "--xml", item).stdout
            got = plistlib.loads(xml) if xml else {}
            problems += [f"{identifier}: {p}" for p in entitlement_problems(wanted_entitlements(identifier), got)]
            print(f"{identifier}: entitlements in the signature: {', '.join(sorted(got))}")
        if problems:
            for p in problems:
                print(f"::error::{p}")
            sys.exit(1)
        print("The app and widget are signed for distribution, with exactly their entitlements.")


def main():
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    sub = p.add_subparsers(dest="cmd", required=True)
    sub.add_parser("prepare").add_argument("archive")
    sub.add_parser("verify").add_argument("ipa")
    args = p.parse_args()
    if args.cmd == "prepare":
        prepare(args.archive)
    else:
        verify(args.ipa)


if __name__ == "__main__":
    main()
