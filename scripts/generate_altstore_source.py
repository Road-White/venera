"""Create an AltStore Classic source from the verified personal iPhoneOS IPA.

No network requests or signing. Release workflow publishes this alongside the
exact archive. A future app extension needs explicit support, rather than an
incomplete permissions declaration.
"""
import argparse
import datetime
import hashlib
import json
from pathlib import Path
import plistlib
import re
import zipfile


def make_source(ipa, repository, tag, commit, signing_report, entitlements=None):
    if not re.fullmatch(r"[A-Za-z0-9-]+/[A-Za-z0-9_.-]+", repository):
        raise ValueError("invalid repository")
    if not re.fullmatch(r"[a-f0-9]{40}", commit):
        raise ValueError("expected full source commit")
    ipa = Path(ipa)
    with zipfile.ZipFile(ipa) as z:
        if z.testzip() is not None:
            raise ValueError("corrupt IPA")
        names = z.namelist()
        if [n for n in names if re.fullmatch(r"Payload/[^/]+\.app/Info\.plist", n)] != ["Payload/Runner.app/Info.plist"]:
            raise ValueError("unexpected application layout")
        if any(".appex/" in n or n.endswith("embedded.mobileprovision") for n in names):
            raise ValueError("extension or embedded provisioning requires review")
        info = plistlib.loads(z.read("Payload/Runner.app/Info.plist"))
    if info.get("CFBundleSupportedPlatforms") != ["iPhoneOS"] or info.get("CFBundleIdentifier") != "com.github.wgh136.venera":
        raise ValueError("expected Venera iPhoneOS IPA")
    version, build, minimum = (info.get(k) for k in ("CFBundleShortVersionString", "CFBundleVersion", "MinimumOSVersion"))
    if any(not isinstance(s, str) or not re.fullmatch(r"\d+(?:\.\d+){0,2}", s) for s in (version, build, minimum)):
        raise ValueError("invalid version/build/minimum OS metadata")
    if not re.fullmatch(r"v" + re.escape(version) + r"-personal\.\d+", tag):
        raise ValueError("release tag does not match IPA version")
    if ipa.name != f"Venera-{tag[1:]}-iOS.ipa":
        raise ValueError("IPA name does not match release tag")
    signing_report = Path(signing_report).read_text()
    if "code object is not signed at all" in signing_report and "Unsigned application; requires personal signing." in signing_report:
        if entitlements is not None:
            raise ValueError("unexpected entitlement file for unsigned application")
        entitlement_keys = []
    elif "Signature=adhoc" in signing_report.splitlines():
        if entitlements is None:
            raise ValueError("ad-hoc signature requires extracted entitlement evidence")
        data = Path(entitlements).read_bytes()
        parsed = plistlib.loads(data) if data.strip() else {}
        if not isinstance(parsed, dict) or any(not isinstance(k, str) for k in parsed):
            raise ValueError("invalid entitlements")
        entitlement_keys = sorted(parsed)
    else:
        raise ValueError("unverified signing status")
    privacy = {k: v for k, v in info.items() if "UsageDescription" in k}
    if any(not isinstance(v, str) or not v.strip() for v in privacy.values()):
        raise ValueError("unsupported privacy declaration requires review")
    website = f"https://github.com/{repository}"
    icon = f"https://raw.githubusercontent.com/{repository}/{commit}/assets/app_icon.png"
    digest = hashlib.sha256()
    with ipa.open("rb") as f:
        for chunk in iter(lambda: f.read(1024 * 1024), b""):
            digest.update(chunk)
    return {
        "name": "Venera Personal",
        "subtitle": "Personal builds of Venera for AltStore Classic",
        "website": website,
        "iconURL": icon,
        "apps": [{
            "name": "Venera",
            "bundleIdentifier": info["CFBundleIdentifier"],
            "developerName": "Venera contributors (Road-White personal fork)",
            "subtitle": "Personal comic reader",
            "localizedDescription": "Personal build of the open-source Venera reader. Requires signing with your own Apple account.",
            "iconURL": icon,
            "versions": [{
                "version": version,
                "buildVersion": build,
                "date": datetime.datetime.now(datetime.timezone.utc).isoformat(timespec="seconds"),
                "downloadURL": f"{website}/releases/download/{tag}/{ipa.name}",
                "size": ipa.stat().st_size,
                "sha256": digest.hexdigest(),
                "minOSVersion": minimum,
            }],
            "appPermissions": {"entitlements": entitlement_keys, "privacy": privacy},
        }],
        "news": [],
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for key in ("ipa", "repository", "tag", "commit", "signing-report", "output"):
        parser.add_argument(f"--{key}", required=True)
    parser.add_argument("--entitlements")
    args = parser.parse_args()
    source = make_source(args.ipa, args.repository, args.tag, args.commit,
                         args.signing_report, args.entitlements)
    Path(args.output).write_text(json.dumps(source, ensure_ascii=False, indent=2) + "\n")


if __name__ == "__main__":
    main()
