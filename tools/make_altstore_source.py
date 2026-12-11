#!/usr/bin/env python3
"""Writes an AltStore / SideStore source file for the latest Ultimate Chase build.

Usage (run by the GitHub Actions workflow):
    make_altstore_source.py --app Payload/UltimateChase.app --ipa UltimateChase.ipa --repo owner/name --tag latest \
        --notes "release notes" --out altstore-source.json

Version numbers and permissions are read from the built app's Info.plist so the source always matches the .ipa
(AltStore refuses to install when the listed permissions don't match the app).
"""
import argparse
import datetime
import json
import os
import plistlib

ap = argparse.ArgumentParser()
ap.add_argument("--app", required=True)
ap.add_argument("--ipa", required=True)
ap.add_argument("--repo", required=True)
ap.add_argument("--tag", default="latest")
ap.add_argument("--notes", default="")
ap.add_argument("--out", required=True)
a = ap.parse_args()

with open(os.path.join(a.app, "Info.plist"), "rb") as f:
    info = plistlib.load(f)

base = f"https://github.com/{a.repo}/releases/download/{a.tag}"
privacy = {k: v for k, v in info.items() if k.endswith("UsageDescription")}

source = {
    "name": "Ultimate Chase",
    "subtitle": "Personal storm chasing app builds",
    "description": "Automatic builds of Ultimate Chase (main branch) from GitHub.",
    "iconURL": f"{base}/icon.png",
    "website": f"https://github.com/{a.repo}",
    "tintColor": "#5B3FD6",
    "apps": [
        {
            "name": "Ultimate Chase",
            "bundleIdentifier": info["CFBundleIdentifier"],
            "developerName": a.repo.split("/")[0],
            "subtitle": "Storm radio, chase map, dashboard and chase log",
            "localizedDescription": "A personal storm chasing app built on Storm Radio: reads nearby NWS warnings, reports and SPC products aloud, plus the chase map, dashboard and chase log.",
            "iconURL": f"{base}/icon.png",
            "tintColor": "#5B3FD6",
            "category": "utilities",
            "versions": [
                {
                    "version": info["CFBundleShortVersionString"],
                    "buildVersion": str(info["CFBundleVersion"]),
                    "date": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
                    "localizedDescription": a.notes.strip()[:2000],
                    "downloadURL": f"{base}/UltimateChase.ipa",
                    "size": os.path.getsize(a.ipa),
                    "minOSVersion": info.get("MinimumOSVersion", "17.0"),
                }
            ],
            "appPermissions": {"entitlements": [], "privacy": privacy},
        }
    ],
    "news": [],
}

with open(a.out, "w") as f:
    json.dump(source, f, indent=2)
print(json.dumps(source["apps"][0]["versions"][0], indent=2))
