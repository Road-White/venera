#!/usr/bin/env python3
"""Select an available iPhone runtime and device type from xcrun simctl list devices available -j."""
import json
import re
import sys


def select_device(data):
    candidates = []
    for runtime, devices in data.get("devices", {}).items():
        match = re.fullmatch(r"com\.apple\.CoreSimulator\.SimRuntime\.iOS-([0-9-]+)", runtime)
        if not match:
            continue
        version = tuple(int(part) for part in match.group(1).split("-"))
        for device in devices:
            if not device.get("isAvailable", False):
                continue
            if not device.get("name", "").startswith("iPhone"):
                continue
            device_type = device.get("deviceTypeIdentifier")
            if device_type:
                candidates.append((version, device["name"], runtime, device_type))
    if not candidates:
        raise ValueError("No available iPhone simulator in installed iOS runtimes")
    return max(candidates)[2:]


if __name__ == "__main__":
    try:
        print("\t".join(select_device(json.load(sys.stdin))))
    except (ValueError, KeyError, TypeError) as error:
        sys.exit(str(error))
