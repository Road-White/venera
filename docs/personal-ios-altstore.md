# Personal iOS release and AltStore Classic source

The manual **Publish personal iOS IPA** workflow builds the device app with
no Apple signing credentials, verifies its arm64 binary, packages the IPA,
checks SHA-256, and creates a source JSON using the actual IPA metadata.
Only runs on the repository's default branch may publish a Release.

After the workflow succeeds, use the Release's `altstore-source.json` asset
URL in **AltStore Classic** (not PAL). If the latest release is a personal
iOS release, the convenience URL is
`https://github.com/Road-White/venera/releases/latest/download/altstore-source.json`.
Otherwise use the specific Release asset URL. This URL is not live until
the first successful publication. The original IPA remains available for
manual import and personal signing.

The source lists the exact bundle ID, app/build versions, minimum iOS
version, archive byte size, SHA-256, and permission descriptions from
the packaged app. Its icon is pinned to the built source commit. An
unsigned app has no embedded entitlements; ad-hoc signatures require
actual entitlement extraction. App extensions require explicit review.
A preview is generated in PR CI from the real candidate but never
published. A simulated startup and a source-schema check do not prove
AltStore installation on a physical iPhone.

For future releases, bump the version or build number in `pubspec.yaml`
before publishing an update; AltStore identifies versions by those fields,
not the GitHub tag or release date. Do not claim same-version builds as
new updates. The current source describes one release; each release
retains its own pinned asset for manual use.

Official format: https://faq.altstore.io/developers/make-a-source
and https://faq.altstore.io/developers/updating-apps.
