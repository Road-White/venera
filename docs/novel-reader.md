# Novel reader proof of concept

Venera can host a separate text reading module without breaking its comic reader.
The current ComicSource API returns comic metadata, chapter IDs and image URLs;
Reader uses gallery/image widgets, image cache, per-image page numbering and
comic-centric History/Favorites models. Reinterpreting images as text would
break their contracts. App's data directory, file picker, atomic write helper,
Flutter theme and navigation are reusable. Keep the novel type and library
independent, and later add a typed content/source abstraction for novel search,
chapters and text providers. A standalone app is not necessary for the first
slice; the module can be extracted after its model is stable.

This PR implements a local UTF-8 TXT reader: explicitly chosen file import
(5 MiB maximum), SHA-256 content identity/deduplication, local title search and
favorites, stable logical text pages, previous/next, text search, selectable
text, scalable font and progress persisted atomically in separate metadata.
A local source catalog page now imports schema-version-1 descriptor JSON and
shows source name, OPDS version, review date, catalog and terms URLs. It does
not activate or contact a catalog during import. A separate one-time, explicit
OPDS 2 metadata preview is available for reviewed active sources, with a separate
explicit import action for eligible open-access same-origin UTF-8 TXT links.
No remote plugin execution is introduced.

Limitations: logical pages are bounded text chunks, not typeset pagination or
chapter detection; no EPUB, external source content, remote catalog search, cloud sync,
or integrations with the comic history/collection database yet. Current search
finds text within one logical page and does not cross boundaries. Font size is
session-local. The novel-specific versioned schema is compatible with the independent
source-config template. A user must explicitly choose a local JSON file and
confirm replacement; a reviewed descriptor does not grant network consent. Use only authorized sources and never embed credentials or content in
the config repository. This first slice is local and reversible.

## Importing offline descriptors

From Novel library, open Novel sources and select an `index.json` from the
novel configuration project. Schema 1 requires `schemaVersion` and `sources`;
all entries contain `key`, `name`, `version`, `catalogUrl`, `format` (`opds1` or
`opds2`), `rightsUrl`, `status`, `checkMode` (`manual`), `lastReviewed`.
The 256 KiB / 200-entry limit, unique keys, strict review date and 90-day active
review limit reject malformed input. For schema 1, URLs are HTTPS DNS names
without credentials, query strings, fragments or nonstandard ports. Configs
are stored atomically in a separate `catalog/index.json` below the novel data
directory. Invalid re-imports leave the previous catalog unchanged. Disabled
sources remain disabled, and active entries alone do not permit networking.

## OPDS 2 one-page metadata preview

Only a reviewed `active` source in `opds2` format offers the preview action.
The user must confirm lawful access to the specific catalog address each time.
The app makes one HTTPS GET for `application/opds+json`; it rejects redirects,
credentials, alternate ports, compression, proxy use and private/special-use
IPv4 addresses. It connects to the checked DNS address while retaining the
original HTTPS origin and normal certificate validation. IPv6-only sources
are not supported. The transfer has a 15-second limit and a 2 MiB byte cap.
The parser displays titles and authors from up to 200 publications, including
groups, following the [OPDS 2 specification](https://specs.opds.io/opds-2.0).
It ignores navigation, images, HTML and executable data. The preview retains
only explicitly open-access `download` / `http://opds-spec.org/acquisition/open-access`
links of MIME `text/plain` with an HTTPS same-origin URL and no credentials,
query, fragment, templating, purchase/borrow/sample relation or properties.
No links are followed by the preview. If an eligible TXT is shown, the user must
separately confirm that the download is lawful under the source's terms.
One bounded request (same network safeguards, exact `text/plain`, 5 MiB/15 s)
then imports verified UTF-8 content through the existing atomic/deduplicating
local book store. No authentication, paywall/DRM handling, scraping, automatic
requests or remote search are implemented. The supplied Project Gutenberg OPDS 1
source remains disabled.
Tests use original synthetic data and injected fetchers, including a real local
book-store import and deduplication; no actual catalog or book server is contacted
in CI. Live catalog interoperability still requires an authorized active OPDS 2
source and explicit user confirmation.
