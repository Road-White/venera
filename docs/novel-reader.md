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
not activate or contact a catalog. No network access or remote plugin execution
is introduced.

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
sources remain disabled; even active entries are descriptive/offline only.
Future network clients require separate explicit consent, rights and protocol
validation, network bounds, and redirect/DNS safety checks.
