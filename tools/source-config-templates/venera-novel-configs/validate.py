import datetime as dt
import json
import pathlib
import re
import sys
import urllib.parse

KEY = re.compile(r"^[a-zA-Z][a-zA-Z0-9_]*$")
VERSION = re.compile(r"^\d+\.\d+\.\d+$")
MAX_REVIEW_DAYS = 90


def https_url(value):
    if not isinstance(value, str):
        raise ValueError("URL must be a string")
    u = urllib.parse.urlsplit(value)
    if u.scheme != "https" or not u.hostname or u.username or u.password or u.fragment:
        raise ValueError("Use HTTPS without credentials or fragment")
    if u.port not in (None, 443) or u.hostname in ("localhost", "127.0.0.1", "::1") or "." not in u.hostname:
        raise ValueError("Use a public HTTPS host")
    import ipaddress
    try:
        ipaddress.ip_address(u.hostname)
    except ValueError:
        pass
    else:
        raise ValueError("Use an approved DNS name, not an IP address")
    return value


def common_entry(entry, seen, today):
    key = entry.get("key", "")
    if not isinstance(key, str) or not KEY.fullmatch(key) or key in seen:
        raise ValueError("Invalid or duplicate source key")
    seen.add(key)
    if not isinstance(entry.get("name"), str) or not entry["name"].strip():
        raise ValueError("Source name is required")
    if not isinstance(entry.get("version"), str) or not VERSION.fullmatch(entry["version"]):
        raise ValueError("Version must be X.Y.Z")
    https_url(entry["rightsUrl"])
    if entry.get("status") not in ("active", "disabled"):
        raise ValueError("Invalid status")
    reviewed = dt.date.fromisoformat(entry["lastReviewed"])
    if reviewed > today:
        raise ValueError("Review date cannot be in the future")
    if entry["status"] == "active" and (today - reviewed).days > MAX_REVIEW_DAYS:
        raise ValueError("Active source needs manual rights/address re-review")

def validate(catalog, today):
    if catalog.get("schemaVersion") != 1 or not isinstance(catalog.get("sources"), list):
        raise ValueError("Invalid catalog schema version or sources")
    seen = set()
    for entry in catalog["sources"]:
        common_entry(entry, seen, today)
        https_url(entry["catalogUrl"])
        if entry.get("format") not in ("opds1", "opds2"):
            raise ValueError("Unsupported catalog format")
        if entry.get("checkMode") != "manual":
            raise ValueError("Only manual review is supported, no automated requests")
    return catalog


if __name__ == "__main__":
    root = pathlib.Path(__file__).resolve().parent
    validate(json.loads((root / "index.json").read_text(encoding="utf-8")), dt.date.today())
