"""在 GitHub 托管的 macOS runner 上配置 App Store Connect 签名。"""

import base64
from datetime import datetime, timezone
import hashlib
import os
from pathlib import Path
import plistlib
import re
import secrets
import shutil
import subprocess
import tempfile
import uuid


APP_ID = "cn.yunmoan.thmr"
WIDGET_ID = APP_ID + ".RadioWidget"
GROUP = "group." + APP_ID
WIDGET_PROFILE = "IOS_WIDGET_PROVISIONING_PROFILE_BASE64"


SECRET_NAMES = (
    "IOS_CERTIFICATE_BASE64",
    "IOS_CERTIFICATE_PASSWORD",
    "IOS_PROVISIONING_PROFILE_BASE64",
    "IOS_APP_STORE_CONNECT_KEY_ID",
    "IOS_APP_STORE_CONNECT_ISSUER_ID",
    "IOS_APP_STORE_CONNECT_KEY_P8",
)


def security(*args, capture=False):
    result = subprocess.run(
        ["security", *args], stdout=subprocess.PIPE if capture else subprocess.DEVNULL
    )
    if result.returncode:
        raise SystemExit(f"Apple signing setup failed during security {args[0]}")
    return result.stdout


def decode_secret(name):
    try:
        return base64.b64decode("".join(os.environ[name].split()), validate=True)
    except ValueError:
        raise SystemExit(f"Invalid Base64 in {name}") from None


def validate_profile(profile, expected_id, with_widget):
    entitlements = profile["Entitlements"]
    if (
        "iOS" not in profile.get("Platform", [])
        or "ProvisionedDevices" in profile
        or profile.get("ProvisionsAllDevices")
        or entitlements.get("get-task-allow")
    ):
        raise SystemExit("Use an iOS App Store Connect distribution provisioning profile")
    if profile["ExpirationDate"].replace(tzinfo=timezone.utc) <= datetime.now(timezone.utc):
        raise SystemExit("The iOS provisioning profile has expired")

    team_id = profile["TeamIdentifier"][0]
    bundle_id = entitlements["application-identifier"].partition(".")[2]
    if not re.fullmatch(r"[A-Z0-9]{10}", team_id) or not re.fullmatch(
        r"[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)*", bundle_id
    ):
        raise SystemExit("Use a provisioning profile for an explicit iOS App ID")
    if bundle_id != expected_id:
        raise SystemExit(f"Expected an iOS profile for {expected_id}")
    if with_widget and GROUP not in entitlements.get("com.apple.security.application-groups", []):
        raise SystemExit(f"Enable {GROUP} for {expected_id} and renew its profile")
    profile_id = profile["UUID"]
    if str(uuid.UUID(profile_id)) != profile_id.lower():
        raise SystemExit("The iOS provisioning profile has an invalid UUID")
    profile_name = profile["Name"]
    profile_specifier = profile_name if re.fullmatch(r"[\w .-]+", profile_name) else profile_id
    certificate, = profile["DeveloperCertificates"]
    fingerprint = hashlib.sha1(certificate).hexdigest().upper()

    return team_id, fingerprint, profile_id, profile_specifier


def prepare_signing(with_widget):
    runner_temp = Path(os.environ["RUNNER_TEMP"])
    keychain = str(runner_temp / "thmr-ios-signing.keychain-db")
    password = secrets.token_hex(24)

    with tempfile.TemporaryDirectory(dir=runner_temp) as directory:
        certificate_file = Path(directory) / "distribution.p12"
        certificate_file.write_bytes(decode_secret("IOS_CERTIFICATE_BASE64"))
        targets = [(APP_ID, "IOS_PROVISIONING_PROFILE_BASE64", "TestFlightSigning")]
        if with_widget:
            targets.append((WIDGET_ID, WIDGET_PROFILE, "WidgetSigning"))
        else:
            print("::warning::No widget profile configured. This IPA will only include the main app.")
        signing = {}
        for bundle_id, secret, config in targets:
            profile_file = Path(directory) / f"{config}.mobileprovision"
            profile_file.write_bytes(decode_secret(secret))
            profile = plistlib.loads(security("cms", "-D", "-i", str(profile_file), capture=True))
            signing[bundle_id] = validate_profile(profile, bundle_id, with_widget)
        team_id, fingerprint = signing[APP_ID][:2]
        if with_widget and signing[WIDGET_ID][:2] != (team_id, fingerprint):
            raise SystemExit("The app and widget profiles must use the same team and certificate")

        security("create-keychain", "-p", password, keychain)
        security("set-keychain-settings", "-lut", "3600", keychain)
        security("unlock-keychain", "-p", password, keychain)
        security("import", str(certificate_file), "-k", keychain,
                 "-P", os.environ["IOS_CERTIFICATE_PASSWORD"], "-T", "/usr/bin/codesign")
        security("set-key-partition-list", "-S", "apple-tool:,apple:,codesign:", "-s",
                 "-k", password, keychain)
        identities = security("find-identity", "-v", "-p", "codesigning", keychain, capture=True)
        if fingerprint.encode("ascii") not in identities:
            raise SystemExit("The P12 must contain the provisioning profile's signing identity and private key")
        security("list-keychains", "-d", "user", "-s", keychain)

        for bundle_id, _, config in targets:
            _, _, profile_id, profile_specifier = signing[bundle_id]
            profile_file = Path(directory) / f"{config}.mobileprovision"
            for location in ("Developer/Xcode/UserData", "MobileDevice"):
                profiles = Path.home() / "Library" / location / "Provisioning Profiles"
                profiles.mkdir(parents=True, exist_ok=True)
                shutil.copyfile(profile_file, profiles / f"{profile_id}.mobileprovision")

            Path(f"ios/Flutter/{config}.xcconfig").write_text(
                "CODE_SIGN_STYLE = Manual\n"
                f"DEVELOPMENT_TEAM = {team_id}\n"
                f"CODE_SIGN_IDENTITY[sdk=iphoneos*] = {fingerprint}\n"
                f"PROVISIONING_PROFILE_SPECIFIER[sdk=iphoneos*] = {profile_specifier}\n",
                encoding="utf-8",
            )
    (runner_temp / "ios-export-options.plist").write_bytes(plistlib.dumps({
        "method": "app-store-connect",
        "destination": "export",
        "teamID": team_id,
        "signingStyle": "manual",
        "signingCertificate": fingerprint,
        "provisioningProfiles": {bid: fields[2] for bid, fields in signing.items()},
        "manageAppVersionAndBuildNumber": False,
    }))


if __name__ == "__main__":
    missing = [name for name in SECRET_NAMES if not os.environ.get(name, "").strip()]
    if len(missing) == len(SECRET_NAMES) and not os.environ.get(WIDGET_PROFILE):
        print("::notice::Configure the testflight environment secrets to enable iOS uploads.")
        result = "enabled=false\n"
    elif missing:
        raise SystemExit("Missing TestFlight secrets: " + ", ".join(missing))
    else:
        enabled = bool(os.environ.get(WIDGET_PROFILE, "").strip())
        prepare_signing(enabled)
        result = f"enabled=true\nbundle_id={APP_ID}\nwidget_enabled={str(enabled).lower()}\n"
    with open(os.environ["GITHUB_OUTPUT"], "a", encoding="utf-8") as output:
        output.write(result)
